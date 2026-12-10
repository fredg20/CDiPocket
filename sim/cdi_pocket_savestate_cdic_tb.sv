`timescale 1ns / 1ps

module cdi_pocket_savestate_cdic_tb;
    localparam [23:1] DMA_CONTROL = 23'h181ffc;
    reg clk = 0;
    always #5 clk = !clk;

    reg reset = 1;
    reg [23:1] address = DMA_CONTROL;
    reg [15:0] din = 0;
    reg cs = 0, write_strobe = 0;
    reg ack = 0, dtc = 0, done_in = 0;
    bit sector_tick, data_valid, sector_delivered;
    logic [15:0] sector_data;
    wire [15:0] dout;
    wire bus_ack, req, rdy, dma_quiet, command_quiet, sector_quiet, seek_valid;
    wire fail_not_enough_words, fail_too_much_data;

    cdic dut (
        .clk, .reset, .av_step(1'b1), .address, .din, .dout, .uds(cs), .lds(cs), .write_strobe, .cs,
        .bus_ack, .intreq(), .intack(1'b0), .req, .ack, .rdy, .dtc,
        .done_in, .done_out(), .dma_quiet, .command_quiet, .sector_quiet,
        .cd_seek_lba(), .cd_seek_lba_valid(seek_valid), .cd_data(sector_data), .cd_data_valid(data_valid),
        .cd_sector_tick(sector_tick), .cd_sector_delivered(sector_delivered), .cd_stop_sector_delivery(),
        .audio_left(), .audio_right(), .sample_tick37(1'b0), .sample_tick44(1'b0),
        .fail_not_enough_words, .fail_too_much_data
    );

    task automatic write_register(input [23:1] register_address, input [15:0] value);
        address = register_address;
        cs = 1;
        write_strobe = 1;
        din = value;
        @(negedge clk);
        if (!bus_ack) $fatal(1, "CDIC write was not acknowledged");
        @(negedge clk);
        cs = 0;
        write_strobe = 0;
    endtask

    task automatic dma_word(input [15:0] data, input bit last_word);
        if (!req || !rdy || dma_quiet)
            $fatal(1, "CDIC not ready to complete a granted DMA word");
        din = data;
        dtc = 1;
        done_in = last_word;
        @(negedge clk);
        dtc = 0;
        done_in = 0;
        if (req == last_word || dma_quiet)
            $fatal(1, "CDIC became quiet before the DMA grant was released");
    endtask

    task automatic check_read(input [23:1] register_address, input [15:0] expected);
        address = register_address;
        cs = 1;
        @(negedge clk);
        if (!bus_ack || dout != expected)
            $fatal(1, "CDIC read at %h returned %h, expected %h", address, dout, expected);
        cs = 0;
        @(negedge clk);
    endtask

    initial begin
        repeat (3) @(negedge clk);
        reset = 0;
        if (!dma_quiet)
            $fatal(1, "Idle CDIC did not acknowledge drain");

        // Arm the DMA via the ordinary CPU register interface.
        write_register(DMA_CONTROL, 16'h8040);
        repeat (3) begin
            @(negedge clk);
            if (!req || dma_quiet)
                $fatal(1, "CDIC reported quiet while waiting for a DMA grant");
        end

        ack = 1;
        @(negedge clk);
        dma_word(16'h1357, 0);
        repeat (3) @(negedge clk);
        dma_word(16'h2468, 1);

        repeat (3) @(negedge clk);
        if (dma_quiet || req)
            $fatal(1, "CDIC reported quiet while the DMA arbiter still owned the bus");
        ack = 0;
        @(negedge clk);
        if (!dma_quiet)
            $fatal(1, "CDIC did not acknowledge drain after DMA completion");

        check_read(DMA_CONTROL, 16'h0044);
        check_read(23'h180020, 16'h1357);
        check_read(23'h180021, 16'h2468);
        $display("PASS: CDIC DMA drains both words before the idle acknowledgement");

        // The CPU writes READ MODE 1 and arms DBUF. The command and seek pulse drain in order.
        write_register(23'h181e00, 16'h0029);
        write_register(23'h181fff, 16'hc000);
        if (command_quiet) $fatal(1, "CDIC reported quiet with a pending disc command");
        @(negedge clk);
        if (command_quiet || !seek_valid) $fatal(1, "CDIC lost the final seek command during drain");
        @(negedge clk);
        if (!command_quiet) $fatal(1, "CDIC did not acknowledge the dispatched command");

        sector_tick = 1;
        @(negedge clk);
        sector_tick = 0;
        for (int word_index = 0; word_index < 1284; word_index++) begin
            case (word_index)
                6: sector_data = 16'h1234;
                7: sector_data = 16'h5601;
                8: sector_data = 16'h789a;
                default: sector_data = 0;
            endcase
            data_valid = 1;
            @(negedge clk);
            if (sector_quiet) $fatal(1, "Pause acknowledged during a sector write");
            data_valid = 0;
            @(negedge clk);
        end
        sector_delivered = 1;
        @(negedge clk);
        sector_delivered = 0;
        repeat (5) begin
            @(negedge clk);
            if (sector_quiet || dut.intreq)
                $fatal(1, "CDIC reported the sector before the buffer publication tick");
        end
        sector_tick = 1;
        @(negedge clk);
        sector_tick = 0;
        if (!sector_quiet || !dut.intreq || fail_not_enough_words || fail_too_much_data)
            $fatal(1, "CDIC did not publish the complete sector before reporting quiet");
        check_read(23'h180500, 16'h1234);
        check_read(23'h180501, 16'h5601);
        check_read(23'h180502, 16'h789a);
        check_read(23'h181ffb, 16'h8000);
        $display("PASS: CDIC dispatches the final command and publishes the complete sector before capture");
        $finish;
    end
endmodule

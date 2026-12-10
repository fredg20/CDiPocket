`timescale 1ns / 1ps

`include "bus.svh"

module cdi_pocket_savestate_scc68070_tb;
    localparam [23:1] DATA_ADDRESS = 23'h001000;
    localparam [23:1] CDIC_CONTROL = 23'h181ffc;
    localparam TRACE_LENGTH = 90;
    bit clk, reset = 1, pause_request, av_quiet;
    always #5 clk = !clk;

    wire pause_clients, pause_media, pause_av, snapshot_ready;
    wire cpu_quiet, dma_quiet, command_quiet, sector_quiet;
    wire cdic_ack, req, ack, rdy, dtc, done;
    wire as, lds, uds, write_strobe;
    wire [23:1] addr;
    wire [15:0] cpu_data, cdic_data;
    wire cdic_selected = as && addr[23:16] == 8'h30;
    bit [2:0] memory_wait;
    bit [23:1] memory_address;
    bit [15:0] ram_word;
    wire bus_ack = cdic_selected ? cdic_ack : memory_wait == 1;
    wire [15:0] memory_data = read_memory(memory_address);

    cdi_savestate_pause pause_control (
        .clk, .reset, .pause_request, .pause_clients, .cpu_quiet,
        .cdic_quiet(dma_quiet && command_quiet), .pause_media,
        .media_quiet(pause_media), .cdic_sector_quiet(sector_quiet),
        .pause_av, .av_quiet, .memory_busy(memory_wait != 0), .live_memory_request(as),
        .refresh_due(1'b0), .snapshot_owner(), .snapshot_ready, .snapshot_refresh()
    );

    bytestream serial_rx();
    assign serial_rx.write = 0;
    assign serial_rx.data = 0;
    scc68070 processor (
        .clk, .reset, .pause_request(pause_clients), .pause_quiet(cpu_quiet), .peripheral_step(!av_quiet),
        .audio_prefetch_reset(1'b0), .audio_prefetch_room(1'b0),
        .audio_dma_request(1'b0), .audio_dma_done(1'b0),
        .write_strobe, .as, .lds, .uds, .bus_ack, .bus_err(1'b0),
        .data_in(cdic_selected ? cdic_data : memory_data), .data_out(cpu_data), .addr,
        .int1(1'b0), .int2(1'b0), .in2(1'b0), .in4(1'b0), .in5(1'b0),
        .iack2(), .iack4(), .iack5(), .av(1'b0),
        .req1(req), .req2(1'b0), .ack1(ack), .ack2(), .rdy, .dtc,
        .done_in(1'b0), .done_out(done), .uart_tx(), .uart_rx(1'b1),
        .bypass_uart_rx(serial_rx), .bypass_uart_rts(), .debug_uart_fake_space(1'b0)
    );
    cdic controller (
        .clk, .reset, .av_step(1'b1), .address(addr), .din(ack ? memory_data : cpu_data), .dout(cdic_data),
        .uds, .lds, .write_strobe, .cs(cdic_selected), .bus_ack(cdic_ack),
        .intreq(), .intack(1'b0), .req, .ack, .rdy, .dtc, .done_in(done), .done_out(),
        .dma_quiet, .command_quiet, .sector_quiet,
        .cd_seek_lba(), .cd_seek_lba_valid(), .cd_data(16'd0), .cd_data_valid(1'b0),
        .cd_sector_tick(1'b0), .cd_sector_delivered(1'b0), .cd_stop_sector_delivery(),
        .audio_left(), .audio_right(), .sample_tick37(1'b0), .sample_tick44(1'b0),
        .fail_not_enough_words(), .fail_too_much_data()
    );

    function automatic [15:0] read_memory(input [23:1] location);
        case ({location, 1'b0})
            24'h000000: return 16'h0000;
            24'h000002: return 16'h4000;
            24'h000004: return 16'h0000;
            24'h000006: return 16'h0100;
            // MOVE.W #value,absolute.l sets the DMA count, source address and start bit.
            24'h000100, 24'h000108, 24'h000110, 24'h000118, 24'h000120: return 16'h33fc;
            24'h000102: return 16'h0002;
            24'h000104, 24'h00010c, 24'h000114, 24'h00011c: return 16'h8000;
            24'h000106: return 16'h400a;
            24'h00010a: return 16'h0000;
            24'h00010e: return 16'h400c;
            24'h000112: return 16'h2002;
            24'h000116: return 16'h400e;
            24'h00011a: return 16'h0080;
            24'h00011e: return 16'h4006;
            // Arm the CDIC, then loop on a delayed RAM read and write.
            24'h000122: return 16'h8040;
            24'h000124: return 16'h0030;
            24'h000126: return 16'h3ff8;
            24'h000128: return 16'h7003;
            24'h00012a: return 16'h3238;
            24'h00012c: return 16'h2000;
            24'h00012e: return 16'h5241;
            24'h000130: return 16'h31c1;
            24'h000132: return 16'h2000;
            24'h000134: return 16'h5280;
            24'h000136: return 16'h60f2;
            24'h002000: return ram_word;
            24'h002002: return 16'h1357;
            24'h002004: return 16'h2468;
            default: return 16'h4e71;
        endcase
    endfunction

    typedef struct packed {
        bit [23:1] address;
        bit write_cycle;
        bit [15:0] value;
    } transaction;
    transaction trace[TRACE_LENGTH], reference_trace[TRACE_LENGTH];
    int completed, writes, dma_words;
    always @(posedge clk) begin
        if (reset) begin
            memory_wait <= 0;
            ram_word <= 16'h0120;
            completed <= 0;
            writes <= 0;
            dma_words <= 0;
        end else begin
            if (memory_wait != 0) begin
                if (!as || addr != memory_address)
                    $fatal(1, "Bus master abandoned a pending memory access");
                memory_wait <= memory_wait - 1'b1;
            end else if (as && !cdic_selected) begin
                memory_address <= addr;
                memory_wait <= 5;
            end
            if (dtc) dma_words <= dma_words + 1;
            if (as && bus_ack) begin
                if (write_strobe && addr == DATA_ADDRESS) begin
                    ram_word <= cpu_data;
                    writes <= writes + 1;
                end
                if (completed < TRACE_LENGTH) begin
                    trace[completed] <= {addr, write_strobe,
                                        write_strobe ? cpu_data : cdic_selected ? cdic_data : memory_data};
                    completed <= completed + 1;
                end
            end
        end
    end

    task automatic restart;
        reset = 1;
        pause_request = 0;
        av_quiet = 0;
        repeat (8) @(negedge clk);
        reset = 0;
        @(negedge clk);
    endtask

    initial begin
        int before_pause, held_count;
        logic [31:0] held_pc, held_d0;
        logic [23:0] held_timer, next_timer;
        logic [31:0] held_uart_phases;
        restart();
        wait (completed == TRACE_LENGTH);
        @(negedge clk);
        reference_trace = trace;
        if (writes < 6 || ram_word != 16'h0120 + 16'(writes) || dma_words != 2)
            $fatal(1, "Test program did not complete the DMA and RAM update loop (%0d DMA words, %0d writes)", dma_words, writes);

        for (int scenario = 0; scenario < 3; scenario++) begin
            restart();
            if (scenario == 2) begin
                // The final CPU bus cycle arms the DMA, which must now finish independently.
                do @(negedge clk); while (!as || addr != CDIC_CONTROL || !write_strobe || !cdic_ack);
            end else begin
                do @(negedge clk); while (writes < 2 || memory_wait < 2 || memory_address != DATA_ADDRESS ||
                                           write_strobe != (scenario == 1));
            end
            before_pause = completed;
            pause_request = 1;
            #1;
            if (cpu_quiet) $fatal(1, "CPU acknowledged before its pending transaction was committed");
            wait (cpu_quiet);
            @(negedge clk);
            if (completed != before_pause + 1)
                $fatal(1, "The CPU did not complete exactly one pending access");
            held_pc = processor.exec_pc;
            held_d0 = processor.compare_d0;
            if (scenario == 2) begin
                if (dma_quiet || pause_media) $fatal(1, "Media drain started before the CDIC finished DMA");
                wait (dma_quiet);
                @(negedge clk);
                if (dma_words != 2 || controller.mem.ram['h20] != 16'h1357 || controller.mem.ram['h21] != 16'h2468)
                    $fatal(1, "CDIC DMA did not transfer both words while the CPU was held");
            end
            held_count = completed;
            // DMA release precedes the media and A/V phases by a few core clocks.
            wait (pause_av);
            repeat (12) begin
                @(negedge clk);
                if (!cpu_quiet || as || uds || lds || completed != held_count ||
                    processor.exec_pc != held_pc || processor.compare_d0 != held_d0)
                    $fatal(1, "CPU made progress after acknowledging pause");
                if (!pause_av || snapshot_ready)
                    $fatal(1, "Capture did not wait for the A/V acknowledgement");
            end
            av_quiet = 1;
            wait (snapshot_ready);
            @(negedge clk);
            held_timer = {processor.timer0, processor.timer0_internal_cnt};
            held_uart_phases = {processor.uart_rx_inst.cycle_cnt, processor.uart_tx_inst.cycle_cnt};
            repeat (210) begin
                @(negedge clk);
                if ({processor.timer0, processor.timer0_internal_cnt} != held_timer ||
                    {processor.uart_rx_inst.cycle_cnt, processor.uart_tx_inst.cycle_cnt} != held_uart_phases)
                    $fatal(1, "The SCC68070 timer or UART counter advanced while parked");
            end
            pause_request = 0;
            wait (!pause_av);
            @(negedge clk);
            av_quiet = 0;
            next_timer = held_timer[7:0] == 8'd191 ? {held_timer[23:8] + 16'd1, 8'd0} : held_timer + 1'b1;
            @(negedge clk);
            if ({processor.timer0, processor.timer0_internal_cnt} != next_timer)
                $fatal(1, "Timer did not resume from its previous prescaler phase");
            wait (completed == TRACE_LENGTH);
            @(negedge clk);
            for (int index = 0; index < TRACE_LENGTH; index++) begin
                if (trace[index] !== reference_trace[index])
                    $fatal(1, "Scenario %0d diverged at access %0d", scenario, index);
            end
        end
        $display("PASS: SCC68070 pauses timer and UART, drains DMA and reproduces %0d bus accesses", TRACE_LENGTH);
        $finish;
    end

    initial begin
        #200000;
        $fatal(1, "Timed out in the SCC68070 pause test");
    end
endmodule

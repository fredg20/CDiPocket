`timescale 1ns/1ps

module cdi_slave_rom_tb;
    localparam [31:0] APF_COMMAND = 32'hF8000000;
    localparam [31:0] ROM_BASE = 32'h10000000;

    reg clk = 0;
    reg wr = 0;
    reg rd = 0;
    reg [31:0] address = 0;
    reg [31:0] write_data = 0;
    wire [31:0] apf_data, rom_data;
    wire rom_ready, rom_error, rom_hit;
    wire [31:0] read_data = address[31:24] == 8'hF8 ? apf_data
                          : (rom_hit && rom_ready ? rom_data : 32'd0);
    wire request, complete, request_ok;
    wire [15:0] slot;
    wire [31:0] size;
    reg [12:0] core_addr = 0;
    reg core_accept = 0;
    wire [7:0] core_data;
    wire [31:0] rom_crc;
    reg boot_done = 0, setup_done = 0, running = 0;
    integer word_index;

    always #5 clk = ~clk;

    core_bridge_cmd apf (
        .clk(clk),
        .bridge_endian_little(1'b0),
        .bridge_addr(address),
        .bridge_wr(wr),
        .bridge_wr_data(write_data),
        .bridge_rd(rd),
        .bridge_rd_data(apf_data),
        .status_boot_done(boot_done),
        .status_setup_done(setup_done),
        .status_running(running),
        .dataslot_requestwrite(request),
        .dataslot_requestwrite_id(slot),
        .dataslot_requestwrite_size(size),
        .dataslot_requestwrite_ack(request),
        .dataslot_requestwrite_ok(request_ok),
        .dataslot_allcomplete(complete)
    );
    cdi_slave_rom #(.TRACK_IDENTITY(1)) dut (
        .clk(clk), .request_write(request), .request_id(slot), .request_size(size),
        .request_ok, .all_complete(complete), .bridge_addr(address), .bridge_wr(wr),
        .bridge_wr_data(write_data), .bridge_rd(rd), .bridge_hit(rom_hit), .bridge_rd_data(rom_data),
        .core_clk(clk), .core_addr, .core_accept, .core_data, .rom_ready, .rom_error, .rom_crc
    );

    task write_word(input [31:0] addr, input [31:0] value);
        begin
            @(negedge clk);
            address = addr;
            write_data = value;
            wr = 1;
            @(negedge clk);
            wr = 0;
        end
    endtask

    task expect_word(input [31:0] addr, input [31:0] expected);
        begin
            @(negedge clk);
            address = addr;
            rd = 1;
            @(negedge clk);
            if (read_data !== expected)
                $fatal(1, "Read at %h: got %h, expected %h", addr, read_data, expected);
            rd = 0;
        end
    endtask

    task command(input [15:0] opcode, input [15:0] result);
        begin
            write_word(APF_COMMAND, {16'h434D, opcode});
            repeat (8) @(negedge clk);
            expect_word(APF_COMMAND, {16'h4F4B, result});
        end
    endtask

    task request_slot(input [31:0] id, input [31:0] bytes, input [15:0] result);
        begin
            write_word(APF_COMMAND + 32'h20, id);
            write_word(APF_COMMAND + 32'h24, bytes);
            command(16'h0082, result);
        end
    endtask

    initial begin
        // The Quartus template relies on FPGA power-up values for these registers.
        apf.hstate = 0;
        apf.tstate = 0;
        apf.host_cmd_start = 0;
        repeat (5) @(negedge clk);

        command(16'h0000, 1);
        boot_done = 1;
        command(16'h0000, 2);
        setup_done = 1;
        command(16'h0000, 3);
        running = 1;
        command(16'h0000, 4);

        request_slot(2, 8192, 2);
        request_slot(1, 8191, 2);
        if (!rom_error)
            $fatal(1, "Bad size was not detected");

        request_slot(1, 8192, 0);
        write_word(ROM_BASE, 32'h01234567);
        command(16'h008F, 0);
        if (rom_ready || !rom_error)
            $fatal(1, "Partial transfer should fail");
        expect_word(ROM_BASE, 0);

        request_slot(1, 8192, 0);
        write_word(ROM_BASE + 4, 32'h01234567);
        command(16'h008F, 0);
        if (rom_ready || !rom_error)
            $fatal(1, "Out-of-order transfer should fail");

        request_slot(1, 8192, 0);
        for (word_index = 0; word_index < 2048; word_index = word_index + 1)
            write_word(ROM_BASE + 4*word_index, 32'h01234567 ^ word_index);
        if (rom_ready || rom_error)
            $fatal(1, "ROM must stay pending until APF signals completion");
        command(16'h008F, 0);
        if (!rom_ready || rom_error)
            $fatal(1, "Complete retry did not become ready");
        for (word_index = 0; word_index < 2048; word_index = word_index + 1)
            expect_word(ROM_BASE + 4*word_index, 32'h01234567 ^ word_index);
        expect_word(ROM_BASE + 32'd8192, 0);
        write_word(ROM_BASE, 32'hFFFFFFFF);
        expect_word(ROM_BASE, 32'h01234567);
        for (word_index = 0; word_index < 4; word_index = word_index + 1) begin
            core_addr = word_index;
            @(negedge clk);
            if (core_data !== (8'h01 + 8'h22*word_index[7:0]))
                $fatal(1, "SLAVE bytes out of order at %h: %h", core_addr, core_data);
        end
        core_addr = 0;
        @(negedge clk);
        core_accept = 1;
        for (word_index = 1; word_index < 8192; word_index = word_index + 1) begin
            core_addr = word_index[12:0];
            @(negedge clk);
        end
        @(negedge clk);
        core_accept = 0;
        if (rom_crc !== 32'hc66339d4)
            $fatal(1, "CRC of the bytes received by the SLAVE was %h", rom_crc);

        $display("PASS: APF slot commands, complete SLAVE ROM readback and resident CRC");
        $finish;
    end
endmodule

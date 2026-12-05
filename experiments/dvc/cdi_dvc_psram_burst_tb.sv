`timescale 1ns/1ps

module cdi_dvc_psram_burst_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg [20:0] addr = 0;
    reg read = 0, write = 0;
    reg [7:0] burst_count = 0;
    reg [63:0] write_data = 0;
    reg [7:0] byte_enable = 0;
    wire busy, read_valid, trace_busy;
    wire [63:0] read_data;
    wire [1:0] trace_read, trace_write;
    wire [21:16] ram_a;
    wire [15:0] ram0_dq, ram1_dq;
    wire [1:0] ram_wait, ram_ce_n;
    wire ram_clk, ram_adv_n, ram_cre, ram_oe_n, ram_we_n;
    wire [3:0] ram_byte_n;

    cdi_dvc_psram_burst dut (.ram0_dq, .ram1_dq, .*);
    cdi_dvc_burst_ram_model #(.ADDRESS_BITS(9), .WAIT_CLOCKS(3)) memory0 (
        .clk, .ram_clk, .adv_n(ram_adv_n), .ce_n(ram_ce_n[0]), .cre(ram_cre),
        .oe_n(ram_oe_n), .we_n(ram_we_n), .byte_n(ram_byte_n[1:0]),
        .ram_a, .dq(ram0_dq), .ram_wait(ram_wait[0])
    );
    cdi_dvc_burst_ram_model #(.ADDRESS_BITS(9), .WAIT_CLOCKS(5)) memory1 (
        .clk, .ram_clk, .adv_n(ram_adv_n), .ce_n(ram_ce_n[1]), .cre(ram_cre),
        .oe_n(ram_oe_n), .we_n(ram_we_n), .byte_n(ram_byte_n[3:2]),
        .ram_a, .dq(ram1_dq), .ram_wait(ram_wait[1])
    );

    task put(input [20:0] word_addr, input [63:0] data, input [7:0] mask);
        @(negedge clk);
        while (busy) @(negedge clk);
        addr = word_addr;
        write_data = data;
        byte_enable = mask;
        write = 1;
        @(negedge clk);
        write = 0;
        while (busy) @(negedge clk);
    endtask

    reg [63:0] expected [12];
    integer cycles = 0, start_cycle;
    always @(posedge clk) cycles <= cycles + 1;
    localparam [20:0] START_ADDR = 21'h1ffffc;
    initial begin
        for (integer i = 0; i < 12; i = i + 1) begin
            expected[i] = 64'h0123456789abcdef + (64'h0100010001000100 * 64'(i));
            put(START_ADDR + 21'(i), expected[i], 8'hff);
        end
        put(START_ADDR + 21'd2, 64'h1133557799bbddff, 8'h42);
        expected[2][15:8] = 8'hdd;
        expected[2][55:48] = 8'h33;
        put(START_ADDR + 21'd6, 64'hffffffffffffffff, 8'h00);

        @(negedge clk);
        addr = START_ADDR;
        burst_count = 12;
        read = 1;
        start_cycle = cycles;
        @(negedge clk);
        read = 0;
        for (integer i = 0; i < 12; i = i + 1) begin
            while (!read_valid) @(negedge clk);
            if (read_data !== expected[i] || busy != (i != 11))
                $fatal(1, "read word %0d got %h expected %h, busy %b", i, read_data, expected[i], busy);
            @(negedge clk);
        end
        if (cycles - start_cycle >= 140) $fatal(1, "burst did not shorten the read");
        $display("PASS: 12 words in %0d cycles, wrap, byte masks and independent WAIT verified", cycles - start_cycle - 1);
        $finish;
    end

    initial begin
        #150000;
        $fatal(1, "burst test timeout");
    end
endmodule

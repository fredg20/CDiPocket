`timescale 1ns/1ps
module cdi_dvc_psram_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg [20:0] addr = 0;
    reg read = 0, write = 0;
    reg [7:0] burst_count = 0;
    reg [63:0] write_data = 0;
    reg [7:0] byte_enable = 0;
    wire busy, read_valid, psram_read, psram_write;
    wire [63:0] read_data;
    wire [22:0] psram_addr;
    wire [15:0] psram_data;
    wire [1:0] psram_byte_enable;
    reg psram_busy = 0, psram_valid = 0;
    reg [15:0] psram_read_data = 0;
    cdi_dvc_psram dut(.*);

    reg [15:0] memory [0:15];
    integer delay = 0;
    integer transfers = 0;
    reg pending_read;
    reg [3:0] pending_addr;
    always @(posedge clk) begin
        psram_valid <= 0;
        if (psram_read || psram_write) begin
            if (psram_busy) $fatal(1, "request during busy");
            if (psram_addr[22:4] != (psram_addr[3] ? 19'h3ffff : 19'h40000))
                $fatal(1, "incorrect address %h", psram_addr);
            transfers <= transfers + 1;
            psram_busy <= 1;
            delay <= 3;
            pending_read <= psram_read;
            pending_addr <= psram_addr[3:0];
            if (psram_write) begin
                if (psram_byte_enable[0]) memory[psram_addr[3:0]][7:0] <= psram_data[7:0];
                if (psram_byte_enable[1]) memory[psram_addr[3:0]][15:8] <= psram_data[15:8];
            end
        end else if (psram_busy) begin
            delay <= delay - 1;
            if (delay == 1) begin
                psram_busy <= 0;
                psram_valid <= pending_read;
                psram_read_data <= memory[pending_addr];
            end
        end
    end

    task put(input [20:0] address, input [63:0] data, input [7:0] mask);
        @(negedge clk);
        wait (!busy);
        addr = address;
        write_data = data;
        byte_enable = mask;
        write = 1;
        @(negedge clk);
        write = 0;
        wait (!busy);
    endtask

    initial begin
        put(21'h0ffffe, 64'h0011223344556677, 8'hff);
        put(21'h0fffff, 64'h8899aabbccddeeff, 8'hff);
        put(21'h100000, 64'h1032547698badcfe, 8'hff);
        put(21'h100000, 64'h0123456789abcdef, 8'h22);
        @(negedge clk);
        addr = 21'h0ffffe;
        burst_count = 3;
        read = 1;
        @(negedge clk);
        read = 0;
        @(posedge read_valid);
        if (read_data !== 64'h0011223344556677 || !busy) $fatal(1, "word 1 %h", read_data);
        @(posedge read_valid);
        if (read_data !== 64'h8899aabbccddeeff || !busy) $fatal(1, "word 2 %h", read_data);
        @(posedge read_valid);
        if (read_data !== 64'h1032457698bacdfe || busy) $fatal(1, "word 3 %h", read_data);
        if (transfers != 26) $fatal(1, "unexpected PSRAM transfer count %d", transfers);
        $display("PASS: byte masks and three-word burst crossing the PSRAM bank boundary");
        $finish;
    end
    initial begin
        #30000;
        $fatal(1, "timeout");
    end
endmodule

module cdi_dvc_dual_psram_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg [20:0] addr = 0;
    reg read = 0, write = 0;
    reg [7:0] burst_count = 0;
    reg [63:0] write_data = 0;
    reg [7:0] byte_enable = 0;
    wire busy, read_valid;
    wire [63:0] read_data;
    wire [22:0] psram_addr;
    wire [1:0] psram_read, psram_write;
    wire [31:0] psram_data;
    wire [3:0] psram_byte_enable;
    reg [1:0] psram_busy = 0, psram_valid = 0;
    reg [31:0] psram_read_data = 0;
    cdi_dvc_psram #(.PORTS(2)) dut (.*);

    integer paired = 0;
    always @(posedge clk) begin
        if ((&psram_read) || (&psram_write)) paired <= paired + 1;
    end

    wire [31:0] transfers [2];
    for (genvar p = 0; p < 2; p++) begin : g_memory
        reg [15:0] memory [0:7];
        integer delay = 0;
        integer requests = 0;
        reg pending_read;
        reg [2:0] pending_addr;
        assign transfers[p] = requests;

        always @(posedge clk) begin
            psram_valid[p] <= 0;
            psram_read_data[p*16 +: 16] <= 0;
            if (psram_read[p] || psram_write[p]) begin
                if (psram_busy[p]) $fatal(1, "request during busy on port %d", p);
                if (psram_addr < 23'h1ffffc || psram_addr > 23'h200001)
                    $fatal(1, "incorrect address %h", psram_addr);
                requests <= requests + 1;
                psram_busy[p] <= 1;
                delay <= 2 + 2*p;
                pending_read <= psram_read[p];
                pending_addr <= psram_addr[2:0];
                if (psram_write[p]) begin
                    if (psram_byte_enable[2*p]) memory[psram_addr[2:0]][7:0] <= psram_data[16*p +: 8];
                    if (psram_byte_enable[2*p+1]) memory[psram_addr[2:0]][15:8] <= psram_data[16*p+8 +: 8];
                end
            end else if (psram_busy[p]) begin
                delay <= delay - 1;
                if (delay == 1) begin
                    psram_busy[p] <= 0;
                    psram_valid[p] <= pending_read;
                    psram_read_data[p*16 +: 16] <= memory[pending_addr];
                end
            end
        end
    end

    task put(input [20:0] address, input [63:0] data, input [7:0] mask);
        @(negedge clk);
        wait (!busy);
        addr = address;
        write_data = data;
        byte_enable = mask;
        write = 1;
        @(negedge clk);
        write = 0;
        wait (!busy);
    endtask

    task check_word(input [63:0] expected, input more);
        @(posedge read_valid);
        #1;
        if (read_data !== expected || busy !== more)
            $fatal(1, "expected word %h and busy %b, got %h and %b", expected, more, read_data, busy);
    endtask

    initial begin
        put(21'h0ffffe, 64'h0011223344556677, 8'hff);
        put(21'h0fffff, 64'h8899aabbccddeeff, 8'hff);
        put(21'h100000, 64'h1032547698badcfe, 8'hff);
        put(21'h100000, 64'h0123456789abcdef, 8'h42);
        put(21'h0fffff, 64'h0000000000001234, 8'h03);
        put(21'h0ffffe, 64'hffffffffffffffff, 8'h00);
        @(negedge clk);
        addr = 21'h0ffffe;
        burst_count = 3;
        read = 1;
        @(negedge clk);
        read = 0;
        check_word(64'h0011223344556677, 1);
        check_word(64'h8899aabbccdd1234, 1);
        check_word(64'h1023547698bacdfe, 0);
        if (paired != 12 || transfers[0] != 14 || transfers[1] != 13)
            $fatal(1, "wrong transfer counts: paired %d, per port %d %d", paired, transfers[0], transfers[1]);
        $display("PASS: dual PSRAM order, byte masks and parallel transfers with unequal response times");
        $finish;
    end

    initial begin
        #30000;
        $fatal(1, "timeout");
    end
endmodule

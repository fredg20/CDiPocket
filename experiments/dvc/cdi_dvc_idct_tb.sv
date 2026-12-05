`timescale 1ns/1ps

module cdi_dvc_idct_tb;
    reg clk = 0, reset = 1, start = 0;
    always #5 clk = ~clk;
    reg [10:0] base_address = 0;
    wire busy, write;
    wire [10:0] address;
    wire [31:0] write_data;
    reg [31:0] read_data;
    reg [31:0] memory [2048];
    reg [31:0] vectors [128 * 128];
    integer clocks = 0;

    cdi_dvc_idct dut (.*);
    always @(posedge clk) begin
        read_data <= memory[address];
        if (write) memory[address] <= write_data;
    end

    initial begin
        $readmemh("idct-vectors.hex", vectors);
        repeat (2) @(negedge clk);
        reset = 0;
        for (int block_index = 0; block_index < 128; block_index++) begin
            base_address = 11'((block_index % 28) * 72);
            for (int i = 0; i < 64; i++) memory[int'(base_address) + i] = vectors[block_index * 128 + i];
            start = 1;
            @(negedge clk);
            start = 0;
            clocks = 0;
            while (busy && clocks < 500) begin
                @(negedge clk);
                clocks++;
            end
            if (busy) $fatal(1, "block timed out");
            for (int i = 0; i < 64; i++)
                if (memory[int'(base_address) + i] !== vectors[block_index * 128 + i + 64])
                    $fatal(1, "block %0d coefficient %0d got %h expected %h", block_index, i,
                           memory[int'(base_address) + i], vectors[block_index * 128 + i + 64]);
        end
        $display("PASS: 128 bit-exact IDCT blocks, %0d cycles per block", clocks);
        $finish;
    end
endmodule

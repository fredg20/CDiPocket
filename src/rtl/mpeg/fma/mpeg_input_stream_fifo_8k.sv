`timescale 1 ns / 1 ps


// https://www.intel.com/content/www/us/en/docs/programmable/683082/21-3/mixed-width-dual-port-ram.html
// A byte write port and a 32-bit read port share the stream RAM.
module mpeg_input_stream_fifo_8k #(
    parameter BYTE_ADDRESS_BITS = 13
) (
    input [BYTE_ADDRESS_BITS-1:0] waddr,
    input [7:0] wdata,
    input we,
    input clk,
    input [BYTE_ADDRESS_BITS-3:0] raddr,
    output logic [31:0] q
);

    logic [3:0][7:0] ram[1 << (BYTE_ADDRESS_BITS-2)];
    always_ff @(posedge clk) begin
        if (we) ram[waddr[BYTE_ADDRESS_BITS-1:2]][waddr[1:0]] <= wdata;
        q <= ram[raddr];
    end
endmodule : mpeg_input_stream_fifo_8k


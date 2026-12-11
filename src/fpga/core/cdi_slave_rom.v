module cdi_slave_rom #(parameter TRACK_IDENTITY = 0) (
    input  wire        clk,
    input  wire        request_write,
    input  wire [15:0] request_id,
    input  wire [31:0] request_size,
    output wire        request_ok,
    input  wire        all_complete,
    input  wire [31:0] bridge_addr,
    input  wire        bridge_wr,
    input  wire [31:0] bridge_wr_data,
    input  wire        bridge_rd,
    output wire        bridge_hit,
    output reg  [31:0] bridge_rd_data,
    input  wire        core_clk,
    input  wire [12:0] core_addr,
    input  wire        core_accept,
    output wire [7:0]  core_data,
    output reg         rom_ready = 0,
    output reg         rom_error = 0,
    output wire [31:0] rom_crc
);
    localparam [15:0] SLOT_ID = 16'd1;
    localparam [31:0] ROM_BASE = 32'h10000000;
    localparam [11:0] ROM_WORDS = 12'd2048;
    localparam [31:0] ROM_BYTES = 32'd8192;

    reg [31:0] rom [0:ROM_WORDS-1];
    reg [11:0] next_word = 0;
    reg loading = 0;
    reg request_write_q = 0;

    wire request_for_rom = request_write && !request_write_q && request_id == SLOT_ID;
    wire [10:0] word_addr = bridge_addr[12:2];
    assign bridge_hit = bridge_addr[31:13] == ROM_BASE[31:13];
    assign request_ok = request_id == SLOT_ID && request_size == ROM_BYTES;
    wire write_in_order = bridge_addr[1:0] == 0
                       && {1'b0, word_addr} == next_word;
    wire rom_write_strobe = bridge_wr && bridge_hit;
    wire write_rom = loading && !rom_error && rom_write_strobe && write_in_order;
    wire invalid_write = rom_write_strobe && !write_in_order;
    wire transfer_ok = !rom_error && !invalid_write
                    && (next_word == ROM_WORDS || (write_rom && next_word == ROM_WORDS-1'b1));

    generate if (TRACK_IDENTITY) begin : identity
        reg [31:0] crc = 32'hffffffff;
        function [31:0] crc_byte(input [31:0] previous, input [7:0] data);
            integer index;
            begin
                crc_byte = previous;
                for (index = 7; index >= 0; index = index - 1)
                    crc_byte = (crc_byte << 1) ^ ((crc_byte[31] ^ data[index]) ? 32'h04c11db7 : 32'd0);
            end
        endfunction
        // Follow the bytes actually written into the SLAVE, after the clock
        // crossing and byte selection. The first accepted byte starts the CRC.
        always @(posedge core_clk)
            if (core_accept) crc <= crc_byte(core_start ? 32'hffffffff : crc, core_data);
        assign rom_crc = crc;
    end else begin : without_identity
        assign rom_crc = 0;
    end endgenerate

    // The APF bridge is configured for big endian. Keep each word in bus order.
    always @(posedge clk) begin
        if (write_rom)
            rom[word_addr] <= bridge_wr_data;
        if (bridge_rd && bridge_hit)
            bridge_rd_data <= rom[word_addr];
    end

    reg [31:0] core_word;
    reg [1:0] core_lane;
    reg core_start;
    always @(posedge core_clk) begin
        core_word <= rom[core_addr[12:2]];
        core_lane <= core_addr[1:0];
        core_start <= core_addr == 0;
    end
    assign core_data = core_word[31 - {core_lane, 3'b000} -: 8];

    always @(posedge clk) begin
        request_write_q <= request_write;
        if (request_for_rom) begin
            loading <= request_ok;
            next_word <= 0;
            rom_ready <= 0;
            rom_error <= !request_ok;
        end else if (loading) begin
            if (write_rom)
                next_word <= next_word + 1'b1;
            if (invalid_write)
                rom_error <= 1;
            if (all_complete) begin
                loading <= 0;
                rom_ready <= transfer_ok;
                rom_error <= !transfer_ok;
            end
        end
    end
endmodule

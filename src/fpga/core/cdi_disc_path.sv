// Inspect APF's slot path. A CUE can reuse its directory in the Open File
// parameter block by replacing the last component with the referenced BIN.
module cdi_disc_path (
    input  wire        clk,
    input  wire        clear,
    input  wire        bridge_rd,
    input  wire        bridge_wr,
    input  wire [31:0] bridge_addr,
    input  wire [31:0] bridge_data,
    input  wire        scan,
    input  wire        append_byte,
    input  wire [7:0]  append_index,
    input  wire [7:0]  append_data,
    output wire        bridge_selected,
    output wire [31:0] bridge_rd_data,
    output reg         done = 0,
    output reg         ntsc = 0,
    output reg         cue = 0,
    output reg  [7:0]  directory_length = 0
);
    localparam [31:0] PATH_BASE = 32'h15000000;

    reg [6:0] words = 0;
    reg [7:0] index = 0;
    reg [31:0] path_word;
    reg read_parameters = 0;
    reg busy = 0, word_ready = 0;
    reg [63:0] suffix = 0;
    reg ntsc_tag = 0, pal_tag = 0;
    wire [7:0] byte_value = path_word[31 - {index[1:0], 3'b000} -: 8];
    wire [7:0] lower = byte_value >= "A" && byte_value <= "Z" ? byte_value | 8'h20 : byte_value;
    wire [63:0] new_suffix = {suffix[55:0], lower};
    wire write_word = bridge_wr && bridge_addr == (PATH_BASE | {23'd0, words, 2'b00}) && words < 64;
    wire [5:0] read_index = busy ? index[7:2] : bridge_addr[7:2];
    assign bridge_selected = bridge_addr[31:9] == PATH_BASE[31:9];
    wire host_read = bridge_rd && bridge_selected;
    // APF's burst read takes the previous word while the read strobe
    // fetches the next one. Keep the flags and size in the same pipeline.
    assign bridge_rd_data = read_parameters ? 32'd0 : path_word;

    genvar lane;
    generate
        for (lane = 0; lane < 4; lane = lane + 1) begin : path_ram
            reg [7:0] bytes [0:63];
            wire append_lane = append_byte && append_index[1:0] == lane;
            always @(posedge clk) begin
                if (write_word || append_lane)
                    bytes[write_word ? words[5:0] : append_index[7:2]] <=
                        write_word ? bridge_data[31-lane*8 -: 8] : append_data;
                if (busy || host_read)
                    path_word[31-lane*8 -: 8] <= bytes[read_index];
            end
        end
    endgenerate

    always @(posedge clk) begin
        done <= 0;
        if (host_read)
            read_parameters <= bridge_addr[8];
        if (clear) begin
            words <= 0;
            busy <= 0;
        end else if (write_word) begin
            words <= words + 1'b1;
        end

        if (scan) begin
            index <= 0;
            directory_length <= 0;
            suffix <= 0;
            ntsc_tag <= 0;
            pal_tag <= 0;
            word_ready <= 0;
            busy <= 1;
            ntsc <= 0;
            cue <= 0;
        end else if (busy && !clear) begin
            word_ready <= !word_ready;
            if (word_ready) begin
                if ({1'b0, index[7:2]} >= words) begin
                    done <= 1;
                    busy <= 0;
                end else if (byte_value == 0) begin
                    ntsc <= ntsc_tag && !pal_tag;
                    cue <= suffix[31:0] == ".cue";
                    done <= 1;
                    busy <= 0;
                end else if (index == 8'hff) begin
                    done <= 1;
                    busy <= 0;
                end else begin
                    index <= index + 1'b1;
                    if (byte_value == "/" || byte_value == 8'h5c) begin
                        directory_length <= index + 1'b1;
                        suffix <= 0;
                        ntsc_tag <= 0;
                        pal_tag <= 0;
                    end else begin
                        suffix <= new_suffix;
                        if (new_suffix[39:0] == "(usa)" || new_suffix[55:0] == "(japan)" ||
                            new_suffix[63:0] == "(canada)" || new_suffix[47:0] == "(ntsc)")
                            ntsc_tag <= 1;
                        if (new_suffix[63:0] == "(europe)" || new_suffix[55:0] == "(world)" ||
                            new_suffix[39:0] == "(pal)")
                            pal_tag <= 1;
                    end
                end
            end
        end
    end
endmodule

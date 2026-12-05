// Readable hexadecimal telemetry on the Pocket without JTAG.
module cdi_sdram_test_screen (
    input  wire        clk,
    input  wire        hblank,
    input  wire        vblank,
    input  wire        done,
    output wire [3:0]  row,
    input  wire [24:0] address,
    input  wire [15:0] expected,
    input  wire [15:0] early,
    input  wire [15:0] observed,
    input  wire [15:0] late,
    input  wire        match_word,
    output reg  [23:0] rgb
);
    reg [10:0] h = 0;
    reg [8:0] v = 0;
    reg prev_hblank = 0;
    always @(posedge clk) begin
        prev_hblank <= hblank;
        if (hblank) h <= 0;
        else h <= h + 1'b1;
        if (vblank) v <= 0;
        else if (hblank && !prev_hblank) v <= v + 1'b1;
    end

    // APF skips three of four 30 MHz ticks, leaving a 384x280 raster.
    wire [8:0] x = h[10:2];
    wire [8:0] table_x = x - 9'd30;
    wire [8:0] table_y = v - 9'd12;
    wire [4:0] cell_x = 5'(table_x / 12);
    wire [3:0] cell_y = 4'(table_y / 24);
    wire [3:0] sub_x = 4'(table_x % 12);
    wire [4:0] sub_y = 5'(table_y % 24);
    wire [1:0] dot_x = 2'(sub_x / 3);
    wire [2:0] dot_y = sub_y[4:2];
    wire in_table = x >= 30 && x < 354 && v >= 12 && v < 252;
    assign row = cell_y > 0 && cell_y <= 9 ? cell_y - 1'b1 : 0;

    function automatic [7:0] hex_digit(input [3:0] nibble);
        hex_digit = nibble < 10 ? 8'h30 + {4'b0, nibble} : 8'h41 + {4'b0, nibble} - 8'd10;
    endfunction

    function automatic [14:0] glyph(input [7:0] ch);
        case (ch)
            "0": glyph = 15'b111_101_101_101_111;
            "1": glyph = 15'b010_110_010_010_111;
            "2": glyph = 15'b111_001_111_100_111;
            "3": glyph = 15'b111_001_111_001_111;
            "4": glyph = 15'b101_101_111_001_001;
            "5": glyph = 15'b111_100_111_001_111;
            "6": glyph = 15'b111_100_111_101_111;
            "7": glyph = 15'b111_001_010_010_010;
            "8": glyph = 15'b111_101_111_101_111;
            "9": glyph = 15'b111_101_111_001_111;
            "A": glyph = 15'b010_101_111_101_101;
            "B": glyph = 15'b110_101_110_101_110;
            "C": glyph = 15'b111_100_100_100_111;
            "D": glyph = 15'b110_101_101_101_110;
            "E": glyph = 15'b111_100_110_100_111;
            "F": glyph = 15'b111_100_110_100_100;
            "L": glyph = 15'b100_100_100_100_111;
            "N": glyph = 15'b101_111_111_111_101;
            "R": glyph = 15'b110_101_110_101_101;
            "S": glyph = 15'b111_100_111_001_111;
            "T": glyph = 15'b111_010_010_010_010;
            default: glyph = 0;
        endcase
    endfunction

    localparam [215:0] HEADERS = "ADDR    SENT EARL READ LATE";
    reg [7:0] character;
    reg [14:0] character_pixels;
    reg [23:0] foreground;
    always @* begin
        character = " ";
        foreground = 24'hDDE8F4;
        if (in_table) begin
            if (cell_y == 0) begin
                character = HEADERS[215 - 8*cell_x -: 8];
                foreground = 24'h8DC2FF;
            end else if (cell_x < 7) begin
                character = hex_digit(28'(address) >> (4*(6-cell_x)));
            end else if (cell_x >= 8 && cell_x <= 11) begin
                character = hex_digit(expected >> (4*(11-cell_x)));
            end else if (cell_x >= 13 && cell_x <= 16) begin
                character = hex_digit(early >> (4*(16-cell_x)));
            end else if (cell_x >= 18 && cell_x <= 21) begin
                character = hex_digit(observed >> (4*(21-cell_x)));
                foreground = !done ? 24'hFFD36A : (match_word ? 24'h7FFF9E : 24'hFF7676);
            end else if (cell_x >= 23 && cell_x <= 26) begin
                character = hex_digit(late >> (4*(26-cell_x)));
            end
        end
        character_pixels = glyph(character);
        rgb = 24'h101922;
        if (in_table && dot_x < 3 && dot_y < 5 && character_pixels[14 - (3*dot_y + dot_x)])
            rgb = foreground;
    end
endmodule

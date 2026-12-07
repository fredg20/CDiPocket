// Parse one raw CD-i track from a CUE and append its FILE name to the
// directory of the selected CUE in APF's Open File parameter buffer.
module cdi_cue (
    input  wire        clk,
    input  wire        load_word,
    input  wire [9:0]  load_index,
    input  wire [31:0] load_data,
    input  wire        start,
    input  wire [12:0] file_bytes,
    input  wire [7:0]  directory_length,
    output wire        path_write,
    output wire [7:0]  path_index,
    output wire [7:0]  path_byte,
    output reg         done = 0,
    output reg         valid = 0
);
    typedef enum logic [3:0] {
        KEYWORD, FILENAME, FILE_GAP, FILE_TYPE, TRACK_NUMBER, TRACK_MODE,
        INDEX_NUMBER, INDEX_TIME, PREGAP_TIME, LINE_END, METADATA
    } phase_t;
    phase_t phase = KEYWORD;

    reg [31:0] cue_ram [0:1023];
    reg [31:0] cue_word;
    reg [12:0] cursor = 0;
    always @(posedge clk) begin
        if (load_word)
            cue_ram[load_index] <= load_data;
        cue_word <= cue_ram[cursor[11:2]];
    end

    reg busy = 0, word_ready = 0, finishing = 0, invalid = 0;
    reg [1:0] bom_left = 0;
    reg [95:0] token = 0;
    reg [3:0] token_length = 0;
    reg [7:0] name_index = 0;
    reg [31:0] name_suffix = 0;
    reg quoted_name = 0;
    reg has_file = 0, has_track = 0, has_index0 = 0, has_index1 = 0, has_pregap = 0;
    reg index_is_zero = 0;
    wire eof = cursor == file_bytes;
    wire [7:0] ch = eof ? 8'h0a : cue_word[31 - {cursor[1:0], 3'b000} -: 8];
    wire [7:0] upper = ch >= "a" && ch <= "z" ? ch & 8'hdf : ch;
    wire spacing = ch == " " || ch == 8'h09;
    wire line_break = ch == 8'h0d || ch == 8'h0a;
    wire separator = spacing || line_break;
    wire consume = busy && word_ready && !finishing;
    wire name_empty = name_index == directory_length;
    wire start_quote = name_empty && !quoted_name && ch == 8'h22;
    wire end_name = quoted_name ? ch == 8'h22 : separator && !name_empty;
    wire add_char = !start_quote && !end_name && !line_break && (quoted_name || !spacing);
    wire name_char_ok = ch >= 8'h20 && ch != "/" && ch != 8'h5c &&
                        ch != ":" && ch != 8'h22 && name_index != 8'hff;
    assign path_write = consume && phase == FILENAME &&
                        (end_name || (add_char && name_char_ok));
    assign path_index = name_index;
    assign path_byte = end_name ? 8'd0 : ch;

    always @(posedge clk) begin
        done <= 0;
        if (start) begin
            cursor <= 0;
            phase <= KEYWORD;
            busy <= 1;
            word_ready <= 0;
            finishing <= 0;
            invalid <= directory_length == 0;
            bom_left <= 0;
            token <= 0;
            token_length <= 0;
            name_index <= directory_length;
            name_suffix <= 0;
            quoted_name <= 0;
            has_file <= 0;
            has_track <= 0;
            has_index0 <= 0;
            has_index1 <= 0;
            has_pregap <= 0;
            valid <= 0;
        end else if (busy) begin
            word_ready <= !word_ready;
            if (invalid || finishing) begin
                valid <= !invalid && has_file && has_track && has_index1;
                busy <= 0;
                done <= 1;
            end else if (consume) begin
                cursor <= cursor + 1'b1;
                finishing <= eof;
                if (cursor == 0 && ch == 8'hef) begin
                    bom_left <= 2;
                end else if (bom_left != 0) begin
                    invalid <= ch != (bom_left == 2 ? 8'hbb : 8'hbf);
                    bom_left <= bom_left - 1'b1;
                end else if (phase == FILENAME) begin
                    if (line_break) begin
                        invalid <= 1;
                    end else if (start_quote) begin
                        quoted_name <= 1;
                    end else if (end_name) begin
                        invalid <= name_empty || (name_suffix != ".BIN" && name_suffix != ".ISO");
                        phase <= quoted_name ? FILE_GAP : FILE_TYPE;
                    end else if (add_char) begin
                        invalid <= !name_char_ok;
                        name_index <= name_index + 1'b1;
                        name_suffix <= {name_suffix[23:0], upper};
                    end
                end else if (phase == FILE_GAP) begin
                    invalid <= !spacing;
                    phase <= FILE_TYPE;
                end else if (phase == METADATA || phase == LINE_END) begin
                    if (line_break)
                        phase <= KEYWORD;
                    else if (phase == LINE_END && !spacing)
                        invalid <= 1;
                end else if (!separator) begin
                    token <= {token[87:0], upper};
                    token_length <= token_length + 1'b1;
                    invalid <= token_length == 12 || ch < 8'h20;
                end else if (token_length == 0) begin
                    if (line_break && phase != KEYWORD)
                        invalid <= 1;
                end else begin
                    token <= 0;
                    token_length <= 0;
                    phase <= line_break ? KEYWORD : LINE_END;
                    case (phase)
                        KEYWORD: case (token)
                            "FILE": begin
                                invalid <= has_file || line_break;
                                phase <= FILENAME;
                            end
                            "TRACK": begin
                                invalid <= !has_file || has_track || line_break;
                                phase <= TRACK_NUMBER;
                            end
                            "INDEX": begin
                                invalid <= !has_track || has_index1 || line_break;
                                phase <= INDEX_NUMBER;
                            end
                            "PREGAP": begin
                                invalid <= !has_track || has_pregap || has_index0 || has_index1 || line_break;
                                phase <= PREGAP_TIME;
                            end
                            "REM", "TITLE", "PERFORMER", "SONGWRITER",
                            "CATALOG", "ISRC", "CDTEXTFILE":
                                phase <= line_break ? KEYWORD : METADATA;
                            default: invalid <= 1;
                        endcase
                        FILE_TYPE: begin
                            invalid <= token != "BINARY";
                            has_file <= 1;
                        end
                        TRACK_NUMBER: begin
                            invalid <= (token != "01" && token != "1") || line_break;
                            phase <= TRACK_MODE;
                        end
                        TRACK_MODE: begin
                            invalid <= token != "CDI/2352" && token != "MODE2/2352";
                            has_track <= 1;
                        end
                        INDEX_NUMBER: begin
                            index_is_zero <= token == "00" || token == "0";
                            invalid <= line_break || (token != "01" && token != "1" &&
                                       (has_index0 || (token != "00" && token != "0")));
                            phase <= INDEX_TIME;
                        end
                        INDEX_TIME: begin
                            invalid <= token != "00:00:00";
                            has_index0 <= has_index0 || index_is_zero;
                            has_index1 <= !index_is_zero;
                        end
                        PREGAP_TIME: begin
                            invalid <= token != "00:00:00" && token != "00:02:00";
                            has_pregap <= 1;
                        end
                        default: invalid <= 1;
                    endcase
                end
            end
        end
    end
endmodule

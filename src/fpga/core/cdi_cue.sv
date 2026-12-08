// Parse the tracks in one raw CUE file and append its FILE name to the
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
    output wire        track_write,
    output wire [6:0]  track_address,
    output wire [77:0] track_record,
    output reg  [6:0]  track_count = 0,
    output wire [18:0] gap_sectors,
    output reg  [18:0] last_index1 = 0,
    output reg         has_data = 0,
    output reg         first_track_data = 0,
    output reg         done = 0,
    output reg         valid = 0
);
    typedef enum logic [3:0] {
        KEYWORD, FILENAME, FILE_GAP, FILE_TYPE, TRACK_NUMBER, TRACK_MODE,
        INDEX_NUMBER, INDEX_TIME, PREGAP_TIME, FLAGS_VALUE, LINE_END, METADATA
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
    reg [7:0] next_track_bcd = 1;
    reg track_audio, track_dcp;
    reg [18:0] prior_index1, index0, pregap, previous_gaps;
    reg time_pending = 0, time_pregap;
    reg [1:0] time_step;
    reg [8:0] time_address;
    reg [7:0] time_seconds_bcd;
    reg [18:0] time_sector;
    (* ramstyle = "M10K" *) reg [18:0] msf_sectors [0:511];
    reg [18:0] time_term;
    initial begin
        for (integer i = 0; i < 512; i = i + 1)
            msf_sectors[i] = 19'((((i >> 4) & 15) * 10 + (i & 15)) * (i < 256 ? 4500 : 75));
    end
    always @(posedge clk)
        time_term <= msf_sectors[time_address];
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

    function automatic bit is_digit(input [7:0] digit);
        return digit >= "0" && digit <= "9";
    endfunction

    wire time_valid = token_length == 8 && token[47:40] == ":" && token[23:16] == ":" &&
                      is_digit(token[63:56]) && is_digit(token[55:48]) &&
                      is_digit(token[39:32]) && is_digit(token[31:24]) &&
                      is_digit(token[15:8]) && is_digit(token[7:0]) &&
                      token[39:32] <= "5" && (token[15:8] < "7" ||
                      (token[15:8] == "7" && token[7:0] <= "4"));
    wire [6:0] frames = token[11:8] * 7'd10 + {3'd0, token[3:0]};
    wire [18:0] file_track_start = has_index0 ? index0 : last_index1;
    wire [19:0] total_gaps = {1'b0, previous_gaps} + {1'b0, pregap};
    wire [19:0] disc_index1 = {1'b0, last_index1} + total_gaps;
    wire [18:0] disc_track_start = file_track_start + previous_gaps;
    wire [18:0] disc_file_start = file_track_start + total_gaps[18:0];
    wire track_complete = has_index1 && !total_gaps[19] && !disc_index1[19];
    wire track_keyword = consume && phase == KEYWORD && separator && token == "TRACK";
    assign track_write = busy && !invalid && !time_pending && track_complete && (finishing || track_keyword);
    assign track_address = track_count - 1'b1;
    assign gap_sectors = total_gaps[18:0];
    assign track_record = {track_audio, track_dcp, disc_track_start, disc_index1[18:0],
                           disc_file_start, gap_sectors};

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
            track_count <= 0;
            next_track_bcd <= 1;
            last_index1 <= 0;
            prior_index1 <= 0;
            pregap <= 0;
            previous_gaps <= 0;
            has_data <= 0;
            first_track_data <= 0;
            time_pending <= 0;
            valid <= 0;
        end else if (busy) begin
            word_ready <= !word_ready;
            if (!invalid && time_pending) begin
                // Add the minute and second contributions after their ROM reads.
                if (time_step != 0) begin
                    time_step <= time_step - 1'b1;
                    if (time_step == 3)
                        time_address <= {1'b1, time_seconds_bcd};
                    else
                        time_sector <= time_sector + time_term;
                end else begin
                    time_pending <= 0;
                    if (time_pregap) begin
                        invalid <= track_count == 1 ? time_sector != 0 && time_sector != 150 :
                                   !track_audio && time_sector != 0;
                        if (track_count != 1)
                            pregap <= time_sector;
                        has_pregap <= 1;
                    end else begin
                        invalid <= track_count == 1 ? time_sector != 0 :
                            time_sector <= prior_index1 || (!index_is_zero && has_index0 && time_sector < index0);
                        if (index_is_zero)
                            index0 <= time_sector;
                        else
                            last_index1 <= time_sector;
                        has_index0 <= has_index0 || index_is_zero;
                        has_index1 <= !index_is_zero;
                    end
                end
            end else if (invalid || finishing) begin
                valid <= !invalid && has_file && has_track && track_complete;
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
                                invalid <= !has_file || (has_track && !track_complete) || line_break;
                                prior_index1 <= last_index1;
                                previous_gaps <= gap_sectors;
                                pregap <= 0;
                                has_track <= 0;
                                has_index0 <= 0;
                                has_index1 <= 0;
                                has_pregap <= 0;
                                track_dcp <= 0;
                                phase <= TRACK_NUMBER;
                            end
                            "INDEX": begin
                                invalid <= !has_track || has_index1 || line_break;
                                phase <= INDEX_NUMBER;
                            end
                            "PREGAP": begin
                                invalid <= !has_track || has_pregap || has_index1 || line_break;
                                phase <= PREGAP_TIME;
                            end
                            "FLAGS": begin
                                invalid <= !has_track || line_break;
                                phase <= FLAGS_VALUE;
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
                            invalid <= track_count == 99 || line_break ||
                                (token != {80'd0, 4'h3, next_track_bcd[7:4], 4'h3, next_track_bcd[3:0]} &&
                                 (next_track_bcd[7:4] != 0 || token != {88'd0, 4'h3, next_track_bcd[3:0]}));
                            track_count <= track_count + 1'b1;
                            next_track_bcd <= next_track_bcd + (next_track_bcd[3:0] == 9 ? 8'd7 : 8'd1);
                            phase <= TRACK_MODE;
                        end
                        TRACK_MODE: begin
                            invalid <= token != "AUDIO" && token != "CDI/2352" && token != "MODE2/2352";
                            track_audio <= token == "AUDIO";
                            has_data <= has_data || token != "AUDIO";
                            if (track_count == 1)
                                first_track_data <= token != "AUDIO";
                            has_track <= 1;
                        end
                        INDEX_NUMBER: begin
                            index_is_zero <= token == "00" || token == "0";
                            invalid <= line_break || (token != "01" && token != "1" &&
                                       (has_index0 || (token != "00" && token != "0")));
                            phase <= INDEX_TIME;
                        end
                        INDEX_TIME, PREGAP_TIME: begin
                            invalid <= !time_valid;
                            time_pending <= 1;
                            time_pregap <= phase == PREGAP_TIME;
                            time_sector <= {12'd0, frames};
                            time_address <= {1'b0, token[59:56], token[51:48]};
                            time_seconds_bcd <= {token[35:32], token[27:24]};
                            time_step <= 3;
                        end
                        FLAGS_VALUE: begin
                            invalid <= token != "DCP";
                            track_dcp <= 1;
                        end
                        default: invalid <= 1;
                    endcase
                end
            end
        end
    end
endmodule

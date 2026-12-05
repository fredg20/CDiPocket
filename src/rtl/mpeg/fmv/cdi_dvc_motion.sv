// Motion compensation for the aligned 8x8 and 16x16 MPEG destinations.
// Keep two adjacent source rows so vertical interpolation only fetches
// one new row per output row after the initial pair.
module cdi_dvc_motion (
    input wire clk, reset, load_source, load_destination, start,
    input wire [31:0] command_data,
    output wire busy,
    ddr_if.to_host memory
);
    typedef enum logic [3:0] {
        IDLE, SOURCE_REQUEST, SOURCE_DATA, DEST_REQUEST, DEST_DATA,
        FETCH_PIXELS, CALCULATE, STORE_LAST_PAIR, WRITE_WORD
    } state_t;
    state_t state = IDLE;

    reg [20:0] source_word, destination_word;
    reg [9:0] stride_words;
    reg horizontal, vertical, blend, wide;
    reg [2:0] source_offset;
    reg [3:0] rows_left;
    reg prime_row, source_bank, group_index;
    reg [1:0] received, pixel_pair;
    reg [63:0] previous_word, output_word;

    // Each entry holds eight aligned source pixels plus the neighbor on the
    // right, which can come from the following word in the PSRAM burst.
    (* ramstyle = "M10K, no_rw_check" *) reg [71:0] source_row0 [2];
    (* ramstyle = "M10K, no_rw_check" *) reg [71:0] source_row1 [2];
    (* ramstyle = "M10K, no_rw_check" *) reg [63:0] destination_row [2];
    reg [71:0] row0, row1;
    reg [63:0] previous_destination;
    wire use_neighbor_word = horizontal || source_offset != 0;
    wire [1:0] source_words = (wide ? 2'd2 : 2'd1) + {1'b0, use_neighbor_word};
    wire source_beat = state == SOURCE_DATA && memory.rdata_ready;
    wire [127:0] source_window = {memory.rdata, previous_word} >> {source_offset, 3'b0};
    wire source_group = received[0] ^ use_neighbor_word;
    wire [71:0] aligned_source = use_neighbor_word ? source_window[71:0] : {8'd0, memory.rdata};

    always @(posedge clk) begin
        if (source_beat && (!use_neighbor_word || received != 0)) begin
            if (source_bank) source_row1[source_group] <= aligned_source;
            else source_row0[source_group] <= aligned_source;
        end
        if (state == DEST_DATA && memory.rdata_ready)
            destination_row[received[0]] <= memory.rdata;
        row0 <= source_row0[group_index];
        row1 <= source_row1[group_index];
        previous_destination <= destination_row[group_index];
    end

    wire source_access = state == SOURCE_REQUEST || state == SOURCE_DATA;
    wire dest_read = state == DEST_REQUEST || state == DEST_DATA;
    wire [71:0] top = vertical && !source_bank ? row1 : row0;
    wire [71:0] bottom = vertical && source_bank ? row1 : row0;
    wire [23:0] top_pixels = top[16*pixel_pair +: 24];
    wire [23:0] bottom_pixels = bottom[16*pixel_pair +: 24];
    wire [15:0] dest_pixels = previous_destination[16*pixel_pair +: 16];
    wire [15:0] predictions;
    reg [15:0] prediction_pair, destination_pair;
    wire [15:0] pixels;

    genvar lane;
    generate for (lane = 0; lane < 2; lane = lane + 1) begin : g_pixels
        wire [7:0] a = top_pixels[8*lane +: 8];
        wire [7:0] b = horizontal ? top_pixels[8*(lane+1) +: 8] : a;
        wire [7:0] c = bottom_pixels[8*lane +: 8];
        wire [7:0] d = horizontal ? bottom_pixels[8*(lane+1) +: 8] : c;
        // Repeating a neighbor reduces this same expression to copy or a
        // rounded half-pixel average in one direction.
        wire [9:0] sum = 10'(a) + 10'(b) + 10'(c) + 10'(d) + 10'd2;
        assign predictions[8*lane +: 8] = sum[9:2];
        wire [7:0] prediction = prediction_pair[8*lane +: 8];
        wire [8:0] interpolated = 9'(prediction) + 9'(destination_pair[8*lane +: 8]) + 9'd1;
        assign pixels[8*lane +: 8] = blend ? interpolated[8:1] : prediction;
    end endgenerate

    assign busy = state != IDLE;
    assign memory.acquire = source_access || dest_read || state == WRITE_WORD;
    assign memory.read = state == SOURCE_REQUEST || state == DEST_REQUEST;
    assign memory.write = state == WRITE_WORD;
    assign memory.addr = {8'h30, source_access ? source_word :
                                 destination_word + {20'd0, group_index}};
    assign memory.burstcnt = source_access ? {6'd0, source_words} :
                                             (dest_read && wide ? 8'd2 : 8'd1);
    assign memory.byteenable = 8'hff;
    assign memory.wdata = output_word;

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
        end else begin
            // Pipeline the prediction and the final blend. Shift completed
            // pairs into the word in pixel order for the single PSRAM write.
            if ((state == CALCULATE && pixel_pair != 0) || state == STORE_LAST_PAIR)
                output_word <= {pixels, output_word[63:16]};
            case (state)
                IDLE: begin
                    if (load_source) begin
                        source_word <= command_data[23:3];
                        source_offset <= command_data[2:0];
                    end
                    if (load_destination) destination_word <= command_data[23:3];
                    if (start) begin
                        stride_words <= command_data[12:3];
                        {wide, blend, vertical, horizontal} <= command_data[19:16];
                        rows_left <= command_data[19] ? 4'd15 : 4'd7;
                        prime_row <= command_data[17];
                        source_bank <= 0;
                        group_index <= 0;
                        state <= SOURCE_REQUEST;
                    end
                end
                SOURCE_REQUEST: if (!memory.busy) begin
                    received <= 0;
                    state <= SOURCE_DATA;
                end
                SOURCE_DATA: if (source_beat) begin
                    previous_word <= memory.rdata;
                    received <= received + 1'b1;
                    if (received + 1'b1 == source_words) begin
                        source_word <= source_word + {11'd0, stride_words};
                        if (prime_row) begin
                            prime_row <= 0;
                            source_bank <= 1;
                            state <= SOURCE_REQUEST;
                        end else begin
                            state <= blend ? DEST_REQUEST : FETCH_PIXELS;
                        end
                    end
                end
                DEST_REQUEST: if (!memory.busy) begin
                    received <= 0;
                    state <= DEST_DATA;
                end
                DEST_DATA: if (memory.rdata_ready) begin
                    received <= received + 1'b1;
                    if (received[0] || !wide)
                        state <= FETCH_PIXELS;
                end
                FETCH_PIXELS: begin
                    pixel_pair <= 0;
                    state <= CALCULATE;
                end
                CALCULATE: begin
                    prediction_pair <= predictions;
                    destination_pair <= dest_pixels;
                    pixel_pair <= pixel_pair + 1'b1;
                    if (pixel_pair == 3) state <= STORE_LAST_PAIR;
                end
                STORE_LAST_PAIR: state <= WRITE_WORD;
                WRITE_WORD: if (!memory.busy) begin
                    if (wide && !group_index) begin
                        group_index <= 1;
                        state <= FETCH_PIXELS;
                    end else if (rows_left != 0) begin
                        group_index <= 0;
                        rows_left <= rows_left - 1'b1;
                        destination_word <= destination_word + {11'd0, stride_words};
                        source_bank <= vertical && !source_bank;
                        state <= SOURCE_REQUEST;
                    end else begin
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

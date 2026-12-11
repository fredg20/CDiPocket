// Format v1 hashes each file's length and exact bytes. Stage one APF read at
// a time so the bridge and the SHA-256 compressor need no shared rate limit.
module cdi_disc_identity (
    input  wire         clk,
    input  wire         invalidate,
    input  wire         start,
    input  wire         use_cue,
    input  wire [31:0]  media_bytes,
    input  wire [31:0]  bin_bytes,

    output wire         read_request,
    output wire         read_bin,
    output wire [31:0]  read_offset,
    output wire [12:0]  read_length,
    input  wire         read_grant,
    input  wire         read_done,
    input  wire         read_ok,
    input  wire         read_word_valid,
    input  wire [9:0]   read_word_index,
    input  wire [31:0]  read_word,

    output wire         identity_valid,
    output reg [255:0]  identity = 0
);
    localparam [12:0] CHUNK_BYTES = 13'd4096;
    typedef enum logic [3:0] {IDLE, PREFIX, FILE_SIZE, REQUEST_READ, WAIT_READ,
                              FETCH_WORD, SEND_BYTES, WAIT_DIGEST} state_t;
    state_t state = IDLE;
    reg saved_use_cue, source_bin;
    reg [31:0] source_size, saved_bin_bytes, source_offset;
    reg [4:0] prefix_index;
    reg [2:0] size_index;
    reg [12:0] cursor, block_end, block_payload;
    reg result_valid = 0;
    reg [31:0] buffer[0:1023];
    reg [31:0] current_word;

    wire [31:0] remaining = source_size - source_offset;
    // APF transfers whole words. For a short tail, reread the last four bytes
    // and skip the overlap already sent to the hash.
    wire tail = remaining < 4;
    assign read_request = state == REQUEST_READ && !invalidate;
    assign read_bin = source_bin;
    assign read_offset = tail ? source_size - 4 : source_offset;
    assign read_length = remaining >= 32'(CHUNK_BYTES) ? CHUNK_BYTES :
                         tail ? 13'd4 : {1'b0, remaining[11:2], 2'b00};
    assign identity_valid = result_valid && !invalidate;

    wire [223:0] prefix = {"CDiPocket disc identity v1", 8'd0, saved_use_cue ? 8'd1 : 8'd2};
    wire [63:0] file_size = {32'd0, source_size};
    wire final_byte = cursor == block_end - 1'b1;
    wire end_of_file = source_offset + 32'(block_payload) == source_size;
    wire another_file = saved_use_cue && !source_bin;
    wire hash_valid = state == PREFIX || state == FILE_SIZE || state == SEND_BYTES;
    wire hash_last = state == SEND_BYTES && final_byte && end_of_file && !another_file;
    wire [7:0] hash_data = state == PREFIX ? prefix[223 - 8 * prefix_index -: 8] :
                           state == FILE_SIZE ? file_size[63 - 8 * size_index -: 8] :
                           current_word[31 - 8 * cursor[1:0] -: 8];
    wire hash_ready, hash_done;
    wire [255:0] hash_digest;
    cdi_sha256_stream sha256 (
        .clk, .reset(invalidate), .start(start && media_bytes != 0),
        .valid(hash_valid), .data(hash_data), .last(hash_last),
        .ready(hash_ready), .done(hash_done), .digest(hash_digest)
    );

    always @(posedge clk) begin
        if (state == WAIT_READ && read_word_valid) buffer[read_word_index] <= read_word;
        if (state == FETCH_WORD) current_word <= buffer[cursor[11:2]];
    end

    always @(posedge clk) begin
        if (invalidate) begin
            state <= IDLE;
            result_valid <= 0;
        end else if (start) begin
            saved_use_cue <= use_cue;
            saved_bin_bytes <= bin_bytes;
            source_size <= media_bytes;
            source_offset <= 0;
            source_bin <= 0;
            prefix_index <= 0;
            result_valid <= media_bytes == 0;
            if (media_bytes == 0) identity <= 0;
            state <= media_bytes == 0 ? IDLE : PREFIX;
        end else case (state)
            PREFIX: if (hash_ready) begin
                prefix_index <= prefix_index + 1'b1;
                if (prefix_index == 27) begin
                    size_index <= 0;
                    state <= FILE_SIZE;
                end
            end
            FILE_SIZE: if (hash_ready) begin
                size_index <= size_index + 1'b1;
                if (&size_index) state <= REQUEST_READ;
            end
            REQUEST_READ: if (read_grant) begin
                block_end <= read_length;
                block_payload <= tail ? {11'd0, remaining[1:0]} : read_length;
                cursor <= tail ? 13'd4 - {11'd0, remaining[1:0]} : 13'd0;
                state <= WAIT_READ;
            end
            WAIT_READ: if (read_done) state <= read_ok ? FETCH_WORD : IDLE;
            FETCH_WORD: state <= SEND_BYTES;
            SEND_BYTES: if (hash_ready) begin
                cursor <= cursor + 1'b1;
                if (final_byte) begin
                    source_offset <= source_offset + 32'(block_payload);
                    if (!end_of_file) state <= REQUEST_READ;
                    else if (!another_file) state <= WAIT_DIGEST;
                    else begin
                        source_bin <= 1;
                        source_offset <= 0;
                        source_size <= saved_bin_bytes;
                        size_index <= 0;
                        state <= FILE_SIZE;
                    end
                end else if (&cursor[1:0]) state <= FETCH_WORD;
            end
            WAIT_DIGEST: if (hash_done) begin
                identity <= hash_digest;
                result_valid <= 1;
                state <= IDLE;
            end
            default: ;
        endcase
    end
endmodule

// SHA-256 using an on-chip schedule RAM, a constants ROM and a shared adder.
// Input uses network byte order and a ready/valid handshake.
module cdi_sha256_stream (
    input  wire         clk,
    input  wire         reset,
    input  wire         start,
    input  wire         valid,
    input  wire [7:0]   data,
    input  wire         last,
    output wire         ready,
    output reg          done = 0,
    output wire [255:0] digest
);
    localparam [2047:0] K = {
        32'h428a2f98, 32'h71374491, 32'hb5c0fbcf, 32'he9b5dba5, 32'h3956c25b, 32'h59f111f1, 32'h923f82a4, 32'hab1c5ed5,
        32'hd807aa98, 32'h12835b01, 32'h243185be, 32'h550c7dc3, 32'h72be5d74, 32'h80deb1fe, 32'h9bdc06a7, 32'hc19bf174,
        32'he49b69c1, 32'hefbe4786, 32'h0fc19dc6, 32'h240ca1cc, 32'h2de92c6f, 32'h4a7484aa, 32'h5cb0a9dc, 32'h76f988da,
        32'h983e5152, 32'ha831c66d, 32'hb00327c8, 32'hbf597fc7, 32'hc6e00bf3, 32'hd5a79147, 32'h06ca6351, 32'h14292967,
        32'h27b70a85, 32'h2e1b2138, 32'h4d2c6dfc, 32'h53380d13, 32'h650a7354, 32'h766a0abb, 32'h81c2c92e, 32'h92722c85,
        32'ha2bfe8a1, 32'ha81a664b, 32'hc24b8b70, 32'hc76c51a3, 32'hd192e819, 32'hd6990624, 32'hf40e3585, 32'h106aa070,
        32'h19a4c116, 32'h1e376c08, 32'h2748774c, 32'h34b0bcb5, 32'h391c0cb3, 32'h4ed8aa4a, 32'h5b9cca4f, 32'h682e6ff3,
        32'h748f82ee, 32'h78a5636f, 32'h84c87814, 32'h8cc70208, 32'h90befffa, 32'ha4506ceb, 32'hbef9a3f7, 32'hc67178f2
    };
    localparam [255:0] INITIAL_HASH = {
        32'h6a09e667, 32'hbb67ae85, 32'h3c6ef372, 32'ha54ff53a,
        32'h510e527f, 32'h9b05688c, 32'h1f83d9ab, 32'h5be0cd19
    };

    typedef enum logic [4:0] {
        IDLE, INPUT_BYTES, PAD_MARKER, PAD_ZERO, PAD_LENGTH, SEED,
        READ_WORD, READ_TAP_15, READ_TAP_7, READ_TAP_2, EXPAND_WORD,
        ROUND_START, ROUND_CHOOSE, ROUND_CONSTANT, ROUND_WORD,
        UPDATE_E, ROUND_MAJORITY, UPDATE_A, FEED_FORWARD
    } state_t;
    state_t state = IDLE, after_block, after_byte;
    reg [5:0] position, round_index;
    reg [2:0] lane;
    reg [31:0] byte_count;
    reg [23:0] input_word;
    reg [7:0] next_byte;

    (* ramstyle = "M10K" *) reg [31:0] schedule [0:15];
    reg [31:0] schedule_word;
    reg [3:0] read_index;
    wire [3:0] index = round_index[3:0];

    (* romstyle = "M10K" *) reg [31:0] constants [0:63];
    initial for (int i = 0; i < 64; i++) constants[i] = K[2047 - 32 * i -: 32];
    reg [31:0] round_constant;
    always @(posedge clk) round_constant <= constants[round_index];

    reg [255:0] hash;
    reg [31:0] a, b, c, d, e, f, g, h;
    reg [31:0] word_for_round, partial_sum, new_e;
    reg [31:0] add_left, add_right;
    wire [31:0] sum = add_left + add_right;

    wire [63:0] bit_length = {29'd0, byte_count, 3'd0};
    assign ready = state == INPUT_BYTES;
    assign digest = hash;

    function automatic [31:0] rotate_right(input [31:0] value, input integer amount);
        rotate_right = (value >> amount) | (value << (32 - amount));
    endfunction

    wire [31:0] sigma0 = rotate_right(schedule_word, 7) ^ rotate_right(schedule_word, 18) ^ (schedule_word >> 3);
    wire [31:0] sigma1 = rotate_right(schedule_word, 17) ^ rotate_right(schedule_word, 19) ^ (schedule_word >> 10);
    wire [31:0] sum0 = rotate_right(a, 2) ^ rotate_right(a, 13) ^ rotate_right(a, 22);
    wire [31:0] sum1 = rotate_right(e, 6) ^ rotate_right(e, 11) ^ rotate_right(e, 25);
    wire [31:0] choose = g ^ (e & (f ^ g));
    wire [31:0] majority = (a & b) | (c & (a | b));

    always_comb begin
        read_index = index;
        case (state)
            READ_TAP_15: read_index = index + 4'd1;
            READ_TAP_7: read_index = index + 4'd9;
            READ_TAP_2: read_index = index + 4'd14;
            default: ;
        endcase

        // Partial sums are collected over several clocks. Both the schedule
        // and the compression rounds reuse this 32-bit carry chain.
        add_left = partial_sum;
        add_right = 0;
        case (state)
            READ_TAP_7: add_right = sigma0;
            READ_TAP_2: add_right = schedule_word;
            EXPAND_WORD: add_right = sigma1;
            ROUND_START: begin
                add_left = h;
                add_right = sum1;
            end
            ROUND_CHOOSE: add_right = choose;
            ROUND_CONSTANT: add_right = round_constant;
            ROUND_WORD: add_right = word_for_round;
            UPDATE_E: add_right = d;
            ROUND_MAJORITY: add_right = majority;
            UPDATE_A: add_right = sum0;
            FEED_FORWARD: begin
                add_left = hash[255:224];
                add_right = a;
            end
            default: ;
        endcase
    end

    wire emit = (ready && valid) || state == PAD_MARKER || state == PAD_ZERO || state == PAD_LENGTH;
    always_comb begin
        after_byte = state;
        next_byte = 0;
        case (state)
            INPUT_BYTES: begin
                next_byte = data;
                if (last) after_byte = PAD_MARKER;
            end
            PAD_MARKER: begin
                next_byte = 8'h80;
                after_byte = position == 55 ? PAD_LENGTH : PAD_ZERO;
            end
            PAD_ZERO: if (position == 55) after_byte = PAD_LENGTH;
            PAD_LENGTH: begin
                next_byte = bit_length[63 - 8 * position[2:0] -: 8];
                if (&position) after_byte = IDLE;
            end
            default: ;
        endcase
    end

    always @(posedge clk) begin
        schedule_word <= schedule[read_index];
        if (state == EXPAND_WORD) schedule[index] <= sum;
        else if (emit && (&position[1:0]))
            schedule[position[5:2]] <= {input_word, next_byte};
    end

    always @(posedge clk) begin
        done <= 0;
        if (reset) state <= IDLE;
        else if (start) begin
            hash <= INITIAL_HASH;
            position <= 0;
            byte_count <= 0;
            state <= INPUT_BYTES;
        end else if (emit) begin
            input_word <= {input_word[15:0], next_byte};
            position <= position + 1'b1;
            if (ready) byte_count <= byte_count + 1'b1;
            if (&position) begin
                round_index <= 0;
                lane <= 0;
                after_block <= after_byte;
                state <= SEED;
            end else state <= after_byte;
        end else case (state)
            // Rotate once through H0-H7 to seed a-h, and again after round 63
            // to add the working values back into the eight hash words.
            SEED, FEED_FORWARD: begin
                {a, b, c, d, e, f, g, h} <= {b, c, d, e, f, g, h, hash[255:224]};
                hash <= {hash[223:0], state == SEED ? hash[255:224] : sum};
                lane <= lane + 1'b1;
                if (&lane) begin
                    state <= state == SEED ? READ_WORD : after_block;
                    done <= state == FEED_FORWARD && after_block == IDLE;
                end
            end
            READ_WORD: state <= round_index < 16 ? ROUND_START : READ_TAP_15;
            READ_TAP_15: begin
                partial_sum <= schedule_word;
                state <= READ_TAP_7;
            end
            READ_TAP_7: begin
                partial_sum <= sum;
                state <= READ_TAP_2;
            end
            READ_TAP_2: begin
                partial_sum <= sum;
                state <= EXPAND_WORD;
            end
            EXPAND_WORD: begin
                word_for_round <= sum;
                state <= ROUND_START;
            end
            ROUND_START: begin
                if (round_index < 16) word_for_round <= schedule_word;
                partial_sum <= sum;
                state <= ROUND_CHOOSE;
            end
            ROUND_CHOOSE: begin
                partial_sum <= sum;
                state <= ROUND_CONSTANT;
            end
            ROUND_CONSTANT: begin
                partial_sum <= sum;
                state <= ROUND_WORD;
            end
            ROUND_WORD: begin
                partial_sum <= sum;
                state <= UPDATE_E;
            end
            UPDATE_E: begin
                new_e <= sum;
                state <= ROUND_MAJORITY;
            end
            ROUND_MAJORITY: begin
                partial_sum <= sum;
                state <= UPDATE_A;
            end
            UPDATE_A: begin
                {a, b, c, d, e, f, g, h} <= {sum, a, b, c, new_e, e, f, g};
                round_index <= round_index + 1'b1;
                state <= (&round_index) ? FEED_FORWARD : READ_WORD;
            end
            default: ;
        endcase
    end
endmodule

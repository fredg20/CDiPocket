// In-place two-pass IDCT on the worker port of the shared descriptor RAM.
// Each vector uses the same integer butterfly and rounding as plm_video_idct.
module cdi_dvc_idct (
    input wire clk, reset, start,
    input wire [10:0] base_address,
    output wire busy,
    output wire [10:0] address,
    input wire [31:0] read_data,
    output wire write,
    output wire [31:0] write_data
);
    typedef enum logic [2:0] {IDLE, LOAD, BUTTERFLY_IN, MULTIPLY, BUTTERFLY_OUT, STORE} state_t;
    state_t state = IDLE;
    reg [10:0] base;
    reg row_pass;
    reg [2:0] vector_index;
    reg [3:0] sample_index;
    reg [2:0] multiply_index;

    reg signed [31:0] coefficients [8];
    reg signed [31:0] b3, b4, b6, t1, t2;
    reg signed [31:0] x0, x1, x2, x3, x4, y7;
    reg signed [31:0] multiplicand, product, first_product;
    reg signed [9:0] multiplier;
    wire signed [31:0] b7 = t1 + t2;

    function automatic logic signed [31:0] round8(input logic signed [31:0] value);
        return (value + 32'sd128) >>> 8;
    endfunction

    assign busy = state != IDLE;
    assign address = base + 11'(row_pass ? {vector_index, sample_index[2:0]} :
                                          {sample_index[2:0], vector_index});
    assign write = state == STORE;

    always_comb begin
        multiplicand = b6;
        multiplier = 10'sd196;
        case (multiply_index)
            0: multiplier = 10'sd473;
            1: multiplicand = b4;
            2: begin
                multiplicand = t1 - t2;
                multiplier = 10'sd362;
            end
            3: begin
                multiplicand = coefficients[2] - coefficients[6];
                multiplier = 10'sd362;
            end
            4: begin
                multiplicand = b4;
                multiplier = 10'sd473;
            end
            default: ;
        endcase
    end

    wire [1:0] output_pair = sample_index[2] ? ~sample_index[1:0] : sample_index[1:0];
    // Compute the even term one cycle ahead of each write. The four pairs
    // share this adder and a register while preserving one word per cycle.
    wire [2:0] next_sample = state == STORE ? sample_index[2:0] + 3'd1 : 3'd0;
    wire [1:0] next_pair = next_sample[2] ? ~next_sample[1:0] : next_sample[1:0];
    wire next_uses_x1 = next_pair[0] ^ next_pair[1];
    wire [31:0] next_base = next_uses_x1 ? x1 : x3;
    wire [31:0] next_offset = next_uses_x1 ? x2 : b3;
    wire [31:0] even_addend = next_offset ^ {32{next_pair[1]}};
    reg signed [31:0] even_term, odd_term;
    always_comb begin
        case (output_pair)
            2'd0: odd_term = b7;
            2'd1: odd_term = x4;
            2'd2: odd_term = x0;
            2'd3: odd_term = y7;
        endcase
    end
    wire signed [31:0] value = (output_pair[1] ^ sample_index[2]) ? even_term - odd_term : even_term + odd_term;
    assign write_data = row_pass ? round8(value) : value;

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
        end else begin
            if (state == BUTTERFLY_OUT || state == STORE)
                even_term <= next_base + even_addend + {31'd0, next_pair[1]};
            case (state)
                IDLE: if (start) begin
                    base <= base_address;
                    row_pass <= 0;
                    vector_index <= 0;
                    sample_index <= 0;
                    state <= LOAD;
                end
                LOAD: begin
                    // The RAM returns each addressed word one cycle later.
                    if (sample_index != 0)
                        coefficients[sample_index[2:0] - 3'd1] <= read_data;
                    sample_index <= sample_index + 1'b1;
                    if (sample_index == 8) state <= BUTTERFLY_IN;
                end
                BUTTERFLY_IN: begin
                    b3 <= coefficients[2] + coefficients[6];
                    b4 <= coefficients[5] - coefficients[3];
                    b6 <= coefficients[1] - coefficients[7];
                    t1 <= coefficients[1] + coefficients[7];
                    t2 <= coefficients[3] + coefficients[5];
                    x1 <= coefficients[0] - coefficients[4];
                    x3 <= coefficients[0] + coefficients[4];
                    multiply_index <= 0;
                    state <= MULTIPLY;
                end
                MULTIPLY: begin
                    product <= multiplicand * multiplier;
                    multiply_index <= multiply_index + 1'b1;
                    case (multiply_index)
                        3'd1, 3'd5: first_product <= product;
                        3'd2: x4 <= round8(first_product - product) - b7;
                        3'd3: x0 <= x4 - round8(product);
                        3'd4: x2 <= round8(product) - b3;
                        3'd6: begin
                            y7 <= -x0 - round8(first_product + product);
                            state <= BUTTERFLY_OUT;
                        end
                        default: ;
                    endcase
                end
                BUTTERFLY_OUT: begin
                    sample_index <= 0;
                    state <= STORE;
                end
                STORE: begin
                    sample_index <= sample_index + 1'b1;
                    if (sample_index == 7) begin
                        sample_index <= 0;
                        vector_index <= vector_index + 1'b1;
                        if (row_pass && vector_index == 7) begin
                            state <= IDLE;
                        end else begin
                            if (vector_index == 7) row_pass <= 1;
                            state <= LOAD;
                        end
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

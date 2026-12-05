// Apply an 8x8 block of IDCT output or a constant DC residual to the frame.
// The descriptor RAM returns one coefficient per clock. Frame RAM is
// accessed one aligned row at a time.
module cdi_dvc_reconstruct (
    input wire clk, reset, load_destination, start,
    input wire [31:0] command_data,
    output wire busy,
    output reg [10:0] coefficient_address,
    input wire [31:0] coefficient_data,
    ddr_if.to_host memory
);
    typedef enum logic [3:0] {
        IDLE, LOAD_CONSTANT, ROUND_CONSTANT, READ_PREDICTION, RECEIVE_PREDICTION,
        START_ROW, BUILD_ROW, STORE_LAST_PIXEL, WRITE_ROW
    } state_t;
    state_t state = IDLE;

    reg [20:0] destination_word;
    reg [9:0] stride_words;
    reg [2:0] row, column;
    reg blend, constant_block;
    reg signed [23:0] constant_value;
    reg signed [24:0] sum;
    reg [63:0] prediction, output_word;

    wire signed [31:0] rounded_dc = ($signed(coefficient_data) + 32'sd128) >>> 8;
    // Both the IDCT row pass and DC rounding yield signed 24-bit values.
    wire signed [23:0] residual = constant_block ? constant_value : $signed(coefficient_data[23:0]);
    wire signed [24:0] predicted_pixel = blend ? $signed({17'd0, prediction[7:0]}) : 25'sd0;
    wire [7:0] pixel = sum[24] ? 8'd0 : (|sum[23:8] ? 8'hff : sum[7:0]);

    assign busy = state != IDLE;
    assign memory.acquire = state == READ_PREDICTION || state == RECEIVE_PREDICTION || state == WRITE_ROW;
    assign memory.read = state == READ_PREDICTION;
    assign memory.write = state == WRITE_ROW;
    assign memory.addr = {8'h30, destination_word};
    assign memory.burstcnt = 8'd1;
    assign memory.byteenable = 8'hff;
    assign memory.wdata = output_word;

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
        end else begin
            if ((state == BUILD_ROW && column != 0) || state == STORE_LAST_PIXEL)
                output_word <= {pixel, output_word[63:8]};

            case (state)
                IDLE: begin
                    if (load_destination) destination_word <= command_data[23:3];
                    if (start) begin
                        coefficient_address <= command_data[10:0];
                        stride_words <= command_data[20:11];
                        blend <= command_data[21];
                        constant_block <= command_data[22];
                        row <= 0;
                        state <= command_data[22] ? LOAD_CONSTANT :
                                 command_data[21] ? READ_PREDICTION : START_ROW;
                    end
                end
                LOAD_CONSTANT: state <= ROUND_CONSTANT;
                ROUND_CONSTANT: begin
                    constant_value <= rounded_dc[23:0];
                    state <= blend ? READ_PREDICTION : START_ROW;
                end
                READ_PREDICTION: if (!memory.busy) state <= RECEIVE_PREDICTION;
                RECEIVE_PREDICTION: if (memory.rdata_ready) begin
                    prediction <= memory.rdata;
                    state <= START_ROW;
                end
                START_ROW: begin
                    column <= 0;
                    if (!constant_block) coefficient_address <= coefficient_address + 1'b1;
                    state <= BUILD_ROW;
                end
                BUILD_ROW: begin
                    sum <= 25'(residual) + predicted_pixel;
                    prediction <= {8'd0, prediction[63:8]};
                    column <= column + 1'b1;
                    if (column == 7) state <= STORE_LAST_PIXEL;
                    else if (!constant_block) coefficient_address <= coefficient_address + 1'b1;
                end
                STORE_LAST_PIXEL: state <= WRITE_ROW;
                WRITE_ROW: if (!memory.busy) begin
                    if (row == 7) begin
                        state <= IDLE;
                    end else begin
                        row <= row + 1'b1;
                        destination_word <= destination_word + {11'd0, stride_words};
                        state <= blend ? READ_PREDICTION : START_ROW;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

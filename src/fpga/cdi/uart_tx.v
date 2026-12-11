// From https://github.com/sipeed/TangNano-9K-example/blob/main/uart/src/uart_tx.v
// verilator lint_off WIDTHEXPAND

module uart_tx #(
    parameter CLK_FRE   = 50,     //clock frequency(Mhz)
    parameter BAUD_RATE = 115200  //serial baud rate
) (
    input            clk,            //clock input
    input            rst_n,          //asynchronous reset input, low active 
    input            enable,
    input      [7:0] tx_data,        //data to send
    input            tx_data_valid,  //data to be sent is valid
    output reg       tx_data_ready,  //send ready
    output           tx_pin,         //serial data output
    input            snapshot_write,
    input      [31:0] snapshot_data_in,
    output     [31:0] snapshot_data_out
);
    //calculates the clock cycle for baud rate 
    localparam CYCLE = CLK_FRE * 1000000 / BAUD_RATE;
    //state machine code
    localparam [2:0] S_IDLE = 3'd1;
    localparam [2:0] S_START = 3'd2;  //start bit
    localparam [2:0] S_SEND_BYTE = 3'd3;  //data bits
    localparam [2:0] S_STOP = 3'd4;  //stop bit
    reg [ 2:0] state;
    reg [ 2:0] next_state;
    reg [15:0] cycle_cnt;  //baud counter
    reg [ 2:0] bit_cnt;  //bit counter
    reg [ 7:0] tx_data_latch;  //latch data to send
    reg        tx_reg;  //serial data output
    assign tx_pin = tx_reg;
    assign snapshot_data_out = {tx_data_ready, tx_reg, tx_data_latch, bit_cnt, cycle_cnt, state};
    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) state <= S_IDLE;
        else if (enable) state <= next_state;
        else if (snapshot_write) state <= snapshot_data_in[2:0];
    end

    always @(*) begin
        case (state)
            S_IDLE:
            if (tx_data_valid == 1'b1) next_state = S_START;
            else next_state = S_IDLE;
            S_START:
            if (cycle_cnt == CYCLE - 1) next_state = S_SEND_BYTE;
            else next_state = S_START;
            S_SEND_BYTE:
            if (cycle_cnt == CYCLE - 1 && bit_cnt == 3'd7) next_state = S_STOP;
            else next_state = S_SEND_BYTE;
            S_STOP:
            if (cycle_cnt == CYCLE - 1) next_state = S_IDLE;
            else next_state = S_STOP;
            default: next_state = S_IDLE;
        endcase
    end
    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) begin
            tx_data_ready <= 1'b0;
        end else if (enable) begin
            if (state == S_IDLE)
                tx_data_ready <= !tx_data_valid;
            else if (state == S_STOP && cycle_cnt == CYCLE - 1) tx_data_ready <= 1'b1;
        end else if (snapshot_write) tx_data_ready <= snapshot_data_in[31];
    end


    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) begin
            tx_data_latch <= 8'd0;
        end else if (enable && state == S_IDLE && tx_data_valid == 1'b1) tx_data_latch <= tx_data;
        else if (!enable && snapshot_write) tx_data_latch <= snapshot_data_in[29:22];

    end

    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) begin
            bit_cnt <= 3'd0;
        end else if (enable) begin
            if (state != S_SEND_BYTE) bit_cnt <= 3'd0;
            else if (cycle_cnt == CYCLE - 1) bit_cnt <= bit_cnt + 3'd1;
        end else if (snapshot_write) bit_cnt <= snapshot_data_in[21:19];
    end


    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) cycle_cnt <= 16'd0;
        else if (enable) begin
            if ((state == S_SEND_BYTE && cycle_cnt == CYCLE - 1) || next_state != state)
                cycle_cnt <= 16'd0;
            else cycle_cnt <= cycle_cnt + 16'd1;
        end else if (snapshot_write) cycle_cnt <= snapshot_data_in[18:3];
    end

    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) tx_reg <= 1'b1;
        else if (enable)
            case (state)
                S_IDLE, S_STOP: tx_reg <= 1'b1;
                S_START: tx_reg <= 1'b0;
                S_SEND_BYTE: tx_reg <= tx_data_latch[bit_cnt];
                default: tx_reg <= 1'b1;
            endcase
        else if (snapshot_write) tx_reg <= snapshot_data_in[30];
    end

endmodule

// From https://github.com/sipeed/TangNano-9K-example/blob/main/uart/src/uart_rx.v
// verilator lint_off WIDTHEXPAND

module uart_rx #(
    parameter CLK_FRE   = 50,     //clock frequency(Mhz)
    parameter BAUD_RATE = 115200  //serial baud rate
) (
    input            clk,            //clock input
    input            rst_n,          //asynchronous reset input, low active 
    input            enable,
    output reg [7:0] rx_data,        //received serial data
    output reg       rx_data_valid,  //received serial data is valid
    input            rx_data_ready,  //data receiver module ready
    input            rx_pin,         //serial data input
    input            snapshot_write_low,
    input            snapshot_write_high,
    input      [31:0] snapshot_data_in,
    output     [31:0] snapshot_data_low,
    output     [8:0] snapshot_data_high
);
    //calculates the clock cycle for baud rate 
    localparam CYCLE = CLK_FRE * 1000000 / BAUD_RATE;
    //state machine code
    localparam [2:0] S_IDLE = 3'd1;
    localparam [2:0] S_START = 3'd2;  //start bit
    localparam [2:0] S_REC_BYTE = 3'd3;  //data bits
    localparam [2:0] S_STOP = 3'd4;  //stop bit
    localparam [2:0] S_DATA = 3'd5;

    reg  [ 2:0] state;
    reg  [ 2:0] next_state;
    reg         rx_d0;  //delay 1 clock for rx_pin
    reg         rx_d1;  //delay 1 clock for rx_d0
    wire        rx_negedge;  //negedge of rx_pin
    reg  [ 7:0] rx_bits;  //temporary storage of received data
    reg  [15:0] cycle_cnt;  //baud counter
    reg  [ 2:0] bit_cnt;  //bit counter

    assign rx_negedge = rx_d1 && ~rx_d0;
    assign snapshot_data_low = {rx_d1, rx_d0, rx_bits, bit_cnt, cycle_cnt, state};
    assign snapshot_data_high = {rx_data_valid, rx_data};

    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) begin
            rx_d0 <= 1'b0;
            rx_d1 <= 1'b0;
        end else if (enable) begin
            rx_d0 <= rx_pin;
            rx_d1 <= rx_d0;
        end else if (snapshot_write_low) {rx_d1, rx_d0} <= snapshot_data_in[31:30];
    end


    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) state <= S_IDLE;
        else if (enable) state <= next_state;
        else if (snapshot_write_low) state <= snapshot_data_in[2:0];
    end

    always @(*) begin
        case (state)
            S_IDLE:
            if (rx_negedge) next_state = S_START;
            else next_state = S_IDLE;
            S_START:
            if (cycle_cnt == CYCLE - 1)  //one data cycle 
                next_state = S_REC_BYTE;
            else next_state = S_START;
            S_REC_BYTE:
            if (cycle_cnt == CYCLE - 1 && bit_cnt == 3'd7)  //receive 8bit data
                next_state = S_STOP;
            else next_state = S_REC_BYTE;
            S_STOP:
            if (cycle_cnt == CYCLE / 2 - 1)  //half bit cycle,to avoid missing the next byte receiver
                next_state = S_DATA;
            else next_state = S_STOP;
            S_DATA:
            if (rx_data_ready)  //data receive complete
                next_state = S_IDLE;
            else next_state = S_DATA;
            default: next_state = S_IDLE;
        endcase
    end

    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) rx_data_valid <= 1'b0;
        else if (enable) begin
            if (state == S_STOP && next_state != state) rx_data_valid <= 1'b1;
            else if (state == S_DATA && rx_data_ready) rx_data_valid <= 1'b0;
        end else if (snapshot_write_high) rx_data_valid <= snapshot_data_in[8];
    end

    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) rx_data <= 8'd0;
        else if (enable && state == S_STOP && next_state != state) rx_data <= rx_bits;
        else if (!enable && snapshot_write_high) rx_data <= snapshot_data_in[7:0];
    end

    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) begin
            bit_cnt <= 3'd0;
        end else if (enable) begin
            if (state != S_REC_BYTE) bit_cnt <= 3'd0;
            else if (cycle_cnt == CYCLE - 1) bit_cnt <= bit_cnt + 3'd1;
        end else if (snapshot_write_low) bit_cnt <= snapshot_data_in[21:19];
    end


    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) cycle_cnt <= 16'd0;
        else if (enable) begin
            if ((state == S_REC_BYTE && cycle_cnt == CYCLE - 1) || next_state != state)
                cycle_cnt <= 16'd0;
            else cycle_cnt <= cycle_cnt + 16'd1;
        end else if (snapshot_write_low) cycle_cnt <= snapshot_data_in[18:3];
    end
    //receive serial data bit data
    always @(posedge clk or negedge rst_n) begin
        if (rst_n == 1'b0) rx_bits <= 8'd0;
        else if (enable && state == S_REC_BYTE && cycle_cnt == CYCLE / 2 - 1) rx_bits[bit_cnt] <= rx_pin;
        else if (!enable && snapshot_write_low) rx_bits <= snapshot_data_in[29:22];
    end
endmodule

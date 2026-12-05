// Write four distinct words at each address before reading any of them.
// The screen shows the first word and flags mismatches anywhere in the burst.
module cdi_sdram_test (
    input  wire        clk,
    input  wire        reset,
    input  wire        busy,
    input  wire        refresh_due,
    input  wire        mem_valid,
    input  wire [15:0] mem_out,
    input  wire [15:0] raw_dq,
    output wire [24:0] address,
    output wire [15:0] write_word,
    output wire        rd,
    output wire        wr,
    output wire        done,
    input  wire [3:0]  display_row,
    output wire [24:0] display_address,
    output wire [15:0] display_expected,
    output wire [15:0] display_early,
    output wire [15:0] display_read,
    output wire [15:0] display_late,
    output wire        display_match
);
    localparam [3:0] LAST_ROW = 4'd8;
    typedef enum logic [1:0] {WRITE_BURSTS, START_READ, READ_BURST, DONE} state_t;
    state_t state = WRITE_BURSTS;
    reg [3:0] row = 0;
    reg [1:0] word_index = 0;
    reg [15:0] dq_last, dq_previous;
    reg [15:0] early_words[0:LAST_ROW], read_words[0:LAST_ROW], late_words[0:LAST_ROW];
    reg [LAST_ROW:0] matched = '0;

    function automatic [24:0] base_address(input [3:0] index);
        case (index)
            0: base_address = 25'h0000000;
            1: base_address = 25'h0000008;
            2: base_address = 25'h0000800;
            3: base_address = 25'h0000FF8;
            4: base_address = 25'h0400000;
            5: base_address = 25'h0400008;
            6: base_address = 25'h0400800;
            7: base_address = 25'h047FFF8;
            8: base_address = 25'h1000000;
            default: base_address = 0;
        endcase
    endfunction

    function automatic [15:0] pattern(input [3:0] index, input [1:0] beat);
        reg [15:0] value;
        begin
            case (beat)
                0: value = 16'hA53C;
                1: value = 16'h5AC3;
                2: value = 16'hF06D;
                3: value = 16'h0F92;
            endcase
            pattern = value ^ {index, ~index, index, ~index};
        end
    endfunction

    wire take_request = !reset && !busy && !refresh_due;
    assign wr = take_request && state == WRITE_BURSTS;
    assign rd = take_request && state == START_READ;
    assign address = base_address(row) + (state == WRITE_BURSTS ? {22'b0, word_index, 1'b0} : 25'd0);
    assign write_word = pattern(row, word_index);
    assign done = state == DONE;
    assign display_address = base_address(display_row);
    assign display_expected = pattern(display_row, 0);
    assign display_early = done ? early_words[display_row] : 16'd0;
    assign display_read = done ? read_words[display_row] : 16'd0;
    assign display_late = done ? late_words[display_row] : 16'd0;
    assign display_match = done && matched[display_row];

    always @(posedge clk) begin
        dq_last <= raw_dq;
        dq_previous <= dq_last;
        if (reset) begin
            state <= WRITE_BURSTS;
            row <= 0;
            word_index <= 0;
            matched <= '0;
        end else case (state)
            WRITE_BURSTS: if (wr) begin
                word_index <= word_index + 1'b1;
                if (word_index == 3) begin
                    if (row == LAST_ROW) begin
                        row <= 0;
                        state <= START_READ;
                    end else row <= row + 1'b1;
                end
            end
            START_READ: if (rd) begin
                state <= READ_BURST;
                matched[row] <= 1;
            end
            READ_BURST: if (mem_valid) begin
                if (word_index == 0) begin
                    // mem_out was registered by the controller on the preceding
                    // edge. The DQ samples straddle that edge by one clock.
                    early_words[row] <= dq_previous;
                    read_words[row] <= mem_out;
                    late_words[row] <= raw_dq;
                end
                if (mem_out != pattern(row, word_index))
                    matched[row] <= 0;
                word_index <= word_index + 1'b1;
                if (word_index == 3) begin
                    if (row == LAST_ROW) state <= DONE;
                    else begin
                        row <= row + 1'b1;
                        state <= START_READ;
                    end
                end
            end
            DONE: ;
            default: state <= WRITE_BURSTS;
        endcase
    end
endmodule

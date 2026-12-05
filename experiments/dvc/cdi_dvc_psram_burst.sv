// Two 16-bit CellularRAM ports striped into a 32-bit bus. Reads use 20 MHz
// bursts, and writes retain the byte-masked asynchronous 60 MHz sequence.
module cdi_dvc_psram_burst (
    input  wire        clk,
    input  wire [20:0] addr,
    input  wire        read,
    input  wire        write,
    input  wire [7:0]  burst_count,
    input  wire [63:0] write_data,
    input  wire [7:0]  byte_enable,
    output wire        busy,
    output reg  [63:0] read_data,
    output reg         read_valid = 0,
    output reg  [1:0]  trace_read = 0,
    output reg  [1:0]  trace_write = 0,
    output wire        trace_busy,

    output reg  [21:16] ram_a,
    inout  wire [15:0]  ram0_dq, ram1_dq,
    input  wire [1:0]   ram_wait,
    output reg          ram_clk = 0,
    output reg          ram_adv_n = 1,
    output reg          ram_cre = 0,
    output reg  [1:0]   ram_ce_n = 2'b11,
    output reg          ram_oe_n = 1,
    output reg          ram_we_n = 1,
    output reg  [3:0]   ram_byte_n = 4'hf
);
    // BCR: variable latency code 3, active-high WAIT in the current cycle,
    // continuous sequential reads, default drive strength.
    localparam [15:0] BCR = 16'h1c1f;
    localparam [7:0] MAX_BURST_CLOCKS = 8'd210;
    typedef enum logic [4:0] {
        POWER_UP, CONFIG_START, CONFIG_HOLD, PRIME_START, PRIME_HOLD,
        IDLE, READ_START, READ_ADDRESS, READ_TURN, READ_ENABLE, READ_BURST, READ_RECOVER, READ_EMIT,
        WRITE_START, WRITE_HOLD, WRITE_NEXT
    } state_t;
    state_t state = POWER_UP;
    reg [13:0] power_clocks = 0;
    reg [2:0] async_clocks;
    reg [7:0] burst_clocks;
    reg sample_next;
    reg [20:0] word_addr;
    reg [7:0] words_left;
    wire [3:0] chunk_words = words_left > 8'd8 ? 4'd8 : words_left[3:0];
    wire [4:0] chunk_halfwords = {chunk_words, 1'b0};
    reg [4:0] received0, received1;
    reg [2:0] emit_index;
    (* ramstyle = "M10K, no_rw_check" *) reg [15:0] read_chunk0_lo [8];
    (* ramstyle = "M10K, no_rw_check" *) reg [15:0] read_chunk0_hi [8];
    (* ramstyle = "M10K, no_rw_check" *) reg [15:0] read_chunk1_lo [8];
    (* ramstyle = "M10K, no_rw_check" *) reg [15:0] read_chunk1_hi [8];
    reg [15:0] emit0_lo, emit0_hi, emit1_lo, emit1_hi;
    wire [2:0] prefetch_index = state == READ_EMIT ? emit_index + 1'b1 : 3'd0;
    wire sample0 = state == READ_BURST && ram_clk && sample_next && !ram_ce_n[0] && !ram_wait[0];
    wire sample1 = state == READ_BURST && ram_clk && sample_next && !ram_ce_n[1] && !ram_wait[1];
    reg retry_chunk;
    reg [63:0] pending_data;
    reg [7:0] pending_enable;
    reg write_high;
    wire [3:0] write_mask = write_high ? pending_enable[7:4] : pending_enable[3:0];
    reg [31:0] dq_out;
    reg drive_dq = 0;

    assign ram0_dq = drive_dq ? dq_out[15:0] : 16'hzzzz;
    assign ram1_dq = drive_dq ? dq_out[31:16] : 16'hzzzz;
    assign busy = state != IDLE;
    assign trace_busy = ram_ce_n != 2'b11;

    // Synchronous reads map the four halfword lanes to block RAM. Prefetch
    // word zero during recovery, then read one word ahead while emitting.
    always @(posedge clk) begin
        if (sample0 && !received0[0]) read_chunk0_lo[received0[3:1]] <= ram0_dq;
        if (sample0 && received0[0]) read_chunk0_hi[received0[3:1]] <= ram0_dq;
        if (sample1 && !received1[0]) read_chunk1_lo[received1[3:1]] <= ram1_dq;
        if (sample1 && received1[0]) read_chunk1_hi[received1[3:1]] <= ram1_dq;
        emit0_lo <= read_chunk0_lo[prefetch_index];
        emit0_hi <= read_chunk0_hi[prefetch_index];
        emit1_lo <= read_chunk1_lo[prefetch_index];
        emit1_hi <= read_chunk1_hi[prefetch_index];
    end

    always @(posedge clk) begin
        read_valid <= 0;
        trace_read <= 0;
        trace_write <= 0;
        case (state)
            POWER_UP: begin
                // Also covers clock startup when the core is loaded just after power-up.
                power_clocks <= power_clocks + 1'b1;
                if (power_clocks == 14'd12000) state <= CONFIG_START;
            end
            CONFIG_START: begin
                ram_a <= 6'b001000;
                dq_out <= {BCR, BCR};
                drive_dq <= 1;
                ram_cre <= 1;
                ram_ce_n <= 0;
                ram_we_n <= 0;
                ram_adv_n <= 0;
                async_clocks <= 0;
                state <= CONFIG_HOLD;
            end
            CONFIG_HOLD: begin
                async_clocks <= async_clocks + 1'b1;
                if (async_clocks == 0) ram_adv_n <= 1;
                if (async_clocks == 5) begin
                    ram_we_n <= 1;
                    ram_ce_n <= 2'b11;
                end
                if (async_clocks == 6) begin
                    ram_cre <= 0;
                    drive_dq <= 0;
                    state <= PRIME_START;
                end
            end
            PRIME_START: begin
                // The device recommends an array read after programming BCR.
                ram_a <= 0;
                dq_out <= 0;
                drive_dq <= 1;
                ram_ce_n <= 0;
                ram_byte_n <= 0;
                ram_adv_n <= 0;
                async_clocks <= 0;
                state <= PRIME_HOLD;
            end
            PRIME_HOLD: begin
                async_clocks <= async_clocks + 1'b1;
                if (async_clocks == 0) ram_adv_n <= 1;
                if (async_clocks == 1) drive_dq <= 0;
                if (async_clocks == 2) ram_oe_n <= 0;
                if (async_clocks == 5) begin
                    ram_oe_n <= 1;
                    ram_ce_n <= 2'b11;
                    ram_byte_n <= 4'hf;
                    state <= IDLE;
                end
            end
            IDLE: begin
                if (write) begin
                    word_addr <= addr;
                    pending_data <= write_data;
                    pending_enable <= byte_enable;
                    write_high <= 0;
                    state <= WRITE_START;
                end else if (read && burst_count != 0) begin
                    word_addr <= addr;
                    words_left <= burst_count;
                    state <= READ_START;
                end
            end
            READ_START: begin
                ram_a <= word_addr[20:15];
                dq_out <= {2{word_addr[14:0], 1'b0}};
                drive_dq <= 1;
                ram_ce_n <= 0;
                ram_byte_n <= 0;
                ram_adv_n <= 0;
                received0 <= 0;
                received1 <= 0;
                burst_clocks <= 0;
                retry_chunk <= 0;
                state <= READ_ADDRESS;
            end
            READ_ADDRESS: begin
                ram_clk <= 1;
                state <= READ_TURN;
            end
            READ_TURN: begin
                ram_clk <= 0;
                ram_adv_n <= 1;
                drive_dq <= 0;
                state <= READ_ENABLE;
            end
            READ_ENABLE: begin
                ram_clk <= 1;
                ram_oe_n <= 0;
                sample_next <= 0;
                state <= READ_BURST;
            end
            READ_BURST: begin
                burst_clocks <= burst_clocks + 1'b1;
                // Sample two core clocks after the rising edge. The two devices can
                // independently stall during refresh or a row crossing.
                if (ram_clk && !sample_next) begin
                    sample_next <= 1;
                end else if (ram_clk) begin
                    ram_clk <= 0;
                    if (sample0) begin
                        received0 <= received0 + 1'b1;
                        trace_read[0] <= 1;
                        if (received0 + 1'b1 == chunk_halfwords) ram_ce_n[0] <= 1;
                    end
                    if (sample1) begin
                        received1 <= received1 + 1'b1;
                        trace_read[1] <= 1;
                        if (received1 + 1'b1 == chunk_halfwords) ram_ce_n[1] <= 1;
                    end
                end else if (ram_ce_n == 2'b11 || burst_clocks >= MAX_BURST_CLOCKS) begin
                    // Leave CE high before reissuing, including on an extended WAIT.
                    retry_chunk <= ram_ce_n != 2'b11;
                    ram_clk <= 0;
                    ram_ce_n <= 2'b11;
                    ram_oe_n <= 1;
                    ram_byte_n <= 4'hf;
                    state <= READ_RECOVER;
                end else begin
                    ram_clk <= 1;
                    sample_next <= 0;
                end
            end
            READ_RECOVER: begin
                emit_index <= 0;
                state <= retry_chunk ? READ_START : READ_EMIT;
            end
            READ_EMIT: begin
                read_data <= {emit1_hi, emit0_hi, emit1_lo, emit0_lo};
                read_valid <= 1;
                emit_index <= emit_index + 1'b1;
                if ({1'b0, emit_index} + 1'b1 == chunk_words) begin
                    word_addr <= word_addr + {{17{1'b0}}, chunk_words};
                    words_left <= words_left - {4'b0, chunk_words};
                    state <= words_left == {4'b0, chunk_words} ? IDLE : READ_START;
                end
            end
            WRITE_START: begin
                if (write_mask == 0) begin
                    state <= WRITE_NEXT;
                end else begin
                    ram_a <= word_addr[20:15];
                    dq_out <= {2{word_addr[14:0], write_high}};
                    drive_dq <= 1;
                    ram_ce_n <= {write_mask[3:2] == 0, write_mask[1:0] == 0};
                    ram_byte_n <= ~write_mask;
                    ram_adv_n <= 0;
                    ram_we_n <= 0;
                    trace_write <= {|write_mask[3:2], |write_mask[1:0]};
                    async_clocks <= 0;
                    state <= WRITE_HOLD;
                end
            end
            WRITE_HOLD: begin
                async_clocks <= async_clocks + 1'b1;
                if (async_clocks == 0) ram_adv_n <= 1;
                if (async_clocks == 1) drive_dq <= 0;
                if (async_clocks == 2) begin
                    drive_dq <= 1;
                    dq_out <= write_high ? pending_data[63:32] : pending_data[31:0];
                end
                if (async_clocks == 5) begin
                    ram_we_n <= 1;
                    ram_ce_n <= 2'b11;
                    ram_byte_n <= 4'hf;
                    drive_dq <= 0;
                    state <= WRITE_NEXT;
                end
            end
            WRITE_NEXT: begin
                write_high <= 1;
                state <= write_high ? IDLE : WRITE_START;
            end
            default: state <= POWER_UP;
        endcase
    end
endmodule

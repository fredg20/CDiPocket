

//`define DEBUG
`define dp(statement) `ifdef DEBUG $display``statement `endif

module display_file_reader (
    input clk,
    input enable,
    input reset,
    input snapshot_write,
    input [3:0] snapshot_addr,
    input [31:0] snapshot_data_in,
    output logic [31:0] snapshot_data_out,
    input st,
    input hsync,
    output bit [21:0] address,
    output bit as,
    input [15:0] din,
    input bus_ack,

    input reload_vsr,
    input [21:0] vsr_in,
    input read_pixels,

    input burstdata_valid,

    pixelstream.source out
);
    parameter bit unit_index = 0;

`ifdef VERILATOR
    string unit_name;
    initial begin
        $sformat(unit_name, "FILE%d", unit_index);
    end
`endif

    bit  [21:0] vsr = 0;
    wire [21:0] vsr_next = vsr + 2;

    assign address = vsr;

    typedef enum bit [3:0] {
        IDLE,
        READ
    } file_state_t;
    file_state_t state = IDLE;

    // Keep enough data queued to clock the RLE decoder through SDRAM arbitration.
    bit [3:0] count;

    // Reserve room for the next four-word burst, with a maximum fill of 15 words.
    wire fifo_can_hold_burst = count < 12 && !reset;

    // A high state represents the current burstdata to be a wrapped around one
    // It has to be ignored
    bit burst_overflow;

    // Current position in burst
    bit [2:0] burst_index;

    wire din_valid = !burst_overflow && burstdata_valid;

    always_comb begin
        burst_overflow = 0;
        // After wraparound of a burst, the following data
        // is not the next, but the previous. It must be ignored.
        if (burst_index > 0 && vsr[2:1] == 0) burst_overflow = burstdata_valid;
    end

    always_ff @(posedge clk) if (enable) begin
        if (reset) begin
            as <= 0;
            state <= IDLE;
            vsr <= 0;
            burst_index <= 0;
        end else if (reload_vsr) begin
            state <= IDLE;
            vsr <= vsr_in;
            burst_index <= 0;
        end else begin
            if (burstdata_valid) burst_index <= burst_index + 1;

            case (state)
                IDLE: begin
                    if (read_pixels && fifo_can_hold_burst) begin
                        state <= READ;
                        as <= 1;
                        burst_index <= 0;
                        `dp(("%s: read %x", unit_name, vsr));
                    end
                end
                READ: begin
                    if (bus_ack) begin
                        as <= 0;
                        state <= IDLE;
                    end

                    if (din_valid) vsr <= vsr_next;
                end
                default: begin
                end
            endcase
        end
    end else if (snapshot_write && snapshot_addr == 0) begin
        vsr <= snapshot_data_in[21:0];
        state <= file_state_t'(snapshot_data_in[25:22]);
        {burst_index, as} <= snapshot_data_in[29:26];
    end

    bit [15:0] mem[16];
    // Two 16-bit entries per word, lower FIFO address first.
    wire [3:0] snapshot_pair = (snapshot_addr - 4'd3) << 1;
    bit [3:0] read_index_d;
    bit [3:0] read_index_q;
    bit [3:0] write_index;
    bit [15:0] mem_read;

    bit lower_byte;

    // The memory introduces one cycle delay. This is an issue
    // when the FIFO is empty. We want to avoid using the memory readout
    // when reading from a value that is just written
    bit indizes_equal_during_write_d;
    bit indizes_equal_during_write_q;

    bit [8:0] pixelcounter;
    wire line_ended = pixelcounter >= (st ? 360 : 384);
    always_ff @(posedge clk) if (enable) begin
        if (hsync) pixelcounter <= 0;
        else if (out.write && out.strobe) pixelcounter <= pixelcounter + 1;
    end else if (snapshot_write && snapshot_addr == 1) begin
        pixelcounter <= snapshot_data_in[22:14];
    end

    assign out.write = count != 0 && !reset && !indizes_equal_during_write_q && !line_ended;

    always_comb begin
        read_index_d = read_index_q;
        if (out.strobe && lower_byte) read_index_d = read_index_q + 1;

        indizes_equal_during_write_d = write_index == read_index_d && din_valid;
    end

    always_ff @(posedge clk) if (enable) begin

        if (reset || reload_vsr) begin
            write_index <= 0;
            read_index_q <= 0;
            count <= 0;
            lower_byte <= vsr_in[0];  // handle odd addresses by ignoring the first byte
            indizes_equal_during_write_q <= 0;
        end else begin
            if (din_valid && !(out.strobe && lower_byte)) count <= count + 1;
            if (!din_valid && (out.strobe && lower_byte)) count <= count - 1;

            if (din_valid) begin
                mem[write_index] <= din;
                write_index <= write_index + 1;
                `dp(("%s: got %x", unit_name, din));
            end

            if (out.strobe) lower_byte <= !lower_byte;

            mem_read <= mem[read_index_d];
            read_index_q <= read_index_d;
            indizes_equal_during_write_q <= indizes_equal_during_write_d;
        end
    end else if (snapshot_write) begin
        case (snapshot_addr)
            1: {lower_byte, indizes_equal_during_write_q, count, read_index_q, write_index} <= snapshot_data_in[13:0];
            2: mem_read <= snapshot_data_in[15:0];
            3, 4, 5, 6, 7, 8, 9, 10: begin
                mem[snapshot_pair] <= snapshot_data_in[31:16];
                mem[snapshot_pair + 1'b1] <= snapshot_data_in[15:0];
            end
            default: ;
        endcase
    end

    always_comb begin
        case (snapshot_addr)
            0: snapshot_data_out = {2'd0, burst_index, as, state, vsr};
            1: snapshot_data_out = {9'd0, pixelcounter, lower_byte, indizes_equal_during_write_q,
                                    count, read_index_q, write_index};
            2: snapshot_data_out = {16'd0, mem_read};
            3, 4, 5, 6, 7, 8, 9, 10: snapshot_data_out = {mem[snapshot_pair], mem[snapshot_pair + 1'b1]};
            default: snapshot_data_out = 0;
        endcase
    end

    assign out.pixel = lower_byte ? mem_read[7:0] : mem_read[15:8];


endmodule

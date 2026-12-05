// The VMPEG addresses 64-bit words. The Pocket PSRAM addresses 16-bit words.
module cdi_dvc_psram #(
    parameter PORTS = 1
) (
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
    output wire [22:0] psram_addr,
    output wire [PORTS-1:0]    psram_read,
    output wire [PORTS-1:0]    psram_write,
    output wire [16*PORTS-1:0] psram_data,
    output wire [2*PORTS-1:0]  psram_byte_enable,
    input  wire [PORTS-1:0]    psram_busy,
    input  wire [PORTS-1:0]    psram_valid,
    input  wire [16*PORTS-1:0] psram_read_data
);
    localparam BEATS = 4 / PORTS;
    localparam BEAT_BITS = $clog2(BEATS);
    typedef enum logic [1:0] {IDLE, ISSUE, WAIT_DATA} state_t;
    state_t state = IDLE;
    reg [20:0] word_addr;
    reg [BEAT_BITS-1:0] beat;
    reg [7:0] words_left;
    reg writing;
    reg [63:0] pending_data;
    reg [7:0] pending_enable;
    reg [PORTS-1:0] completed;
    wire [PORTS-1:0] port_done;

    assign busy = state != IDLE;
    // With both ports, each address holds a pair of adjacent halfwords.
    assign psram_addr = {{(2-BEAT_BITS){1'b0}}, word_addr, beat};
    assign psram_byte_enable = pending_enable[beat*2*PORTS +: 2*PORTS];
    assign psram_data = pending_data[beat*16*PORTS +: 16*PORTS];
    wire issue = state == ISSUE && !(|psram_busy);
    wire skip_beat = state == ISSUE && writing && psram_byte_enable == 0;
    wire finish_beat = skip_beat || (state == WAIT_DATA && (&(completed | port_done)));

    genvar port_index;
    generate
        for (port_index = 0; port_index < PORTS; port_index = port_index + 1) begin : g_port
            assign psram_read[port_index] = issue && !writing;
            assign psram_write[port_index] = issue && writing && |psram_byte_enable[2*port_index +: 2];
            assign port_done[port_index] = writing ? !psram_busy[port_index] : psram_valid[port_index];
        end
    endgenerate

    always @(posedge clk) begin
        read_valid <= 0;
        if (state == WAIT_DATA && !writing) begin
            for (integer i = 0; i < PORTS; i = i + 1) begin
                if (psram_valid[i])
                    read_data[(beat*PORTS + i)*16 +: 16] <= psram_read_data[i*16 +: 16];
            end
        end
        if (state == IDLE && (write || (read && burst_count != 0))) begin
            word_addr <= addr;
            beat <= 0;
            words_left <= write ? 8'd1 : burst_count;
            writing <= write;
            pending_data <= write_data;
            pending_enable <= byte_enable;
            state <= ISSUE;
        end else if (finish_beat) begin
            beat <= beat + 1'b1;
            state <= ISSUE;
            if (&beat) begin
                read_valid <= !writing;
                word_addr <= word_addr + 1'b1;
                words_left <= words_left - 1'b1;
                if (words_left == 1)
                    state <= IDLE;
            end
        end else if ((|psram_read) || (|psram_write)) begin
            completed <= 0;
            state <= WAIT_DATA;
        end else if (state == WAIT_DATA) begin
            completed <= completed | port_done;
        end
    end
endmodule

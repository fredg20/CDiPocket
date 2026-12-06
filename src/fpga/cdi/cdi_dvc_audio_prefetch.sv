// The Philips DVC driver normally waits until a CD audio packet's SCR is due.
// Its CDIC descriptor can be reused before the next timer poll. When the MPEG
// buffer has room during playback, let this comparison admit the packet early.
module cdi_dvc_audio_prefetch (
    input wire clk, reset,
    input wire [31:0] pc, d0,
    input wire [23:1] address,
    input wire byte_read, word_read, control_write,
    input wire [7:0] byte_data,
    input wire [15:0] word_data, write_data,
    input wire audio_dma_request, audio_dma_done, audio_prefetch_room,
    output wire prefetch
);
    localparam [31:0] BUFFER_READ = 32'h00e50c9a;
    localparam [31:0] BUFFER_FILL = 32'h0042a56a;
    localparam [31:0] COMPARE = 32'h00e50832;
    localparam [31:0] BRANCH = 32'h00e50836;
    localparam [31:0] MAX_SCR_LEAD = 5400; // 240 ms at 22.5 kHz

    reg [23:1] selected_address, high_address;
    reg selected_valid = 0, may_transfer = 0, busy = 0;
    reg previous_compare = 0, previous_branch = 0;
    reg high_seen = 0, compare_valid = 0;
    reg [31:0] compare_clock, compare_scr;

    wire selected_bus_address = selected_valid && address == selected_address;
    wire visit = byte_read && pc == BUFFER_READ;
    wire select_buffer = visit && byte_data[0] && !selected_bus_address && !busy;
    wire release_buffer = control_write && !write_data[8] && selected_bus_address;
    wire refill_buffer = control_write && write_data[8] && selected_bus_address && pc == BUFFER_FILL;
    wire in_madriv = pc >= 32'h00e4fc20 && pc < 32'h00e51a14;
    wire at_compare = pc == COMPARE;
    wire finished_compare = previous_branch && (pc == 32'h00e5083a || pc == 32'h00e50852);
    wire [31:0] lead = compare_scr - compare_clock;

    assign prefetch = !reset && selected_valid && may_transfer && compare_valid &&
                      audio_prefetch_room && (!compare_scr[31] || compare_clock[31]) &&
                      lead != 0 && lead <= MAX_SCR_LEAD;

    always @(posedge clk) begin
        if (reset) begin
            selected_valid <= 0;
            may_transfer <= 0;
            busy <= 0;
            previous_compare <= 0;
            previous_branch <= 0;
            high_seen <= 0;
            compare_valid <= 0;
        end else begin
            previous_compare <= at_compare;
            previous_branch <= pc == BRANCH;
            if (!at_compare) high_seen <= 0;
            if (at_compare && !previous_compare) compare_valid <= 0;

            // CMP.L reads the big-endian clock as two consecutive acknowledged words.
            if (at_compare && word_read) begin
                if (!high_seen || address == high_address) begin
                    high_seen <= 1;
                    high_address <= address;
                    compare_clock[31:16] <= word_data;
                end else if (address == high_address + 1'b1) begin
                    compare_clock[15:0] <= word_data;
                    compare_scr <= d0;
                    compare_valid <= 1;
                end
            end

            if (visit && !busy) may_transfer <= byte_data[0];
            if (select_buffer) begin
                selected_address <= address;
                selected_valid <= 1;
                compare_valid <= 0;
            end
            if (finished_compare) compare_valid <= 0;

            if (audio_dma_request && selected_valid && may_transfer && in_madriv) busy <= 1;
            if (audio_dma_done) busy <= 0;
            if (release_buffer || refill_buffer) begin
                selected_valid <= 0;
                may_transfer <= 0;
                busy <= 0;
            end
        end
    end
endmodule

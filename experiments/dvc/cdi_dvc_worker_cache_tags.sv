// Eight cache entries, each holding three consecutive 64-bit PSRAM words.
module cdi_dvc_worker_cache_tags (
    input wire clk,
    input wire flush,
    input wire [20:0] word_addr,
    input wire fill,
    input wire [2:0] fill_slot,
    input wire invalidate_word,
    output reg hit,
    output reg [2:0] hit_slot,
    output reg [1:0] hit_word
);
    reg [7:0] valid = 0;
    reg [20:0] base_word [8];
    wire [7:0] matching;
    wire [20:0] distance [8];

    genvar slot;
    generate
        for (slot = 0; slot < 8; slot = slot + 1) begin : g_match
            // The PSRAM bridge wraps a burst at the end of the 21-bit address space.
            assign distance[slot] = word_addr - base_word[slot];
            assign matching[slot] = valid[slot] && distance[slot] <= 21'd2;
        end
    endgenerate

    always_comb begin
        hit = |matching;
        hit_slot = 0;
        hit_word = 0;
        for (integer i = 0; i < 8; i = i + 1) begin
            if (matching[i]) begin
                hit_slot = 3'(i);
                hit_word = distance[i][1:0];
            end
        end
    end

    always @(posedge clk) begin
        if (flush) begin
            valid <= 0;
        end else if (invalidate_word) begin
            // Entries can overlap. Drop every cached copy of the written word.
            valid <= valid & ~matching;
        end else if (fill) begin
            base_word[fill_slot] <= word_addr;
            valid[fill_slot] <= 1;
        end
    end
endmodule

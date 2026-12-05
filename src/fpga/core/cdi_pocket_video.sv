// Convert MCD212 timing to the Pocket's VIDEO bus.
module cdi_pocket_video (
    input  wire        clk,
    input  wire        hsync, vsync, hblank, vblank,
    input  wire [23:0] rgb,
    input  wire        interlaced, even_field,
    input  wire [1:0]  next_scaler_slot,
    input  wire        live,
    input  wire [23:0] boot_rgb,
    output reg  [23:0] video_rgb = 0,
    output reg         video_hs = 0,
    output reg         video_vs = 0,
    output reg         video_de = 0,
    output reg         video_skip = 0
);
    reg hsync_q = 0, vsync_q = 0;
    reg [2:0] line_delay = 0;
    reg [1:0] pixel_phase = 0;
    reg mode_live = 0;
    wire active = !hblank && !vblank;
    wire field_start = vsync && !vsync_q;

    always @(posedge clk) begin
        hsync_q <= hsync;
        vsync_q <= vsync;
        line_delay <= {line_delay[1:0], hsync && !hsync_q};
        video_hs <= line_delay[2];
        video_vs <= field_start;
        video_de <= active;
        video_skip <= active && pixel_phase != 0;
        if (hblank) pixel_phase <= 0;
        else pixel_phase <= pixel_phase + 1'b1;
        if (field_start) mode_live <= live;

        video_rgb <= 0;
        if (field_start && interlaced)
            // APF receives the odd field first and the even field last.
            video_rgb <= {20'd0, even_field, !even_field, 1'b1, 1'b0};
        else if (active)
            video_rgb <= mode_live ? rgb : boot_rgb;
        else if (video_de)
            // Select the scaler for the next field at the end of an active line.
            video_rgb <= {9'd0, next_scaler_slot, 13'd0};
    end
endmodule

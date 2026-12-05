`timescale 1ns / 1ps

module cdi_pocket_video_tb;
    reg clk = 0;
    always #5 clk = ~clk;

    reg hsync = 0, vsync = 0, hblank = 1, vblank = 1;
    reg interlaced = 0, even_field = 0, live = 0;
    reg [1:0] next_scaler_slot = 0;
    reg [23:0] rgb = 24'h123456;
    reg [23:0] boot_rgb = 24'h805010;
    wire [23:0] video_rgb;
    wire video_hs, video_vs, video_de, video_skip;
    cdi_pocket_video dut (.*);

    task automatic check_field(input bit interlace, input bit even,
                               input bit show_picture,
                               input [3:0] features, input [1:0] slot);
        integer pixels;
        @(negedge clk);
        hsync = 1;
        vsync = 1;
        interlaced = interlace;
        even_field = even;
        next_scaler_slot = slot;
        live = show_picture;
        @(negedge clk);
        if (!video_vs || video_hs || video_de || video_rgb !== {20'd0, features})
            $fatal(1, "Incorrect frame flags");
        hsync = 0;
        vsync = 0;
        repeat (2) begin
            @(negedge clk);
            if (video_vs || video_hs)
                $fatal(1, "HS overlaps the VS guard interval");
        end
        @(negedge clk);
        if (!video_hs)
            $fatal(1, "Missing line pulse");
        @(negedge clk);
        if (video_hs || video_de)
            $fatal(1, "Incorrect horizontal blanking");

        hblank = 0;
        vblank = 0;
        pixels = 0;
        for (integer i = 0; i < 1536; i = i + 1) begin
            @(negedge clk);
            if (!video_de || video_hs || video_vs ||
                video_rgb !== (show_picture ? rgb : boot_rgb))
                $fatal(1, "Incorrect active line at clock %0d", i);
            if (!video_skip)
                pixels = pixels + 1;
        end
        if (pixels != 384)
            $fatal(1, "Expected 384 active pixels, received %0d", pixels);
        hblank = 1;
        vblank = 1;
        @(negedge clk);
        if (video_de || video_skip || video_rgb !== {9'd0, slot, 13'd0})
            $fatal(1, "Incorrect scaler command");
        @(negedge clk);
        if (video_rgb !== 0)
            $fatal(1, "RGB must return to zero after end-of-line command");
    endtask

    initial begin
        check_field(0, 0, 0, 4'h0, 2'd0);
        check_field(0, 0, 1, 4'h0, 2'd1);
        check_field(1, 0, 1, 4'h6, 2'd2);
        check_field(1, 1, 1, 4'ha, 2'd3);
        check_field(1, 0, 1, 4'h6, 2'd3);
        check_field(1, 1, 1, 4'ha, 2'd0);
        check_field(0, 0, 1, 4'h0, 2'd0);
        $display("PASS: Pocket frame flags, sync spacing, 384 pixels and scaler selection");
        $finish;
    end
endmodule

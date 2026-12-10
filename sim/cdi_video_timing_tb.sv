`timescale 1ns / 1ps

module cdi_video_timing_tb;
    reg clk = 0;
    always #5 clk = ~clk;

    reg fd = 0, sm = 0;
    wire parity, active_fd, active_sm, vsync, new_line, vblank_no_st;
    wire [8:0] video_y;
    wire [12:0] video_x;
    wire [1:0] next_scaler_mode;
    video_timing timing (
        .clk, .reset(1'b0), .parity, .sm, .cf(1'b1), .st(1'b0), .cm(1'b0), .fd,
        .video_y, .video_x, .vsync, .vblank_no_st, .new_line, .active_sm, .active_fd,
        .next_scaler_mode, .mode_stable()
    );

    integer cycles = 0;
    always @(posedge clk)
        cycles <= cycles + 1;

    task automatic field(input [1:0] mode, input bit odd,
                         input [1:0] next_slot, input integer switch_line,
                         input [1:0] requested_mode);
        integer field_start_cycle, total_lines, clocks_per_line, visible_lines;
        field_start_cycle = cycles;
        visible_lines = 0;
        total_lines = (mode[0] ? 262 : 312) + (odd ? 0 : 1);
        clocks_per_line = mode[0] ? (mode[1] ? 1907 : 1910) : 1920;
        if ({active_sm, active_fd} !== mode || parity !== odd || vsync !== odd)
            $fatal(1, "Unexpected mode or parity at field start, expected %b/%b", mode, odd);
        do begin
            @(negedge clk);
            if (!(new_line && video_y == 0)) begin
                if ({active_sm, active_fd} !== mode || parity !== odd || next_scaler_mode !== next_slot)
                    $fatal(1, "A mode or scaler changed inside field at %0d,%0d", video_x, video_y);
                if (video_y == 0 && video_x == clocks_per_line / 2 + 1 && !vsync)
                    $fatal(1, "Missing centered sync pulse in field %b/%b", mode, odd);
                if (video_x == 400) begin
                    if (!vblank_no_st)
                        visible_lines = visible_lines + 1;
                    if (video_y == switch_line)
                        {sm, fd} = requested_mode;
                end
            end
        end while (!(new_line && video_y == 0));
        if (cycles - field_start_cycle != total_lines * clocks_per_line)
            $fatal(1, "Incorrect field duration in mode %b", mode);
        if (visible_lines != (mode[0] ? 240 : 280))
            $fatal(1, "Incorrect active height in mode %b: %0d", mode, visible_lines);
    endtask

    initial begin
        do @(negedge clk); while (!(new_line && video_y == 0));
        // Switch during vertical blanking, after the last earlier DE edge.
        field(0, 1, 0, 299, 1);
        field(0, 1, 1, -1, 0);
        field(1, 1, 1, 259, 3);
        field(1, 1, 3, -1, 0);
        // Switch back in the odd field. The current and queued pairs finish.
        field(3, 1, 3, 259, 0);
        field(3, 0, 3, -1, 0);
        field(3, 1, 3, -1, 0);
        field(3, 0, 0, -1, 0);
        field(0, 1, 0, 299, 2);
        field(0, 1, 2, -1, 0);
        field(2, 1, 2, -1, 0);
        field(2, 0, 2, -1, 0);
        $display("PASS: PAL/NTSC field lengths, active heights and complete-frame mode switches");
        $finish;
    end

    initial begin
        #100000000;
        $fatal(1, "Timed out waiting for video sync");
    end
endmodule

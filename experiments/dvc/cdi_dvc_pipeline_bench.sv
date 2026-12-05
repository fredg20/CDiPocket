`timescale 1ns/1ps
`include "bus.svh"
`include "videotypes.svh"

// Video pipeline only. The host delivers the video PES bodies at their pack SCRs.
module cdi_dvc_pipeline_bench #(parameter BURST_PSRAM = 0, parameter IDEAL_MEMORY = 0);
    reg clk30 = 0, clk_mpeg = 0;
    reg reset = 1, enabled = 0;
    always #2 clk30 = !clk30;
    always #1 clk_mpeg = !clk_mpeg;

    integer raster_x = 0, raster_y = 0;
    wire hsync = raster_x < 140;
    wire hblank = raster_x < 280 || raster_x >= 1750;
    wire vsync = raster_y < 3;
    wire vblank = raster_y < 22;
    always @(posedge clk30) begin
        if (raster_x == 1908) begin
            raster_x <= 0;
            raster_y <= raster_y == 261 ? 0 : raster_y + 1;
        end else begin
            raster_x <= raster_x + 1;
        end
    end

    integer display_fetch = 1, paced_input = 1, target_frames = 16;
    integer cycle_limit = 150000000;
    integer write_log = 0;
    string write_log_path;
    string clip_dir = "../..";
    reg [7:0] input_byte = 0;
    reg input_valid = 0;
    wire fifo_full;
    ddr_if frame_memory ();
    mpeg_video decoder (
        .clk30, .clk_mpeg, .reset, .dsp_enable(enabled), .clear_fifo(1'b0),
        .reset_persistent_storage(reset), .playback_active(enabled), .synchronous_playback(1'b0),
        .decoder_active(enabled), .single_step(1'b0), .slow_motion(3'd0),
        .data_byte(input_byte), .data_strobe(input_valid), .fifo_full,
        .trace_capture_decoder(1'b0), .trace_psram_activity(6'd0),
        .ddrif(frame_memory), .vcd_pixel_clock(1'b1), .debug_activate_vcd_filter(1'b0),
        .hsync, .vsync, .hblank, .vblank,
        .display_offset_y(9'd0), .display_offset_x(9'd0),
        .window_offset_y(9'd0), .window_offset_x(9'd0), .window_width(9'd352), .window_height(9'd240),
        .show_on_next_video_frame(display_fetch != 0), .demuxer_decoding_timestamp(33'd0),
        .demuxer_decoding_timestamp_updated(1'b0), .demuxer_system_clock_reference(33'd0), .dclk(32'd0)
    );

    generate if (BURST_PSRAM) begin : g_burst
        wire [21:16] ram_a;
        wire [15:0] ram0_dq, ram1_dq;
        wire [1:0] ram_wait, ram_ce_n;
        wire ram_clk, ram_adv_n, ram_cre, ram_oe_n, ram_we_n;
        wire [3:0] ram_byte_n;
        cdi_dvc_psram_burst bridge (
            .clk(clk_mpeg), .addr(frame_memory.addr[20:0]), .read(frame_memory.read), .write(frame_memory.write),
            .burst_count(frame_memory.burstcnt), .write_data(frame_memory.wdata), .byte_enable(frame_memory.byteenable),
            .busy(frame_memory.busy), .read_data(frame_memory.rdata), .read_valid(frame_memory.rdata_ready),
            .ram_a, .ram0_dq, .ram1_dq, .ram_wait,
            .ram_clk, .ram_adv_n, .ram_cre, .ram_ce_n, .ram_oe_n, .ram_we_n, .ram_byte_n,
            .trace_read(), .trace_write(), .trace_busy()
        );
        cdi_dvc_burst_ram_model #(.WAIT_CLOCKS(3)) memory0 (
            .clk(clk_mpeg), .ram_clk, .adv_n(ram_adv_n), .ce_n(ram_ce_n[0]), .cre(ram_cre),
            .oe_n(ram_oe_n), .we_n(ram_we_n), .byte_n(ram_byte_n[1:0]),
            .ram_a, .dq(ram0_dq), .ram_wait(ram_wait[0])
        );
        cdi_dvc_burst_ram_model #(.WAIT_CLOCKS(4)) memory1 (
            .clk(clk_mpeg), .ram_clk, .adv_n(ram_adv_n), .ce_n(ram_ce_n[1]), .cre(ram_cre),
            .oe_n(ram_oe_n), .we_n(ram_we_n), .byte_n(ram_byte_n[3:2]),
            .ram_a, .dq(ram1_dq), .ram_wait(ram_wait[1])
        );
    end else if (IDEAL_MEMORY) begin : g_ideal
        reg [63:0] pixels [1 << 21];
        reg [20:0] read_addr = 0;
        reg [7:0] words_left = 0;
        assign frame_memory.busy = words_left != 0;

        always @(posedge clk_mpeg) begin
            frame_memory.rdata_ready <= 0;
            if (words_left != 0) begin
                frame_memory.rdata <= pixels[read_addr];
                frame_memory.rdata_ready <= 1;
                read_addr <= read_addr + 1'b1;
                words_left <= words_left - 1'b1;
            end else if (frame_memory.write) begin
                for (integer lane = 0; lane < 8; lane = lane + 1)
                    if (frame_memory.byteenable[lane])
                        pixels[frame_memory.addr[20:0]][lane*8 +: 8] <= frame_memory.wdata[lane*8 +: 8];
            end else if (frame_memory.read) begin
                read_addr <= frame_memory.addr[20:0];
                words_left <= frame_memory.burstcnt;
            end
        end
    end else begin : g_async
        wire [22:0] psram_addr;
        wire [1:0] psram_read, psram_write;
        wire [31:0] psram_data;
        wire [3:0] psram_byte_enable;
        reg [1:0] psram_busy = 0, psram_valid = 0;
        reg [31:0] psram_read_data = 0;
        cdi_dvc_psram #(.PORTS(2)) bridge (
            .clk(clk_mpeg), .addr(frame_memory.addr[20:0]), .read(frame_memory.read), .write(frame_memory.write),
            .burst_count(frame_memory.burstcnt), .write_data(frame_memory.wdata), .byte_enable(frame_memory.byteenable),
            .busy(frame_memory.busy), .read_data(frame_memory.rdata), .read_valid(frame_memory.rdata_ready),
            .psram_addr, .psram_read, .psram_write, .psram_data, .psram_byte_enable,
            .psram_busy, .psram_valid, .psram_read_data
        );

        reg [7:0] pixels [1 << 24];
        integer clocks_left [2] = '{default: 0};
        integer byte_address [2];
        reg [1:0] pending_read = 0;
        always @(posedge clk_mpeg) begin
            psram_valid <= 0;
            for (integer p = 0; p < 2; p = p + 1) begin
                if (psram_read[p] || psram_write[p]) begin
                    integer address;
                    address = int'(psram_addr)*4 + p*2;
                    clocks_left[p] <= 6;
                    byte_address[p] <= address;
                    psram_busy[p] <= 1;
                    pending_read[p] <= psram_read[p];
                    if (psram_write[p]) begin
                        if (psram_byte_enable[p*2]) pixels[address] <= psram_data[p*16 +: 8];
                        if (psram_byte_enable[p*2+1]) pixels[address+1] <= psram_data[p*16+8 +: 8];
                    end
                end else if (psram_busy[p]) begin
                    clocks_left[p] <= clocks_left[p] - 1;
                    if (clocks_left[p] == 1) begin
                        psram_busy[p] <= 0;
                        psram_valid[p] <= pending_read[p];
                        psram_read_data[p*16 +: 16] <= {pixels[byte_address[p]+1], pixels[byte_address[p]]};
                    end
                end
            end
        end
    end endgenerate

    reg [7:0] stream [1048576];
    reg [95:0] packets [768];
    integer packet_count, packet_index = 1, data_index = 0, ticks30 = 0;
    integer byte_gap = 0;
    initial begin
        if (BURST_PSRAM && IDEAL_MEMORY)
            $fatal(1, "select one frame memory model");
        void'($value$plusargs("display=%d", display_fetch));
        void'($value$plusargs("paced=%d", paced_input));
        void'($value$plusargs("frames=%d", target_frames));
        void'($value$plusargs("cycle_limit=%d", cycle_limit));
        void'($value$plusargs("clip_dir=%s", clip_dir));
        if ($value$plusargs("write_log=%s", write_log_path)) begin
            write_log = $fopen(write_log_path, "w");
            if (!write_log) $fatal(1, "cannot open write log");
        end
        $readmemh({clip_dir, "/pipeline-video.hex"}, stream);
        $readmemh({clip_dir, "/pipeline-packets.hex"}, packets);
        packet_count = int'(packets[0][31:0]);
        if (packet_count < 1 || packet_count >= $size(packets) || target_frames < 1)
            $fatal(1, "invalid clip or measurement window");
        repeat (8) @(negedge clk30);
        reset = 0;
        repeat (8) @(negedge clk30);
        enabled = 1;
    end

    always @(negedge clk30) begin
        input_valid = 0;
        if (enabled) begin
            ticks30 = ticks30 + 1;
            if (byte_gap != 0) begin
                byte_gap = byte_gap - 1;
            end else if (packet_index <= packet_count && !fifo_full &&
                         (paced_input == 0 || ticks30 >= int'(packets[packet_index][95:64]))) begin
                input_byte = stream[data_index];
                input_valid = 1;
                byte_gap = 3;
                data_index = data_index + 1;
                if (data_index == int'(packets[packet_index][31:0])) packet_index = packet_index + 1;
            end
        end
    end

    // Observe the ready-byte reads in the unmodified producer firmware.
    wire ready_read = decoder.dmem_rsp_valid_1 && decoder.dmem_cmd_valid_1_q &&
                      decoder.dmem_cmd_ready_1_q && !decoder.dmem_cmd_payload_write_1_q &&
                      decoder.dmem_cmd_payload_address_1_q[31:24] == 8'h40 &&
                      int'(decoder.dmem_cmd_payload_address_1_q[12:0]) % 288 == 284;
    reg producer_wait = 0;
    integer frame_count = 0, picture_count = 0, cycle = 0, measured_cycles = 0;
    integer wait_free = 0, wait_sync = 0, worker_idle = 0, worker_idle_with_input = 0;
    integer low_input = 0, display_active = 0, worker_wait_display = 0, worker_pending = 0;
    integer decoder_idle_with_worker = 0, output_queued = 0;
    integer worker_idct = 0, worker_motion = 0;
    wire worker_requests_memory = decoder.worker_2_ddr.acquire || decoder.worker_3_ddr.acquire;
    reg [63:0] write_signature = 64'hcbf29ce484222325;
    always @(posedge clk_mpeg) begin
        cycle <= cycle + 1;
        if (frame_memory.write && !frame_memory.busy) begin
            write_signature <= (write_signature ^ frame_memory.wdata ^
                                {27'b0, frame_memory.addr, frame_memory.byteenable}) * 64'h100000001b3;
            if (write_log) $fdisplay(write_log, "%08h %016h %02h", frame_memory.addr,
                                     frame_memory.wdata, frame_memory.byteenable);
        end
        if (ready_read) producer_wait <= decoder.dmem_rsp_payload_data_1[7:0] != 0;
        if (decoder.latch_frame_for_display_clk_mpeg) picture_count <= picture_count + 1;
        if (frame_count >= 3) begin
            measured_cycles <= measured_cycles + 1;
            if (producer_wait && decoder.soft_state1 == 27) wait_sync <= wait_sync + 1;
            if (producer_wait && decoder.soft_state1 != 27) wait_free <= wait_free + 1;
            if (decoder.trace_worker_state == 35) worker_idle <= worker_idle + 1;
            if (decoder.trace_worker_state == 10 || decoder.trace_worker_state == 11)
                worker_idct <= worker_idct + 1;
            if (decoder.trace_worker_state == 34) worker_motion <= worker_motion + 1;
            if (decoder.trace_worker_state == 35 && decoder.fifo_level_clk_mpeg > 1024)
                worker_idle_with_input <= worker_idle_with_input + 1;
            if (decoder.fifo_level_clk_mpeg < 1024) low_input <= low_input + 1;
            if (decoder.ddrmux.a_active) display_active <= display_active + 1;
            if (worker_requests_memory) worker_pending <= worker_pending + 1;
            if (worker_requests_memory && decoder.ddrmux.a_active) worker_wait_display <= worker_wait_display + 1;
            if (decoder.trace_worker_state == 35 && producer_wait) decoder_idle_with_worker <= decoder_idle_with_worker + 1;
            if (decoder.pictures_in_output_fifo_clk_mpeg != 0) output_queued <= output_queued + 1;
        end

        if (decoder.just_decoded_commit) begin
            frame_count <= frame_count + 1;
            $display("FRAME %0d cycle %0d, bytes %0d, FIFO %0d, writes %016h", frame_count+1, cycle, data_index,
                     decoder.fifo_level_clk_mpeg, write_signature);
            if (frame_count == target_frames + 2) begin
                if ((display_active != 0) != (display_fetch != 0))
                    $fatal(1, "display arbitration did not match the requested mode");
                $display("PROFILE psram_burst=%0d display=%0d paced=%0d frames=%0d cycles=%0d displayed_total=%0d",
                         BURST_PSRAM, display_fetch, paced_input, target_frames, measured_cycles, picture_count);
                $display("WAITS mailbox=%0d sync=%0d worker_idle=%0d worker_idle_with_input=%0d low_input=%0d",
                         wait_free, wait_sync, worker_idle, worker_idle_with_input, low_input);
                $display("MEMORY display_active=%0d worker_wait_display=%0d worker_pending=%0d overlap_idle=%0d output_queued=%0d",
                         display_active, worker_wait_display, worker_pending, decoder_idle_with_worker, output_queued);
                $display("WORKER ideal_memory=%0d idct=%0d motion=%0d", IDEAL_MEMORY, worker_idct, worker_motion);
                if (write_log) $fclose(write_log);
                $finish;
            end
        end
        if (cycle == cycle_limit)
            $fatal(1, "timeout, %0d frames, %0d input bytes, decoder %h worker %h", frame_count, data_index,
                   decoder.soft_state1, decoder.trace_worker_state);
    end
endmodule

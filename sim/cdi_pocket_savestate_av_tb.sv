`timescale 1ns / 1ps

`include "videotypes.svh"

module cdi_pocket_savestate_av_tb;
    bit clk, host_clk;
    always #5 clk = !clk;
    always #2 host_clk = !host_clk;

    bit reset = 1, pause_request, region_pending;
    bit cs;
    bit [15:0] display_mode = 16'hc200;
    wire pause_clients, pause_media, pause_av, av_quiet, video_step, snapshot_ready;
    wire snapshot_owner, snapshot_refresh;
    wire host_busy, host_paused;
    wire [24:0] addr;
    wire read, write, refresh, burst;
    wire hsync, vsync, hblank, vblank, interlaced, even_field;
    wire [1:0] scaler_slot;
    rgb888_s rgb;
    int memory_cycles, video_reads, refreshes;
    bit read_burst, extend_video_read;
    bit [24:0] read_addr;
    wire busy = memory_cycles != 0;
    wire valid = read_burst && memory_cycles inside {[2:5]};
    wire [24:0] word_addr = {read_addr[24:3], 3'b000} | ((read_addr + 25'(2 * (5 - memory_cycles))) & 25'd6);

    function automatic [15:0] vram_word(input [24:0] byte_addr);
        case (byte_addr)
            25'h400, 25'h404: return 16'hd800; // ICA: set bright green backdrop.
            25'h402, 25'h406: return 16'h000a;
            default: return 0; // ICA STOP and blank display data.
        endcase
    endfunction

    always @(posedge clk) begin
        if (reset) begin
            memory_cycles <= 0;
            video_reads <= 0;
            refreshes <= 0;
        end else if (busy) begin
            memory_cycles <= memory_cycles - 1;
        end else if (snapshot_owner ? snapshot_refresh : read) begin
            read_addr <= addr;
            read_burst <= burst && !snapshot_owner;
            memory_cycles <= extend_video_read && burst ? 32 : 8;
            if (refresh) refreshes <= refreshes + 1;
            else video_reads <= video_reads + 1;
        end
    end

    cdi_pocket_pause_control coordinator (
        .host_clk, .host_reset_n(!reset), .host_request(pause_request), .host_busy, .host_paused,
        .region_pending, .slot_write(1'b0), .slot_update(1'b0), .slot_update_id(16'd0), .slot_update_size(32'd0),
        .disc_update(), .disc_update_id(), .disc_update_size(), .media_selection_pending(),
        .clk, .reset, .pause_allowed(1'b1), .pause_clients, .cpu_quiet(pause_clients), .cdic_quiet(1'b1),
        .pause_media, .media_quiet(pause_media), .cdic_sector_quiet(1'b1),
        .pause_av, .av_quiet, .memory_busy(busy), .live_memory_request(read || write),
        .refresh_due(refresh), .snapshot_owner, .snapshot_ready, .snapshot_refresh
    );

    mcd212 video (
        .clk, .reset, .pause_request(pause_av), .pause_quiet(av_quiet), .video_step,
        .cpu_address(23'h27fff9), .cpu_din(display_mode), .cpu_dout(),
        .cpu_uds(cs), .cpu_lds(cs), .cpu_write_strobe(cs), .cpu_bus_ack(), .cs,
        .dvc_ram_cs(1'b0), .dvc_rom_cs(1'b0),
        .vidout(rgb), .hsync, .vsync, .hblank(), .vblank(), .hblank_ext(hblank), .vblank_ext(vblank),
        .vga_f1(even_field), .video_interlaced(interlaced), .video_60hz(), .startup_60hz(1'b0),
        .next_scaler_mode(scaler_slot), .vsd(), .sdram_addr(addr), .sdram_rd(read), .sdram_wr(write),
        .sdram_word(), .sdram_din(), .sdram_dout(vram_word(word_addr)), .sdram_busy(busy),
        .sdram_burst(burst), .sdram_refresh(refresh), .sdram_burstdata_valid(valid),
        .irq(), .debug_force_video_plane(2'd0), .config_disable_cpu_starve(1'b1),
        .config_rgb888(1'b1), .config_crop_st(1'b0)
    );

    wire [23:0] video_rgb;
    wire video_hs, video_vs, video_de;
    cdi_pocket_video video_out (
        .clk, .hsync, .vsync, .hblank, .vblank, .rgb, .interlaced, .even_field,
        .next_scaler_slot(scaler_slot), .live(1'b1), .boot_rgb(24'd0),
        .video_rgb, .video_hs, .video_vs, .video_de, .video_skip()
    );

    wire signed [15:0] left, right;
    wire audio_mclk, audio_lrck, audio_dac;
    cdi_pocket_audio audio_out (
        .host_clk, .source_clk(clk), .run(!reset && !av_quiet), .left, .right,
        .audio_mclk, .audio_lrck, .audio_dac
    );

    bit play;
    bit [7:0] sample_phase;
    always @(posedge clk) sample_phase <= sample_phase + 1'b1;
    int samples[2];
    logic [31:0] baseline[160];
    for (genvar stream = 0; stream < 2; stream++) begin : sound
        wire enable_audio = stream == 0 || video_step;
        wire [12:0] sample_addr;
        wire sample_read;
        bit [15:0] sample_data;
        wire signed [15:0] pcm_left, pcm_right;
        audioplayer player (
            .clk, .enable(enable_audio), .reset, .sample_tick37(1'b0),
            .sample_tick44(sample_phase == 0), .mem_addr(sample_addr), .mem_rd(sample_read),
            .mem_data(sample_data), .mem_ack(sample_read), .start_playback(play),
            .stop_playback(1'b0), .cdda_mode(1'b1), .abort_playback(1'b0), .last_refreshed_buffer(1'b0),
            .playback_active(), .finished_buffer_playback(), .decoder_disable_audiomap(),
            .audio_left(pcm_left), .audio_right(pcm_right)
        );
        if (stream == 1) assign {left, right} = {pcm_left, pcm_right};

        always @(posedge clk) begin
            if (reset) begin
                samples[stream] <= 0;
            end else if (enable_audio) begin
                if (sample_read) sample_data <= {sample_addr[7:0], 3'b101, sample_addr[12:8]};
                if (player.strobe_fifo && samples[stream] < 160) begin
                    samples[stream] <= samples[stream] + 1;
                    if (stream == 0) baseline[samples[stream]] <= {player.xa_fifo_out[0].sample, player.xa_fifo_out[1].sample};
                    else if ({player.xa_fifo_out[0].sample, player.xa_fifo_out[1].sample} !== baseline[samples[stream]] &&
                             samples[stream] < samples[0])
                        $fatal(1, "Resumed PCM diverged from continuous playback at sample %0d", samples[stream]);
                end
            end
        end
    end

    int lines, fields, audio_edges, core_cycles, last_line, silent_from;
    bit lrck_previous, check_silence;
    always @(negedge clk) begin
        core_cycles++;
        if (video_hs) begin
            if (av_quiet && last_line != 0 && core_cycles - last_line != (interlaced ? 1907 : 1920))
                $fatal(1, "Horizontal sync interrupted during pause");
            lines++;
            last_line = core_cycles;
        end
        if (video_vs) fields++;
        if (av_quiet && video_de && video_rgb != 24'h101010)
            $fatal(1, "Paused video output contained live pixels");
    end
    always @(negedge host_clk) begin
        if (lrck_previous != audio_lrck) audio_edges++;
        lrck_previous = audio_lrck;
        if (av_quiet && check_silence && audio_edges >= silent_from && audio_dac)
            $fatal(1, "Paused I2S output was not silent");
    end

    initial begin
        int reads_at_pause, fields_at_pause, lines_at_pause, samples_at_pause, audio_at_pause, refresh_at_pause;
        logic [31:0] pcm_at_pause;
        logic [22:0] raster_at_pause;
        repeat (8) @(negedge clk);
        reset = 0;
        if ($test$plusargs("NTSC_INTERLACED")) display_mode = 16'hf200;
        cs = 1;
        @(negedge clk);
        cs = 0;
        // Run until a visible field has established the programmed backdrop.
        wait (video_de && video_rgb == 24'h10e610 && video.mode_stable);
        wait (video.video_y == (interlaced ? 9'd253 : 9'd301));
        @(negedge clk);
        play = 1;
        @(negedge clk);
        play = 0;
        extend_video_read = 1;
        // Start the pause during the next ICA read in vertical blanking.
        wait (vblank && busy && read_burst && read_addr >= 25'h400 && read_addr <= 25'h408);
        @(negedge clk);
        extend_video_read = 0;
        pause_request = 1;
        wait (pause_av);
        if (av_quiet || !busy) $fatal(1, "Test missed the in-flight video burst");
        wait (snapshot_ready);
        @(negedge clk);
        if (busy || !av_quiet || !vblank) $fatal(1, "Snapshot started before the video burst drained in blanking");
        reads_at_pause = video_reads;
        refresh_at_pause = refreshes;
        fields_at_pause = fields;
        lines_at_pause = lines;
        samples_at_pause = samples[1];
        if (samples_at_pause < 10 || samples_at_pause > 150)
            $fatal(1, "Audio fixture was not playing midstream at pause (%0d samples)", samples_at_pause);
        audio_at_pause = audio_edges;
        silent_from = audio_edges + 4;
        check_silence = 1;
        pcm_at_pause = {left, right};
        raster_at_pause = video.parked_raster;

        wait (fields == fields_at_pause + 2);
        @(negedge clk);
        if (!av_quiet || video_reads != reads_at_pause || refreshes == refresh_at_pause ||
            samples[1] != samples_at_pause || {left, right} != pcm_at_pause)
            $fatal(1, "Video or audio state advanced while paused, or refresh stopped");
        if (lines - lines_at_pause < 260 || audio_edges - audio_at_pause < 100 || audio_dac)
            $fatal(1, "Pocket video or silent stereo clock stopped during pause");

        if (interlaced) region_pending = 1;
        else pause_request = 0;
        wait (!host_paused);
        if (!host_busy) $fatal(1, "The host was released before the original raster returned");
        wait (video_step);
        if (video.raster != raster_at_pause || !pause_clients || !pause_media || !host_busy)
            $fatal(1, "Resume skipped the saved raster position or released another client too early");
        wait (!pause_clients);
        wait (!host_busy);
        wait (video_de && video_rgb == 24'h10e610);
        wait (samples[1] >= 160);
        wait (audio_dac);
        if (video_reads <= reads_at_pause)
            $fatal(1, "Renderer did not resume VRAM reads");
        $display("PASS: video burst drained, Pocket output clocks continued and video/PCM resumed (%s)",
                 interlaced ? "NTSC interlaced" : "PAL progressive");
        $finish;
    end

    initial begin
        #100000000;
        $fatal(1, "Timed out waiting for the A/V pause or resume");
    end
endmodule

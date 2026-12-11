`timescale 1ns / 1ps

`include "videotypes.svh"

module cdi_pocket_savestate_av_tb;
    bit clk, host_clk;
    always #5 clk = !clk;
    always #2 host_clk = !host_clk;

    bit reset = 1, pause_request, region_pending;
    bit cs;
    bit restore_fixture, change_pattern;
    bit snapshot_hold, snapshot_write;
    bit [8:0] snapshot_addr;
    bit [31:0] snapshot_data_in;
    wire [31:0] snapshot_data_out;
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

    function automatic [15:0] restore_test_vram(input [24:0] byte_addr);
        logic [31:0] command;
        if (byte_addr >= 25'h2000 && byte_addr < 25'h10000) begin
            // Four runs of 96 pixels. Alternate the line order between fields.
            return {5'b10000, {1'b0, (byte_addr[2:1] ^ {2{byte_addr[14]}})} + 3'd1, 8'd96};
        end
        if (byte_addr >= 25'h10000 && byte_addr < 25'h16000)
            return byte_addr[5:0] == 0 ? 16'hd800 : byte_addr[5:0] == 2 ? 16'h000a : 16'd0;

        command = 0;
        case (byte_addr[24:2])
            23'h100: command = 32'h40000800;
            23'h101: command = 32'h40000900;
            default: begin
                if (byte_addr[24:8] == 17'h8 || byte_addr[24:8] == 17'h9) begin
                    case (byte_addr[7:2])
                        0: command = 32'hc0000003; // Plane A CLUT7.
                        1: command = 32'hc1000008; // Plane A opaque.
                        2: command = 32'hdb00003f; // Weight A.
                        3: command = 32'hd800000a;
                        4: command = change_pattern ? 32'h8100f0f0 : 32'h81e03024;
                        5: command = 32'h8230dd58;
                        6: command = 32'h83a040d0;
                        7: command = 32'h84ffff20;
                        8: command = 32'h78000002; // RLE.
                        9: command = 32'h20010000; // Start of DCA.
                        10: command = byte_addr[8] ? 32'h50006000 : 32'h50002000;
                        default: ;
                    endcase
                end
            end
        endcase
        return byte_addr[1] ? command[15:0] : command[31:16];
    endfunction

    function automatic [15:0] vram_word(input [24:0] byte_addr);
        if (restore_fixture) return restore_test_vram(byte_addr);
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
        .clk, .reset, .pause_allowed(1'b1), .restore_commit(1'b0),
        .pause_clients, .cpu_quiet(pause_clients), .cdic_quiet(1'b1),
        .pause_media, .media_quiet(pause_media), .cdic_sector_quiet(1'b1),
        .pause_phase(), .phase_ready(1'b1), .phase_running(1'b1), .snapshot_phase_write(1'b0), .phase_load(),
        .pause_av, .av_quiet, .memory_busy(busy), .live_memory_request(read || write),
        .refresh_due(refresh), .snapshot_owner, .snapshot_ready, .snapshot_refresh
    );

    mcd212 video (
        .clk, .reset, .pause_request(pause_av), .pause_quiet(av_quiet), .video_step,
        .snapshot_hold, .snapshot_write, .snapshot_addr, .snapshot_data_in, .snapshot_data_out,
        .cpu_address(23'h27fff9), .cpu_din(display_mode), .cpu_dout(),
        .cpu_uds(cs), .cpu_lds(cs), .cpu_write_strobe(cs), .cpu_bus_ack(), .cs,
        .dvc_ram_cs(1'b0), .dvc_rom_cs(1'b0),
        .vidout(rgb), .hsync, .vsync, .hblank(), .vblank(), .hblank_ext(hblank), .vblank_ext(vblank),
        .vga_f1(even_field), .video_interlaced(interlaced), .video_60hz(), .startup_60hz(1'b0),
        .next_scaler_mode(scaler_slot), .vsd(), .sdram_addr(addr), .sdram_rd(read), .sdram_wr(write),
        .sdram_word(), .sdram_din(), .sdram_dout(vram_word(word_addr)), .sdram_busy(busy), .sdram_aux_busy(1'b0),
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
            .snapshot_access(1'b0), .snapshot_write(1'b0), .snapshot_addr(8'd0),
            .snapshot_data_in(32'd0), .snapshot_data_out(),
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

    task automatic write_video_mode(input bit interlace_mode);
        display_mode = interlace_mode ? 16'hf300 : 16'hc300;
        cs = 1;
        @(negedge clk);
        cs = 0;
        wait (video.mode_stable && video_de);
    endtask

    task automatic park_video;
        pause_request = 1;
        wait (snapshot_ready);
        @(negedge clk);
        snapshot_hold = 1;
    endtask

    task automatic release_video(input logic [22:0] target);
        snapshot_hold = 0;
        pause_request = 0;
        wait (video_step);
        if (video.raster != target) $fatal(1, "Renderer resumed at %h instead of saved raster %h", video.raster, target);
    endtask

    task automatic check_video_restore(input bit interlace_mode);
        localparam CORE_WORDS = 141;
        localparam PALETTE_SIZE = 256;
        localparam PIXEL_CYCLES = 4200;
        logic [31:0] regs_image[CORE_WORDS], palette_image[PALETTE_SIZE];
        logic [46:0] reference_pixels[PIXEL_CYCLES];
        int color_changes = 0;
        int refreshes_at_import;

        restore_fixture = 1;
        write_video_mode(interlace_mode);
        // Keep an ICA read pending until the pause controller asks to park.
        // Wait for a visible field first so palette and FIFO have played data.
        wait (video.video_y == (interlace_mode ? 9'd253 : 9'd301));
        extend_video_read = 1;
        wait (vblank && busy && read_addr >= 25'h400 && read_addr <= 25'h408);
        @(negedge clk);
        extend_video_read = 0;
        park_video();
        for (int i = 0; i < CORE_WORDS; i++) begin
            snapshot_addr = 9'(i);
            @(negedge clk);
            regs_image[i] = snapshot_data_out;
        end
        for (int i = 0; i < PALETTE_SIZE; i++) begin
            snapshot_addr = 9'h100 + 9'(i);
            @(negedge clk);
            palette_image[i] = snapshot_data_out;
        end
        if (palette_image[1] != 32'h00e03024 || regs_image[65][21:0] < 22'h10000 ||
            {regs_image[83], regs_image[84], regs_image[85], regs_image[86]} == 0)
            $fatal(1, "Fixture failed to populate the palette, lists or display FIFO");

        release_video(regs_image[0][22:0]);
        for (int i = 0; i < PIXEL_CYCLES; i++) begin
            do @(negedge clk); while (!video_de);
            reference_pixels[i] = {video.raster, video_rgb};
            if (i > 0 && reference_pixels[i][23:0] != reference_pixels[i - 1][23:0]) color_changes++;
        end
        if (color_changes < 5) $fatal(1, "Reference image lacked a changing pixel pattern");

        // Reset the renderer and let a different palette take effect before restoring.
        reset = 1;
        change_pattern = 1;
        repeat (8) @(negedge clk);
        reset = 0;
        write_video_mode(interlace_mode);
        wait (video.video_y == 9'd100);
        @(negedge clk);
        park_video();
        snapshot_addr = 9'h101;
        @(negedge clk);
        if (snapshot_data_out != 32'h0000f0f0)
            $fatal(1, "The test did not replace the palette before restore");
        if (video.parked_raster == regs_image[0][22:0])
            $fatal(1, "The test did not stop at a different raster before restore");
        change_pattern = 0;
        refreshes_at_import = refreshes;
        snapshot_write = 1;
        for (int i = 0; i < CORE_WORDS; i++) begin
            snapshot_addr = 9'(i);
            snapshot_data_in = regs_image[i];
            @(negedge clk);
        end
        for (int i = 0; i < PALETTE_SIZE; i++) begin
            snapshot_addr = 9'h100 + 9'(i);
            snapshot_data_in = palette_image[i];
            @(negedge clk);
        end
        snapshot_write = 0;
        for (int i = 0; i < CORE_WORDS; i++) begin
            snapshot_addr = 9'(i);
            @(negedge clk);
            if (snapshot_data_out !== regs_image[i])
                $fatal(1, "MCD212 word %0d did not restore (%h != %h)", i, snapshot_data_out, regs_image[i]);
        end
        for (int i = 0; i < PALETTE_SIZE; i++) begin
            snapshot_addr = 9'h100 + 9'(i);
            @(negedge clk);
            if (snapshot_data_out !== palette_image[i]) $fatal(1, "Palette entry %0d did not restore", i);
        end
        wait (refreshes > refreshes_at_import);
        @(negedge clk);
        release_video(regs_image[0][22:0]);
        for (int i = 0; i < PIXEL_CYCLES; i++) begin
            do @(negedge clk); while (!video_de);
            if ({video.raster, video_rgb} !== reference_pixels[i])
                $fatal(1, "MCD212 replay diverged at cycle %0d (%h != %h)", i, {video.raster, video_rgb}, reference_pixels[i]);
        end
        $display("PASS: MCD212 restored raster, palette and %0d visible cycles (%s)", PIXEL_CYCLES,
                 interlace_mode ? "NTSC interlaced" : "PAL progressive");
    endtask

    initial begin
        int reads_at_pause, fields_at_pause, lines_at_pause, samples_at_pause, audio_at_pause, refresh_at_pause;
        logic [31:0] pcm_at_pause;
        logic [22:0] raster_at_pause;
        repeat (8) @(negedge clk);
        reset = 0;
        if ($test$plusargs("VIDEO_RESTORE")) begin
            check_video_restore($test$plusargs("NTSC_INTERLACED"));
            $finish;
        end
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

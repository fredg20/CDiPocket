`timescale 1ns / 1ps

module cdi_pocket_savestate_cdic_tb;
    localparam [23:1] DMA_CONTROL = 23'h181ffc;
    reg clk = 0;
    always #5 clk = !clk;

    reg reset = 1;
    reg [23:1] address = DMA_CONTROL;
    reg [15:0] din = 0;
    reg cs = 0, write_strobe = 0;
    reg ack = 0, dtc = 0, done_in = 0;
    bit sector_tick, data_valid, sector_delivered;
    bit av_step = 1, snapshot_hold, snapshot_write;
    bit [13:0] snapshot_addr;
    bit [31:0] snapshot_data_in;
    wire [31:0] snapshot_data_out;
    bit drive_samples, load_sample_phase, cdda_case;
    bit [4:0] sample_phase, saved_phase;
    wire sample_tick37 = drive_samples && sample_phase == 0;
    wire signed [15:0] audio_left, audio_right;
    logic [15:0] sector_data;
    wire [15:0] dout;
    wire bus_ack, req, rdy, dma_quiet, command_quiet, sector_quiet, seek_valid;
    wire fail_not_enough_words, fail_too_much_data;

    always @(posedge clk) begin
        if (reset) sample_phase <= 0;
        else if (load_sample_phase) sample_phase <= saved_phase;
        else if (av_step) sample_phase <= sample_phase == 5'd23 ? 0 : sample_phase + 1'b1;
    end

    cdic dut (
        .clk, .reset, .av_step, .address, .din, .dout, .uds(cs), .lds(cs), .write_strobe, .cs,
        .snapshot_hold, .snapshot_write, .snapshot_addr, .snapshot_data_in, .snapshot_data_out,
        .bus_ack, .intreq(), .intack(1'b0), .req, .ack, .rdy, .dtc,
        .done_in, .done_out(), .dma_quiet, .command_quiet, .sector_quiet,
        .cd_seek_lba(), .cd_seek_lba_valid(seek_valid), .cd_data(sector_data), .cd_data_valid(data_valid),
        .cd_sector_tick(sector_tick), .cd_sector_delivered(sector_delivered), .cd_stop_sector_delivery(),
        .audio_left, .audio_right, .sample_tick37, .sample_tick44(cdda_case && sample_tick37),
        .fail_not_enough_words, .fail_too_much_data
    );

    task automatic write_register(input [23:1] register_address, input [15:0] value);
        address = register_address;
        cs = 1;
        write_strobe = 1;
        din = value;
        @(negedge clk);
        if (!bus_ack) $fatal(1, "CDIC write was not acknowledged");
        @(negedge clk);
        cs = 0;
        write_strobe = 0;
    endtask

    task automatic dma_word(input [15:0] data, input bit last_word);
        if (!req || !rdy || dma_quiet)
            $fatal(1, "CDIC not ready to complete a granted DMA word");
        din = data;
        dtc = 1;
        done_in = last_word;
        @(negedge clk);
        dtc = 0;
        done_in = 0;
        if (req == last_word || dma_quiet)
            $fatal(1, "CDIC became quiet before the DMA grant was released");
    endtask

    task automatic check_read(input [23:1] register_address, input [15:0] expected);
        address = register_address;
        cs = 1;
        @(negedge clk);
        if (!bus_ack || dout != expected)
            $fatal(1, "CDIC read at %h returned %h, expected %h", address, dout, expected);
        cs = 0;
        @(negedge clk);
    endtask

    localparam RAM_WORDS = 8192;
    localparam REGISTER_WORDS = 13;
    localparam AUDIO_WORDS = 194;
    localparam STATE_WORDS = RAM_WORDS + REGISTER_WORDS + AUDIO_WORDS;
    localparam REPLAY_CYCLES = 5200;

    function automatic [13:0] state_address(input int index);
        if (index < RAM_WORDS + REGISTER_WORDS) return 14'(index);
        return 14'h2100 + 14'(index - RAM_WORDS - REGISTER_WORDS);
    endfunction

    function automatic [15:0] fixture_audio_word(input int position);
        if (position == 5) return 16'h0001;  // Stereo XA, 37.8 kHz, 4-bit samples.
        if (position < 6) return 0;
        if (((position - 6) % 64) < 8) return 16'h2424;  // Nonzero filter and gain.
        return 16'(position * 16'h0547) ^ 16'h1324;
    endfunction

    typedef struct packed {
        logic signed [15:0] left, right;
        logic irq, pcm_active, read_audio;
        logic [12:0] audio_address;
        logic [15:0] dbuf, xbuf;
    } replay_sample;
    wire [12:0] replay_audio_addr = dut.mem_cd_audio_rd ? dut.mem_cd_audio_addr : 13'd0;
    replay_sample observation;
    assign observation = {audio_left, audio_right, dut.intreq, dut.audio_playback_active, dut.mem_cd_audio_rd,
                          replay_audio_addr, dut.data_buffer_register, dut.x_buffer_register};
    replay_sample reference[REPLAY_CYCLES];

    task automatic replay(input bit compare_restore);
        localparam SECTOR_BEGIN = 42;
        localparam SECTOR_WORDS = 1284;
        localparam SECTOR_END = SECTOR_BEGIN + 2 * SECTOR_WORDS;
        logic [31:0] last_audio = 0;
        int stereo_changes = 0;
        snapshot_hold = 0;
        av_step = 1;
        for (int cycle = 0; cycle < REPLAY_CYCLES; cycle++) begin
            int sector_index;
            sector_index = (cycle - SECTOR_BEGIN) / 2;
            // Acknowledge the published sector, then deliver the next one
            // while the XA decoder continues sharing the CDIC RAM.
            address = 23'h181ffb;
            cs = cycle == 8;
            sector_tick = cycle == SECTOR_BEGIN - 2 || cycle == SECTOR_END + 8;
            data_valid = cycle >= SECTOR_BEGIN && cycle < SECTOR_END && !cycle[0];
            sector_delivered = cycle == SECTOR_END;
            case (sector_index)
                6: sector_data = 16'h1a2b;
                7: sector_data = 16'h3c01;
                default: sector_data = 16'(sector_index * 13);
            endcase
            @(negedge clk);
            if (compare_restore) begin
                if (observation !== reference[cycle])
                    $fatal(1, "CDIC replay diverged at cycle %0d (%h != %h)", cycle, observation, reference[cycle]);
            end else reference[cycle] = observation;
            if (audio_left != audio_right && {audio_left, audio_right} != last_audio) stereo_changes++;
            last_audio = {audio_left, audio_right};
        end
        if (!sector_quiet || !dut.intreq || fail_not_enough_words || fail_too_much_data || stereo_changes < 30)
            $fatal(1, "Replay missed the next sector or stereo audio (%0d changes)", stereo_changes);
        check_read(cdda_case ? 23'h180f06 : 23'h180000, 16'h1a2b);
        check_read(cdda_case ? 23'h180f07 : 23'h180001, 16'h3c01);
    endtask

    task automatic publish_cdda;
        write_register(23'h181e00, 16'h0028);
        write_register(23'h181fff, 16'hc000);
        repeat (3) @(negedge clk);
        sector_tick = 1;
        @(negedge clk);
        sector_tick = 0;
        for (int i = 0; i < 1284; i++) begin
            sector_data = 16'(i * 991) ^ 16'h5a31;
            data_valid = 1;
            @(negedge clk);
            data_valid = 0;
            @(negedge clk);
        end
        sector_delivered = 1;
        @(negedge clk);
        sector_delivered = 0;
        sector_tick = 1;
        @(negedge clk);
        sector_tick = 0;
        check_read(23'h180a06, 16'(6 * 991) ^ 16'h5a31);
    endtask

    task automatic check_audio_restore;
        logic [31:0] image[STATE_WORDS];
        int audio_probe;
        logic [15:0] expected_word;
        if (cdda_case) begin
            publish_cdda();
            audio_probe = 'h0a06;
            expected_word = 16'(6 * 991) ^ 16'h5a31;
        end else begin
            // Boot an XA audio map with enough groups for both replays.
            for (int word_index = 0; word_index < 390; word_index++)
                write_register(23'h181400 + 23'(word_index), fixture_audio_word(word_index));
            audio_probe = 'h1405;
            expected_word = 16'd1;
        end
        drive_samples = 1;
        write_register(23'h181ffd, 16'h2800);
        do @(negedge clk); while (audio_left == 0 || audio_right == 0 ||
                                  !dut.adpcm.decoder.mem_ack_q || dut.mem_cd_audio_rd ||
                                  dut.adpcm.decoder.decoder_state != (cdda_case ? 4'd13 : 4'd5));
        if (!dut.intreq || !dma_quiet || !command_quiet || !sector_quiet)
            $fatal(1, "Fixture did not park at an acknowledged audio read with a published CD sector");
        av_step = 0;
        snapshot_hold = 1;
        saved_phase = sample_phase;
        for (int i = 0; i < STATE_WORDS; i++) begin
            snapshot_addr = state_address(i);
            @(negedge clk);
            image[i] = snapshot_data_out;
        end
        if (image[audio_probe] != {16'd0, expected_word} || image['h0500] != 32'h1234 ||
            image[RAM_WORDS + REGISTER_WORDS + 96][18:12] == 0 ||
            image[RAM_WORDS + REGISTER_WORDS + 192][18:12] == 0)
            $fatal(1, "Captured image missed a data sector, the audio buffer or queued stereo samples");
        replay(0);

        reset = 1;
        repeat (4) @(negedge clk);
        reset = 0;
        if (cdda_case) begin
            write_register(23'h181e00, 16'h0029);
            write_register(23'h181fff, 16'hc000);
            repeat (3) @(negedge clk);
        end
        av_step = 0;
        snapshot_hold = 1;
        snapshot_write = 1;
        // Overwrite even the RAM outside the CPU register window before
        // import, so retained simulator contents cannot pass the restore test.
        for (int i = 0; i < RAM_WORDS; i++) begin
            snapshot_addr = state_address(i);
            snapshot_data_in = ~image[i];
            @(negedge clk);
        end
        snapshot_write = 0;
        snapshot_addr = 14'(audio_probe);
        @(negedge clk);
        if (snapshot_data_out == image[audio_probe]) $fatal(1, "The CDIC RAM was not changed before restore");

        snapshot_write = 1;
        for (int i = 0; i < STATE_WORDS; i++) begin
            snapshot_addr = state_address(i);
            snapshot_data_in = image[i];
            @(negedge clk);
        end
        snapshot_write = 0;
        load_sample_phase = 1;
        @(negedge clk);
        load_sample_phase = 0;
        for (int i = 0; i < STATE_WORDS; i++) begin
            snapshot_addr = state_address(i);
            @(negedge clk);
            if (snapshot_data_out !== image[i])
                $fatal(1, "CDIC word %h did not restore (%h != %h)", snapshot_addr, snapshot_data_out, image[i]);
        end
        replay(1);
        $display("PASS: CDIC RAM, %s stereo and next sector matched through %0d cycles after restore",
                 cdda_case ? "CD-DA" : "XA", REPLAY_CYCLES);
    endtask

    initial begin
        repeat (3) @(negedge clk);
        reset = 0;
        if (!dma_quiet)
            $fatal(1, "Idle CDIC did not acknowledge drain");

        // Arm the DMA via the ordinary CPU register interface.
        write_register(DMA_CONTROL, 16'h8040);
        repeat (3) begin
            @(negedge clk);
            if (!req || dma_quiet)
                $fatal(1, "CDIC reported quiet while waiting for a DMA grant");
        end

        ack = 1;
        @(negedge clk);
        dma_word(16'h1357, 0);
        repeat (3) @(negedge clk);
        dma_word(16'h2468, 1);

        repeat (3) @(negedge clk);
        if (dma_quiet || req)
            $fatal(1, "CDIC reported quiet while the DMA arbiter still owned the bus");
        ack = 0;
        @(negedge clk);
        if (!dma_quiet)
            $fatal(1, "CDIC did not acknowledge drain after DMA completion");

        check_read(DMA_CONTROL, 16'h0044);
        check_read(23'h180020, 16'h1357);
        check_read(23'h180021, 16'h2468);
        $display("PASS: CDIC DMA drains both words before the idle acknowledgement");

        // The CPU writes READ MODE 1 and arms DBUF. The command and seek pulse drain in order.
        write_register(23'h181e00, 16'h0029);
        write_register(23'h181fff, 16'hc000);
        if (command_quiet) $fatal(1, "CDIC reported quiet with a pending disc command");
        @(negedge clk);
        if (command_quiet || !seek_valid) $fatal(1, "CDIC lost the final seek command during drain");
        @(negedge clk);
        if (!command_quiet) $fatal(1, "CDIC did not acknowledge the dispatched command");

        sector_tick = 1;
        @(negedge clk);
        sector_tick = 0;
        for (int word_index = 0; word_index < 1284; word_index++) begin
            case (word_index)
                6: sector_data = 16'h1234;
                7: sector_data = 16'h5601;
                8: sector_data = 16'h789a;
                default: sector_data = 0;
            endcase
            data_valid = 1;
            @(negedge clk);
            if (sector_quiet) $fatal(1, "Pause acknowledged during a sector write");
            data_valid = 0;
            @(negedge clk);
        end
        sector_delivered = 1;
        @(negedge clk);
        sector_delivered = 0;
        repeat (5) begin
            @(negedge clk);
            if (sector_quiet || dut.intreq)
                $fatal(1, "CDIC reported the sector before the buffer publication tick");
        end
        sector_tick = 1;
        @(negedge clk);
        sector_tick = 0;
        if (!sector_quiet || !dut.intreq || fail_not_enough_words || fail_too_much_data)
            $fatal(1, "CDIC did not publish the complete sector before reporting quiet");
        check_read(23'h180500, 16'h1234);
        check_read(23'h180501, 16'h5601);
        check_read(23'h180502, 16'h789a);
        $display("PASS: CDIC dispatches the final command and publishes the complete sector before capture");
        cdda_case = $test$plusargs("CDDA_RESTORE");
        if (cdda_case || $test$plusargs("AUDIO_RESTORE")) check_audio_restore();
        else check_read(23'h181ffb, 16'h8000);
        $finish;
    end

    initial #3000000 $fatal(1, "CDIC snapshot test timed out");
endmodule

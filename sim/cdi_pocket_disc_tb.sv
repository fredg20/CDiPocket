`timescale 1ns / 1ps

module cdi_pocket_disc_tb;
    localparam SECTOR_BYTES = 2352;
    localparam DISC_SECTORS = 10;
    localparam BUFFER_ADDR = 32'h12000000;
    localparam PACKED_BYTES = 2376;
    localparam HEADER_BYTES = 4096;
    localparam PACKED_SIZE = 29248;
    localparam PVD_SECTORS = 20;
    localparam PVD_IMAGE_SIZE = 52768;
    localparam PVD_OFFSET = HEADER_BYTES + 16 * PACKED_BYTES;
    localparam NATIVE_PVD = 5, BRIDGE_PVD = 6, UNKNOWN_PVD = 7;
    localparam EMPTY_APPLICATION = 8, SHORT_PVD = 9, FORM2_PVD = 10;
    reg host_clk = 0, clk = 0;
    always #7 host_clk = !host_clk;
    always #17 clk = !clk;

    reg slots_complete = 0, slot_update = 0, host_ready = 0;
    reg slot_request_write = 0;
    reg [15:0] slot_id = 0;
    wire slot_write_ok;
    reg [15:0] slot_update_id = 2, expected_media_slot = 2;
    reg [31:0] slot_update_size = 0;
    reg bridge_rd = 0, bridge_wr = 0;
    reg [31:0] bridge_addr = 0, bridge_data = 0;
    wire target_read, target_getfile, target_openfile, path_selected;
    wire [15:0] target_slot;
    wire [31:0] path_rd_data;
    wire [31:0] target_offset, target_length;
    reg target_done = 1;
    reg [2:0] target_error = 0;
    wire [2:0] disc_error;
    reg run = 0, reinsert_playable_disc = 0, sector_tick = 0, seek = 0, stop = 0;
    reg pause_request = 0;
    reg media_selection_pending = 0;
    reg [31:0] seek_lba = 0;
    wire mount, mounted, audio_disc, cd_data_valid, delivered;
    wire pause_quiet;
    wire initial_media_ready, startup_disc_playable, playable_disc_loaded;
    wire disc_prefers_ntsc, disc_region_valid;
    wire [15:0] cd_data;
    cdi_pocket_disc #(.MOUNT_DELAY(0)) dut (.*);

    integer media_version = 0;
    integer requests = 0;
    integer path_requests = 0;
    integer open_requests = 0;
    integer pvd_requests = 0;
    string filename;
    string cue_text, expected_bin_path;
    reg [2:0] filename_error = 0;
    reg [2:0] open_error = 0;
    reg [31:0] opened_bin_size = DISC_SECTORS * SECTOR_BYTES;
    reg short_transfer = 0;
    reg host_busy = 0;
    function automatic [31:0] file_word(input integer byte_offset, input integer version);
        file_word = 32'ha7532c9d ^ (byte_offset * 31) ^ (version << 24);
    endfunction

    function automatic [7:0] bcd(input integer value);
        bcd = (value / 10 << 4) | (value % 10);
    endfunction

    function automatic [79:0] toc_payload(input integer frame, input integer version);
        reg [7:0] relative_frame;
        relative_frame = bcd(frame);
        case (frame / 3)
            0: toc_payload = {version == 3 ? 8'h01 : 8'h41, 16'h0001, 16'd0, relative_frame, 8'd0, 24'h000200};
            1: toc_payload = {24'h010002, 16'd0, relative_frame, 8'd0,
                              version >= NATIVE_PVD ? 24'h000218 : 24'h000204};
            2: toc_payload = {24'h0100a0, 16'd0, relative_frame, 8'd0, version == 3 ? 24'h010000 : 24'h012000};
            3: toc_payload = {24'h0100a1, 16'd0, relative_frame, 8'd0, 24'h020000};
            default: toc_payload = {24'h0100a2, 16'd0, relative_frame, 8'd0,
                                    version >= NATIVE_PVD ? 24'h000220 : 24'h000210};
        endcase
    endfunction

    function automatic [79:0] sector_payload(input integer sector, input integer version);
        reg [7:0] relative_frame, absolute_frame;
        relative_frame = bcd(sector < 3 ? sector : (sector == 3 ? 1 : sector - 4));
        absolute_frame = bcd(sector);
        sector_payload = {
            (version == 3 || sector >= 3) ? 8'h01 : 8'h41,
            sector < 3 ? 8'd1 : 8'd2, sector == 3 ? 8'd0 : 8'd1,
            16'd0, relative_frame, 8'd0, 16'h0002, absolute_frame
        };
    endfunction

    function automatic [95:0] full_q(input [79:0] payload);
        reg [15:0] crc;
        crc = 0;
        for (integer bit_index = 79; bit_index >= 0; bit_index = bit_index - 1)
            crc = (crc << 1) ^ ((crc[15] ^ payload[bit_index]) ? 16'h1021 : 16'd0);
        full_q = {payload, ~crc};
    endfunction

    function automatic [31:0] pvd_word(input integer offset, input integer version);
        case (offset)
            12: pvd_word = 32'h00021602;
            16, 20: pvd_word = version == FORM2_PVD ? 32'h00002800 : 32'h00000800;
            24: pvd_word = version == NATIVE_PVD ? 32'h0143442D : 32'h01434430;
            28: pvd_word = version == NATIVE_PVD ? 32'h49200100 : 32'h30310100;
            32: pvd_word = version == UNKNOWN_PVD ? "ISO " : "CD-R";
            36: pvd_word = version == UNKNOWN_PVD ? "9660" : "TOS ";
            40: pvd_word = version == NATIVE_PVD ? "    " : "CD-B";
            44: pvd_word = version == NATIVE_PVD ? "    " : "RIDG";
            48: pvd_word = version == NATIVE_PVD ? "    " : "E   ";
            596: pvd_word = version == EMPTY_APPLICATION ? "    " : "  CD";
            600: pvd_word = "I/AP";
            default: pvd_word = 0;
        endcase
    endfunction

    function automatic [31:0] packed_word(input integer position, input integer version);
        integer frame, offset, sector;
        reg [95:0] q;
        if (position < HEADER_BYTES) begin
            case (position)
                0: packed_word = version == 4 ? 32'h42414421 : 32'h43444931;
                4: packed_word = version >= NATIVE_PVD ? PVD_SECTORS : DISC_SECTORS;
                8: packed_word = 15;
                12: packed_word = version == 3 ? 1 : 0;
                default: begin
                    frame = (position - 16) / 12;
                    offset = (position - 16) % 12;
                    q = full_q(toc_payload(frame, version));
                    packed_word = frame < 15 ? q[95-offset*8 -: 32] : 32'd0;
                end
            endcase
        end else begin
            sector = (position - HEADER_BYTES) / PACKED_BYTES;
            offset = (position - HEADER_BYTES) % PACKED_BYTES;
            if (sector == 16 && offset < SECTOR_BYTES && version >= NATIVE_PVD) begin
                packed_word = pvd_word(offset, version);
            end else if (offset < SECTOR_BYTES) begin
                packed_word = file_word(sector * SECTOR_BYTES + offset, version);
            end else begin
                offset = (offset - SECTOR_BYTES) / 2;
                q = full_q(sector_payload(sector, version));
                packed_word = {8'd0, q[95-offset*8 -: 8], 8'd0, q[87-offset*8 -: 8]};
            end
        end
    endfunction

    task automatic bridge_write(input [31:0] addr, input [31:0] data);
        @(negedge host_clk);
        bridge_addr = addr;
        bridge_data = data;
        bridge_wr = 1;
        @(negedge host_clk);
        bridge_wr = 0;
    endtask

    // APF receives the buffered response first, then strobes the address
    // to fetch the following response. The first transfer primes the bus.
    task automatic bridge_read_path(input [31:0] addr, output reg [31:0] data);
        @(negedge host_clk);
        bridge_addr = addr;
        repeat (3) @(negedge host_clk);
        if (!path_selected)
            $fatal(1, "Open File read the wrong bridge region");
        data = path_rd_data;
        bridge_rd = 1;
        @(negedge host_clk);
        bridge_rd = 0;
    endtask

    // Emulate APF's delayed command acceptance and sticky completion.
    always @(posedge target_read) begin : apf
        integer offset, length, written, version, packed_sectors, sectors_remaining;
        string text_data;
        reg [31:0] word_data;
        bit cue_read, pvd_read;
        host_busy = 1;
        offset = target_offset;
        length = target_length;
        version = media_version;
        text_data = cue_text;
        if (target_slot != 4 && target_slot != expected_media_slot)
            $fatal(1, "Data read used slot %0d instead of %0d", target_slot, expected_media_slot);
        cue_read = target_slot == expected_media_slot && text_data.len() != 0;
        pvd_read = version >= NATIVE_PVD && offset == PVD_OFFSET && length == 600;
        if (pvd_read)
            pvd_requests = pvd_requests + 1;
        if (!cue_read)
            requests = requests + 1;
        if (cue_read && (length % 4 != 0 || offset + length > text_data.len()))
            $fatal(1, "Incorrect CUE read, offset %0d length %0d", offset, length);
        if (!cue_read && version < 2 && target_slot == expected_media_slot && (offset != 0 || length != HEADER_BYTES))
            $fatal(1, "A raw image in the disc slot was read beyond its candidate CDIP header");
        if (!cue_read && version < 2 && target_slot == 4 && (offset % (4 * SECTOR_BYTES) != 0 ||
            length != (offset < 8 * SECTOR_BYTES ? 4 : 2) * SECTOR_BYTES ||
            offset + length > DISC_SECTORS * SECTOR_BYTES))
            $fatal(1, "Incorrect APF read, offset %0d length %0d", offset, length);
        packed_sectors = version >= NATIVE_PVD ? PVD_SECTORS : DISC_SECTORS;
        sectors_remaining = packed_sectors - (offset - HEADER_BYTES) / PACKED_BYTES;
        if (!cue_read && !pvd_read && version >= 2 && (offset == 0 ? length != HEADER_BYTES :
            offset < HEADER_BYTES || (offset - HEADER_BYTES) % (4 * PACKED_BYTES) != 0 ||
            length != (sectors_remaining >= 4 ? 4 : sectors_remaining) * PACKED_BYTES ||
            offset + length > HEADER_BYTES + packed_sectors * PACKED_BYTES))
            $fatal(1, "Incorrect packed APF read, offset %0d length %0d", offset, length);
        repeat (10) @(negedge host_clk);
        target_done = 0;
        written = (short_transfer || (pvd_read && version == SHORT_PVD)) ? length - 4 : length;
        short_transfer = 0;
        for (integer i = 0; i < written; i = i + 4) begin
            if (cue_read) begin
                for (integer b = 0; b < 4; b = b + 1)
                    word_data[31-b*8 -: 8] = text_data[offset+i+b];
            end else begin
                word_data = version < 2 ? file_word(offset + i, version) : packed_word(offset + i, version);
            end
            bridge_write(BUFFER_ADDR + i, word_data);
        end
        repeat (4) @(negedge host_clk);
        target_error = 0;
        target_done = 1;
        host_busy = 0;
    end

    always @(posedge target_getfile) begin : apf_filename
        string path;
        reg [2:0] result;
        reg [31:0] word_data;
        integer offset;
        if (host_busy)
            $fatal(1, "Get Filename overlapped a sector read");
        if (target_slot != expected_media_slot || !host_ready)
            $fatal(1, "Get Filename used the wrong slot or ran during APF reset");
        path_requests = path_requests + 1;
        path = filename;
        result = filename_error;
        repeat (10) @(negedge host_clk);
        target_done = 0;
        if (result == 0) begin
            for (offset = 0; offset < path.len() && offset < 256; offset = offset + 4) begin
                for (integer b = 0; b < 4; b = b + 1)
                    word_data[31-b*8 -: 8] = path[offset+b];
                bridge_write(32'h15000000 + offset, word_data);
            end
            if (offset == path.len() && offset < 256)
                bridge_write(32'h15000000 + offset, 32'd0);
        end
        repeat (4) @(negedge host_clk);
        target_error = result;
        target_done = 1;
    end

    always @(posedge target_openfile) begin : apf_open
        reg [31:0] value;
        string expected_path;
        reg [2:0] result;
        reg [31:0] size;
        if (target_slot != 4)
            $fatal(1, "Open File overwrote the selected CUE");
        open_requests = open_requests + 1;
        expected_path = expected_bin_path;
        result = open_error;
        size = opened_bin_size;
        repeat (10) @(negedge host_clk);
        target_done = 0;
        bridge_read_path(32'h15000000, value);
        for (integer i = 0; i < 256; i = i + 4) begin
            bridge_read_path(32'h15000004 + i, value);
            for (integer b = 0; b < 4 && i+b <= expected_path.len(); b = b + 1)
                if (value[31-b*8 -: 8] !== expected_path[i+b])
                    $fatal(1, "Open File path mismatch at byte %0d, received %h", i+b, value);
        end
        for (integer i = 256; i <= 260; i = i + 4) begin
            bridge_read_path(32'h15000004 + i, value);
            if (value !== 32'd0)
                $fatal(1, "Open File passed nonzero flags or size");
        end
        target_error = result;
        target_done = 1;
        if (result == 0) begin
            repeat (8) @(negedge host_clk);
            bridge_write(32'hf8002080, 32'd4);
            bridge_write(32'hf8002084, size);
        end
    end

    task automatic tick;
        @(negedge clk);
        sector_tick = 1;
        @(negedge clk);
        sector_tick = 0;
    endtask

    task automatic jump(input [31:0] lba);
        @(negedge clk);
        seek_lba = lba;
        seek = 1;
        @(negedge clk);
        seek = 0;
    endtask

    task automatic reload(input [31:0] size);
        @(negedge host_clk);
        expected_media_slot = slot_update_id;
        slot_update_size = size;
        slot_update = 1;
        @(negedge host_clk);
        slot_update = 0;
    endtask

    integer words = 0, frames = 0;
    reg [15:0] received [0:1283];
    always @(negedge clk) begin
        if (cd_data_valid) begin
            if (words >= 1284)
                $fatal(1, "More than 1284 words in a frame");
            received[words] = cd_data;
            words = words + 1;
        end
        if (delivered) begin
            if (words != 1284)
                $fatal(1, "Frame had %0d words", words);
            words = 0;
            frames = frames + 1;
        end
    end

    task automatic verify_frame(input integer file_sector, input integer version,
                                input [79:0] expected_q);
        reg [15:0] expected, crc;
        reg [31:0] dword;
        for (integer i = 0; i < 1176; i = i + 1) begin
            dword = file_word(file_sector * SECTOR_BYTES + (i / 2) * 4, version);
            expected = file_sector < 0 ? 16'd0 : (i % 2 == 0 ? dword[31:16] : dword[15:0]);
            if (received[i] !== expected)
                $fatal(1, "Sector %0d word %0d read %h, wanted %h", file_sector, i, received[i], expected);
        end
        for (integer i = 0; i < 10; i = i + 1)
            if (received[1176 + i] !== {8'd0, expected_q[(9-i)*8 +: 8]})
                $fatal(1, "Incorrect Q byte %0d for sector %0d", i, file_sector);
        // A complemented CRC over a valid Q frame leaves residue 1d0f.
        crc = 0;
        for (integer i = 1176; i < 1188; i = i + 1)
            for (integer j = 7; j >= 0; j = j - 1)
                crc = (crc << 1) ^ ((crc[15] ^ received[i][j]) ? 16'h1021 : 16'd0);
        if (crc != 16'h1d0f)
            $fatal(1, "Invalid subchannel CRC");
        for (integer i = 1188; i < 1284; i = i + 1)
            if (received[i] !== 0)
                $fatal(1, "Nonzero R-W word");
    endtask

    task automatic check_frame(input integer file_sector, input integer version,
                               input [79:0] expected_q);
        integer start_frames;
        start_frames = frames;
        if (dut.cue_disc)
            wait (dut.track_ready);
        tick();
        wait (frames == start_frames + 1);
        verify_frame(file_sector, version, expected_q);
    endtask

    task automatic check_pause;
        integer saved_requests, saved_frames;
        // This seek needs a fresh cache group. Stop prefetch once that read is underway.
        jump(152);
        wait (host_busy);
        @(negedge clk);
        pause_request = 1;
        saved_requests = requests;
        saved_frames = frames;
        tick();
        if (pause_quiet || !host_busy)
            $fatal(1, "Cache acknowledged pause before the host completed the read");
        wait (pause_quiet);
        repeat (3) tick();
        if (host_busy || requests != saved_requests || frames != saved_frames || words != 0)
            $fatal(1, "Pause did not retain the completed fill or allowed additional disc work");

        // Resume and pause again during transmission of that exact sector.
        pause_request = 0;
        tick();
        wait (words == 64);
        @(negedge clk);
        pause_request = 1;
        tick();
        if (pause_quiet || frames != saved_frames)
            $fatal(1, "Pause acknowledged before the sector was delivered");
        wait (pause_quiet);
        if (frames != saved_frames + 1 || words != 0)
            $fatal(1, "The in-flight sector was not delivered exactly once");
        verify_frame(2, 1, 80'h41010100000200000202);
        saved_requests = requests;
        repeat (3) tick();
        if (!pause_quiet || requests != saved_requests || frames != saved_frames + 1 || words != 0)
            $fatal(1, "Disc work restarted while still paused");

        pause_request = 0;
        check_frame(3, 1, 80'h41010100000300000203);
        $display("PASS: in-flight host read and sector delivery drain before disc pause");
    endtask

    task automatic cache_idle;
        repeat (25000) @(negedge clk);
        if (host_busy)
            $fatal(1, "APF transfer still in progress");
    endtask

    task automatic check_auto_mount(input bit ntsc);
        repeat (2000) @(negedge clk);
        if (mounted || !disc_region_valid || disc_prefers_ntsc !== ntsc)
            $fatal(1, "Region did not resolve to %0d before mounting %s", ntsc, filename);
        tick();
        if (!mounted || !mount)
            $fatal(1, "Auto region disc did not mount");
    endtask

    task automatic restart_player(input bit playable_expected);
        @(negedge clk);
        if (playable_disc_loaded != playable_expected)
            $fatal(1, "Unexpected disc status before player restart");
        run = 0;
        reinsert_playable_disc = 1;
        @(negedge clk);
        reinsert_playable_disc = 0;
        repeat (8) @(negedge clk);
        if (mounted != playable_expected || mount || (playable_expected && !startup_disc_playable))
            $fatal(1, "Unexpected tray state while the player is stopped");
        run = 1;
        if (!playable_expected)
            tick();
        @(negedge clk);
        if (!mounted || (playable_expected && mount))
            $fatal(1, "Unexpected tray state at player restart");
    endtask

    initial begin
        #250000000;
        $fatal(1, "Timed out");
    end

    initial begin
        bit boot_from_cue, boot_from_cdip, boot_from_iso, boot_from_pvd, boot_playable, boot_mixed;
        bit boot_missing;
        integer pvd_version;
        reg [31:0] boot_size;
        string track_filename, track_mode;
        boot_from_iso = $test$plusargs("STARTUP_ISO");
        boot_mixed = $test$plusargs("STARTUP_MIXED_CUE");
        boot_missing = $test$plusargs("STARTUP_MISSING_CUE");
        boot_from_cue = boot_from_iso || boot_mixed || boot_missing || $test$plusargs("STARTUP_CUE");
        boot_from_cdip = $test$plusargs("STARTUP_CDIP");
        boot_from_pvd = $value$plusargs("STARTUP_PVD=%d", pvd_version);
        boot_playable = (boot_from_cue && !boot_missing) ||
                        (boot_from_pvd && (pvd_version == NATIVE_PVD || pvd_version == BRIDGE_PVD));
        boot_size = 0;
        // Pocket asks permission for the selected disc before publishing its
        // size at boot, even though the slot's file is loaded on demand.
        @(negedge host_clk);
        slot_request_write = 1;
        slot_id = 2;
        @(negedge host_clk);
        if (!slot_write_ok)
            $fatal(1, "Startup disc's deferred slot write was rejected");
        slot_id = 1;
        @(negedge host_clk);
        if (slot_write_ok)
            $fatal(1, "Disc accepted a write for another slot");
        slot_request_write = 0;

        // Initial discovery uses the ID table and works at any table index.
        if (boot_from_cue) begin
            filename = "/Assets/cdi/common/Startup (USA).cue";
            track_filename = boot_from_iso ? "Startup2 [!].iso" : "Startup.bin";
            track_mode = boot_from_iso ? "MODE2/2352" : "CDI/2352";
            expected_bin_path = {"/Assets/cdi/common/", track_filename};
            cue_text = {"FILE \"", track_filename, "\" BINARY\r\n",
                        "  TRACK 01 ", track_mode, "\r\n    INDEX 01 00:00:00\r\n"};
            if (boot_from_iso)
                cue_text = {"CATALOG 0000000000000\r\n", cue_text};
            if (boot_mixed)
                cue_text = {"FILE \"Startup.bin\" BINARY\n",
                    "TRACK 01 MODE2/2352\nFLAGS DCP\nINDEX 01 00:00:00\n",
                    "TRACK 02 MODE2/2352\nFLAGS DCP\nINDEX 00 00:00:02\nINDEX 01 00:00:03\n",
                    "TRACK 03 AUDIO\nINDEX 00 00:00:05\nINDEX 01 00:00:06\n",
                    "TRACK 04 AUDIO\nPREGAP 00:00:02\nINDEX 01 00:00:08"};
            boot_size = cue_text.len();
            if (boot_missing)
                open_error = 3;
        end else if (boot_from_cdip) begin
            filename = "/Assets/cdi/common/Startup Audio (USA).cdip";
            media_version = 3;
            boot_size = PACKED_SIZE;
        end else if (boot_from_pvd) begin
            filename = "/Assets/cdi/common/Startup (USA).cdip";
            media_version = pvd_version;
            boot_size = PVD_IMAGE_SIZE;
        end
        bridge_write(32'hf8002030, 32'd2);
        bridge_write(32'hf8002034, boot_size);
        @(negedge host_clk);
        slots_complete = 1;
        if (boot_from_cue) begin
            // A stale notification while APF is still in reset must not
            // consume the first media publication.
            @(negedge clk);
            force dut.media_changed = 1'b1;
            repeat (3) @(negedge clk);
            release dut.media_changed;
        end
        repeat (100) @(negedge clk);
        if (initial_media_ready || mounted || requests != 0 || path_requests != 0)
            $fatal(1, "Disc mounted while in reset");
        host_ready = 1;
        wait (initial_media_ready);
        @(negedge clk);
        if (startup_disc_playable != boot_playable || mounted != boot_playable || mount)
            $fatal(1, "Initial media identification failed before player release");
        run = 1;
        if (boot_missing) begin
            if (open_requests != 1 || disc_error != 1)
                $fatal(1, "Startup CUE did not report its missing file");
            open_error = 0;
            reload(cue_text.len());
            check_auto_mount(1);
            if (open_requests != 2 || disc_error != 0)
                $fatal(1, "A valid CUE did not recover after startup with a missing BIN");
            $display("PASS: startup with missing BIN and recovery through disc replacement");
            $finish;
        end
        if (disc_error != (boot_from_pvd && pvd_version == SHORT_PVD ? 4 : 0))
            $fatal(1, "Unexpected disc status at startup");
        if (boot_from_cue) begin
            @(negedge clk);
            if (!mounted || mount || !disc_prefers_ntsc || open_requests != 1)
                $fatal(1, "Boot CUE was not available at player startup");
            restart_player(1);
            if (boot_mixed) begin
                jump(32'hffff0000);
                for (integer i = 0; i < 21; i = i + 1) begin
                    case (i / 3)
                        0: check_frame(-1, 0, {24'h610001, 16'd0, bcd(i), 8'd0, 24'h000200});
                        1: check_frame(-1, 0, {24'h610002, 16'd0, bcd(i), 8'd0, 24'h000203});
                        2: check_frame(-1, 0, {24'h010003, 16'd0, bcd(i), 8'd0, 24'h000206});
                        3: check_frame(-1, 0, {24'h010004, 16'd0, bcd(i), 8'd0, 24'h000210});
                        4: check_frame(-1, 0, {24'h0100a0, 16'd0, bcd(i), 8'd0, 24'h012000});
                        5: check_frame(-1, 0, {24'h0100a1, 16'd0, bcd(i), 8'd0, 24'h040000});
                        6: check_frame(-1, 0, {24'h0100a2, 16'd0, bcd(i), 8'd0, 24'h000212});
                        default: $fatal(1, "Unexpected TOC point");
                    endcase
                end
                jump(152);
                cache_idle();
                check_frame(2, 0, 80'h61020000000100000202);
                jump(155);
                cache_idle();
                check_frame(5, 0, 80'h01030000000100000205);
                jump(158);
                check_frame(-1, 0, 80'h01040000000200000208);
                check_frame(-1, 0, 80'h01040000000100000209);
                cache_idle();
                check_frame(8, 0, 80'h01040100000000000210);
                if (open_requests != 1) $fatal(1, "Mixed CUE reopened its BIN");
                $display("PASS: one BIN, four CUE tracks, Q and TOC, stored and generated gaps");
                $finish;
            end
            jump(159);
            cache_idle();
            check_frame(9, 0, 80'h41010100000900000209);
            $display("PASS: startup CUE mounted before the first sector tick and read %s", track_filename);
            $finish;
        end
        if (boot_from_pvd) begin
            if (audio_disc || !disc_region_valid || pvd_requests != 1 || open_requests != 0)
                $fatal(1, "CDIP descriptor probe interfered with mounting");
            restart_player(boot_playable);
            jump(32'hffff0000);
            check_frame(-1, pvd_version, toc_payload(0, pvd_version));
            media_version = 3;
            filename = "/Assets/cdi/common/Audio.cdip";
            reload(PACKED_SIZE);
            check_auto_mount(0);
            if (pvd_requests != 1 || !audio_disc)
                $fatal(1, "Audio CDIP triggered another volume descriptor probe");
            restart_player(0);
            $display("PASS: CDIP descriptor fixture %0d, playable=%b, audio replacement", pvd_version, boot_playable);
            $finish;
        end
        if (boot_from_cdip) begin
            tick();
            if (!mounted || !mount)
                $fatal(1, "Startup CDIP failed to mount");
            if (!audio_disc || disc_prefers_ntsc || open_requests != 0 || pvd_requests != 0)
                $fatal(1, "Startup audio CDIP did not use the normal player path");
            restart_player(0);
            jump(32'hffff0000);
            check_frame(-1, 3, toc_payload(0, 3));
            $display("PASS: startup audio CDIP uses the normal player path");
            $finish;
        end

        filename = "/Assets/cdi/common/Test.cue";
        expected_bin_path = "/Assets/cdi/common/Test.bin";
        cue_text = "FILE \"Test.bin\" BINARY\nTRACK 01 CDI/2352\nINDEX 01 00:00:00\n";
        reload(cue_text.len());
        check_auto_mount(0);
        jump(32'hffff0000);
        for (integer i = 0; i < 12; i = i + 1) begin
            if (i < 3)
                check_frame(-1, 0, {24'h410001, 16'd0, 4'd0, 4'(i), 8'd0, 24'h000200});
            else if (i < 6)
                check_frame(-1, 0, {24'h0100a0, 16'd0, 4'd0, 4'(i), 8'd0, 24'h012000});
            else if (i < 9)
                check_frame(-1, 0, {24'h0100a1, 16'd0, 4'd0, 4'(i), 8'd0, 24'h010000});
            else
                check_frame(-1, 0, {24'h0100a2, 16'd0, (i == 9 ? 8'h09 : (i == 10 ? 8'h10 : 8'h11)), 8'd0, 24'h000210});
        end
        if (requests != 0)
            $fatal(1, "TOC triggered a file read");

        jump(153);
        cache_idle();
        if (requests != 2)
            $fatal(1, "Current and next group were not prefetched");
        check_frame(3, 0, 80'h41010100000300000203);
        check_frame(4, 0, 80'h41010100000400000204);
        cache_idle();
        if (requests != 3)
            $fatal(1, "Tail group was not prefetched");
        jump(159);
        check_frame(9, 0, 80'h41010100000900000209);
        tick();
        repeat (300) @(negedge clk);
        if (words != 0 || requests != 3)
            $fatal(1, "Read past end of file");

        // An incomplete host transfer cannot create a cache hit.
        short_transfer = 1;
        jump(150);
        cache_idle();
        tick();
        cache_idle();
        if (requests != 5 || words != 0)
            $fatal(1, "Short transfer was not retried safely");
        check_frame(0, 0, 80'h41010100000000000200);

        if (disc_error != 4)
            $fatal(1, "Short transfer was not reported as a disc read error");

        // Replace an equal-size CUE image while an APF read of the old one is active.
        jump(158);
        wait(host_busy);
        media_version = 1;
        reload(cue_text.len());
        cache_idle();
        if (mounted)
            $fatal(1, "Replacement did not clear the previous mount");
        tick();
        jump(158);
        cache_idle();
        check_frame(8, 1, 80'h41010100000800000208);
        if (disc_error != 0)
            $fatal(1, "Replacing the disc did not clear its read error");

        stop = 1;
        @(negedge clk);
        stop = 0;
        tick();
        repeat (300) @(negedge clk);
        if (words != 0)
            $fatal(1, "Data streamed after stop");

        opened_bin_size = DISC_SECTORS * SECTOR_BYTES - 1;
        reload(cue_text.len());
        cache_idle();
        tick();
        if (mounted || disc_error != 3)
            $fatal(1, "A CUE backed by a partial sector was not rejected");
        opened_bin_size = DISC_SECTORS * SECTOR_BYTES;

        filename = "/Assets/cdi/common/Game.cdip";
        cue_text = "";
        media_version = 2;
        reload(PACKED_SIZE);
        cache_idle();
        tick();
        if (!mount || !mounted || audio_disc)
            $fatal(1, "Mixed-mode disc did not mount as CD-i");
        jump(32'hffff0000);
        for (integer i = 0; i < 16; i = i + 1)
            check_frame(-1, 2, toc_payload(i % 15, 2));
        jump(152);
        cache_idle();
        check_frame(2, 2, sector_payload(2, 2));
        check_frame(3, 2, sector_payload(3, 2));
        check_frame(4, 2, sector_payload(4, 2));
        jump(159);
        cache_idle();
        check_frame(9, 2, sector_payload(9, 2));
        tick();
        repeat (100) @(negedge clk);
        if (words != 0)
            $fatal(1, "Packed disc read into the padding after lead-out");

        media_version = 4;
        reload(PACKED_SIZE);
        cache_idle();
        tick();
        if (mounted || disc_error != 3)
            $fatal(1, "An invalid CDIP header was not rejected as unsupported");
        filename = "/Assets/cdi/common/Broken.cdip";
        reload(DISC_SECTORS * SECTOR_BYTES);
        cache_idle();
        tick();
        if (mounted || disc_error != 3)
            $fatal(1, "A CDIP with a raw BIN size was mounted");

        // Replace a mixed-mode image while the header request is in flight.
        media_version = 2;
        reload(PACKED_SIZE);
        wait (host_busy);
        media_version = 3;
        reload(PACKED_SIZE);
        cache_idle();
        tick();
        if (!mounted || !audio_disc)
            $fatal(1, "Audio-only disc not reported to the servo");
        jump(32'hffff0000);
        check_frame(-1, 3, toc_payload(0, 3));
        jump(150);
        cache_idle();
        check_frame(0, 3, sector_payload(0, 3));

        filename = "/Assets/cdi/common/Album (USA).cdip";
        reload(HEADER_BYTES + DISC_SECTORS * PACKED_BYTES);
        cache_idle();
        tick();
        if (!mounted || disc_prefers_ntsc)
            $fatal(1, "Audio-only disc requested a video region");

        media_version = 2;
        filename = "/Assets/cdi/common/Link - The Faces of Evil (uSa).cdip";
        reload(PACKED_SIZE);
        check_auto_mount(1);

        filename = "/Assets/cdi/common/(Japan)/Tetris (USA, Europe).cdip";
        reload(PACKED_SIZE);
        check_auto_mount(0);

        filename = "/Assets/cdi/common/Game (Japan).cdip";
        reload(PACKED_SIZE);
        check_auto_mount(1);

        // A replacement during the lookup invalidates the old response.
        filename = "/Assets/cdi/common/Other game (USA).cdip";
        reload(PACKED_SIZE);
        wait(target_getfile);
        @(negedge host_clk);
        filename = "/Assets/cdi/common/Other game (USA) (Europe).cdip";
        reload(PACKED_SIZE);
        check_auto_mount(0);

        filename = "Disc (Canada).cdip";
        reload(PACKED_SIZE);
        check_auto_mount(1);

        filename_error = 1;
        reload(PACKED_SIZE);
        check_auto_mount(0);
        filename_error = 0;

        filename = "Disc (NTSC).cdip";
        reload(PACKED_SIZE);
        check_auto_mount(1);
        filename = {"Disc (NTSC).cdip", {250{"-"}}};
        reload(PACKED_SIZE);
        check_auto_mount(0);

        // The selected CUE's name determines region, and the referenced
        // BIN may have a different name. Use CRLF and a partial final word.
        open_requests = 0;
        media_version = 1;
        filename = "/Assets/cdi/common/CD-i Library/Link (USA).CuE";
        expected_bin_path = "/Assets/cdi/common/CD-i Library/Actual Track.bin";
        cue_text = {"CATALOG 0000000000000", 8'h0d, 8'h0a,
                    "FILE \"Actual Track.bin\" BINARY", 8'h0d, 8'h0a,
                    "  TRACK 01 CDI/2352", 8'h0d, 8'h0a,
                    "    INDEX 01 00:00:00"};
        reload(cue_text.len());
        check_auto_mount(1);
        if (open_requests != 1 || startup_disc_playable)
            $fatal(1, "Runtime CUE was not treated as a disc replacement");
        restart_player(1);
        if (open_requests != 1)
            $fatal(1, "Restart reopened the CUE track");
        jump(159);
        cache_idle();
        check_frame(9, 1, 80'h41010100000900000209);

        open_error = 3;
        reload(cue_text.len());
        repeat (2000) @(negedge clk);
        tick();
        if (mounted || disc_region_valid || playable_disc_loaded || open_requests != 2 || disc_error != 1)
            $fatal(1, "CUE with a missing BIN was not rejected with the right status");
        open_error = 0;

        cue_text = {cue_text, 8'h0a, "  TRACK 02 AUDIO", 8'h0a, "    INDEX 01 00:02:00", 8'h0a};
        reload(cue_text.len());
        repeat (2000) @(negedge clk);
        tick();
        if (mounted || disc_region_valid || open_requests != 3 || disc_error != 2)
            $fatal(1, "A track beyond the BIN was not reported as invalid CUE");

        cue_text = {"FILE \"Actual Track.bin\" BINARY", 8'h0a,
                    "  TRACK 01 MODE1/2048", 8'h0a, "    INDEX 01 00:00:00", 8'h0a};
        reload(cue_text.len());
        repeat (2000) @(negedge clk);
        tick();
        if (mounted || open_requests != 3 || disc_error != 3)
            $fatal(1, "An unsupported CUE track mode was not reported");

        cue_text = {"FILE \"Actual Track.bin\" BINARY", 8'h0a,
                    "  TRACK 01 MODE2/2352", 8'h0a, "    INDEX 01 00:00:00", 8'h0a,
                    "FILE \"Other Track.bin\" BINARY", 8'h0a,
                    "  TRACK 02 AUDIO", 8'h0a, "    INDEX 01 00:00:00", 8'h0a};
        reload(cue_text.len());
        repeat (2000) @(negedge clk);
        tick();
        if (mounted || open_requests != 3 || disc_error != 3)
            $fatal(1, "A multi-file CUE was not reported as unsupported");

        cue_text = {"FILE \"Actual Track.bin\" BINARY", 8'h0a,
                    "  TRACK 01 MODE2/2352", 8'h0a, "    INDEX 01 00:00:00", 8'h0a};
        reload(cue_text.len());
        check_auto_mount(1);
        if (open_requests != 4 || disc_error != 0)
            $fatal(1, "A valid CUE could not clear the error");

        // A slot update can clear the loaded image while a read is still in flight.
        jump(150);
        wait (host_busy);
        reload(0);
        run = 0;
        cache_idle();
        run = 1;
        tick();
        jump(150);
        tick();
        repeat (300) @(negedge clk);
        if (mounted || disc_region_valid || words != 0 || disc_error != 0)
            $fatal(1, "Clearing the slot left the previous disc or an error visible");

        reload(cue_text.len());
        check_auto_mount(1);
        jump(150);
        cache_idle();
        check_frame(0, 1, 80'h41010100000000000200);

        filename = "/Assets/cdi/common/Game.bin";
        cue_text = "";
        reload(DISC_SECTORS * SECTOR_BYTES);
        cache_idle();
        tick();
        if (mounted || open_requests != 5 || disc_error != 3)
            $fatal(1, "The disc slot accepted a raw BIN");

        // The per-disc profile keeps slot 2 as the filename anchor and swaps through slot 6.
        slot_update_id = 6;
        filename = "/Assets/cdi/common/Changed.cdip";
        media_version = 2;
        reload(PACKED_SIZE);
        check_auto_mount(0);
        jump(152);
        cache_idle();
        check_frame(2, 2, sector_payload(2, 2));

        filename = "/Assets/cdi/common/Changed.cue";
        expected_bin_path = "/Assets/cdi/common/Actual Track.bin";
        cue_text = "FILE \"Actual Track.bin\" BINARY\nTRACK 01 MODE2/2352\nINDEX 01 00:00:00\n";
        media_version = 1;
        reload(cue_text.len());
        check_auto_mount(0);
        if (open_requests != 6 || disc_error != 0)
            $fatal(1, "A CUE loaded through the swap slot did not open its BIN");
        check_pause();

        // APF has changed the slot but the coordinator has not published 008A to the reader.
        // A cached sector must not restart as the video pause is released.
        begin
            integer frames_before, requests_before;
            cache_idle();
            jump(150);
            wait (host_busy);
            frames_before = frames;
            requests_before = requests;
            @(negedge host_clk);
            media_selection_pending = 1;
            repeat (5) @(negedge clk);
            repeat (3) tick();
            cache_idle();
            if (frames != frames_before || words != 0 || requests != requests_before || dut.response_ok)
                $fatal(1, "Reader accessed the old disc while a replacement was deferred");
            filename = "/Assets/cdi/common/Replayed.cdip";
            cue_text = "";
            media_version = 2;
            reload(PACKED_SIZE);
            media_selection_pending = 0;
            check_auto_mount(0);
            jump(152);
            cache_idle();
            check_frame(2, 2, sector_payload(2, 2));
            $display("PASS: deferred disc change blocks old sectors and resumes on the replacement");
        end

        $display("PASS: CUE and CDIP, TOC and Q CRC, cache, reinsertion and both disc swap slots");
        $finish;
    end
endmodule

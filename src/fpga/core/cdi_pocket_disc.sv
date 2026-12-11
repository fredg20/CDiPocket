// A CUE describes the tracks in one raw BIN or ISO.
// A CDIP image also carries the Q subchannel and the TOC frames.
module cdi_pocket_disc #(
    parameter [5:0] MOUNT_DELAY = 30,
    parameter TRACK_IDENTITY = 0, parameter CDIP_ONLY = 0
) (
    input  wire        host_clk,
    input  wire        host_ready,
    input  wire        slot_request_write,
    input  wire [15:0] slot_id,
    output wire        slot_write_ok,
    input  wire        slots_complete,
    input  wire        slot_update,
    input  wire [15:0] slot_update_id,
    input  wire [31:0] slot_update_size,
    input  wire        media_selection_pending,
    input  wire        bridge_rd,
    input  wire        bridge_wr,
    input  wire [31:0] bridge_addr,
    input  wire [31:0] bridge_data,
    output wire        path_selected,
    output wire [31:0] path_rd_data,
    output reg         target_read = 0,
    output reg         target_getfile = 0,
    output reg         target_openfile = 0,
    output reg  [15:0] target_slot = 2,
    output reg  [31:0] target_offset = 0,
    output reg  [31:0] target_length = 0,
    input  wire        target_done,
    input  wire [2:0]  target_error,
    output reg  [2:0]  disc_error = 0,
    output wire        identity_valid,
    output wire [255:0] disc_identity,

    input  wire        clk,
    input  wire        run,
    input  wire        pause_request,
    output wire        pause_quiet,
    input  wire        snapshot_hold,
    input  wire        snapshot_write,
    input  wire [13:0] snapshot_addr,
    input  wire [31:0] snapshot_data_in,
    output wire        snapshot_ready,
    output reg  [31:0] snapshot_data_out,
    input  wire        reinsert_playable_disc,
    input  wire        sector_tick,
    input  wire [31:0] seek_lba,
    input  wire        seek,
    input  wire        stop,
    output reg         mount = 0,
    output reg         mounted = 0,
    output reg         audio_disc = 0,
    output reg         initial_media_ready = 0,
    output reg         startup_disc_playable = 0,
    output wire        playable_disc_loaded,
    output reg         disc_prefers_ntsc = 0,
    output wire        disc_region_valid,
    output reg  [15:0] cd_data = 0,
    output reg         cd_data_valid = 0,
    output reg         delivered = 0
);
    localparam [15:0] SLOT = 2;
    localparam [15:0] CUE_BIN_SLOT = 4;
    localparam [15:0] SWAP_SLOT = 6;
    localparam MAX_CUE_BYTES = 4096;
    localparam [31:0] BUFFER_ADDR = 32'h12000000;
    localparam SECTOR_BYTES = 2352;
    localparam SECTOR_WORDS = 1176;
    localparam FRAME_WORDS = SECTOR_WORDS + 12 + 96;
    localparam [18:0] FIRST_LBA = 150;
    localparam [31:0] TOC_LBA = 32'hffff0000;
    localparam MAX_SECTORS = 100 * 60 * 75 - FIRST_LBA - 1;
    localparam PACKED_BYTES = SECTOR_BYTES + 24;
    localparam HEADER_BYTES = 4096;
    localparam MAX_IMAGE_BYTES = HEADER_BYTES + MAX_SECTORS * PACKED_BYTES + SECTOR_BYTES - 1;
    // The primary volume descriptor starts at logical sector 16. Read
    // through the first byte of its application identifier (24 + 574).
    localparam PVD_SECTOR = 16;
    localparam PVD_PROBE_BYTES = 600;

    // APF requests permission before registering a boot asset, even when
    // deferload leaves the file on the card for later target reads.
    assign slot_write_ok = slot_request_write && slot_id == SLOT;

    // Mirror the initial slot's size from APF's ID/size table. Runtime
    // replacements use 008A, including a replacement with the same size.
    reg [31:0] initial_size = 0;
    reg initial_complete = 0;
    wire table_write = bridge_wr && bridge_addr[31:8] == 24'hf80020;
    reg [31:0] disc_entries = 0, bin_entries = 0;
    wire bin_table_write = table_write && bridge_addr[2] && bin_entries[bridge_addr[7:3]];
    always @(posedge host_clk) begin
        if (table_write && !bridge_addr[2]) begin
            disc_entries[bridge_addr[7:3]] <= bridge_data == {16'd0, SLOT};
            bin_entries[bridge_addr[7:3]] <= bridge_data == {16'd0, CUE_BIN_SLOT};
        end
        if (table_write && bridge_addr[2] && disc_entries[bridge_addr[7:3]])
            initial_size <= bridge_data;
        initial_complete <= slots_complete;
    end

    // Divide the CUE payload size by the raw sector size to validate the track indexes.
    reg [31:0] dividend = 0;
    reg [11:0] remainder = 0;
    reg [5:0] divide_left = 0;
    reg [31:0] queued_size = 0, image_size = 0;
    reg media_queued = 0;
    reg queued_swap = 0, selected_swap = 0;
    reg [18:0] disc_sectors_host = 0;
    reg packed_host = 0, audio_disc_host = 0, cue_host = 0;
    reg [8:0] toc_frames_host = 12;
    reg media_changed_host = 0, preparing_host = 0, ntsc_host = 0;
    reg startup_published = 0, published_playable = 0;
    reg [18:0] published_sectors = 0;
    reg [18:0] published_file_sectors = 0;
    reg [6:0] published_cue_tracks = 0;
    reg [8:0] published_toc_frames = 12;
    reg published_audio = 0, published_ntsc = 0;
    wire disc_updated = slot_update && (slot_update_id == SLOT || slot_update_id == SWAP_SLOT);
    // The per-disc profile keeps the launch slot fixed for APF save naming.
    wire [15:0] selected_slot = selected_swap ? SWAP_SLOT : SLOT;
    wire initial_media = slots_complete && !initial_complete;
    wire new_media = disc_updated || initial_media;
    wire [31:0] media_size = disc_updated ? slot_update_size : initial_size;
    wire [12:0] divide_trial = {remainder, dividend[31]};
    wire divide_bit = divide_trial >= SECTOR_BYTES;
    wire [12:0] divide_remainder = divide_bit ? divide_trial - SECTOR_BYTES : divide_trial;
    wire [31:0] divide_next = {dividend[30:0], divide_bit};

    // Four consecutive sectors per cache bank. The two clock domains pass
    // ownership by toggle; request and result fields stay stable in transit.
    reg [31:0] cache_ram [0:8191];
    reg [12:0] cache_read_addr = 0;
    reg [31:0] cache_word;
    wire snapshot_ram = snapshot_ready && !snapshot_addr[13];
    wire snapshot_store = snapshot_ready && snapshot_write;
    wire snapshot_cache_write = snapshot_ram && snapshot_write;
    wire snapshot_cache_pending, restore_cache_host;
    wire [12:0] restore_cache_addr;
    wire [31:0] restore_cache_data;
    wire [12:0] player_cache_addr = snapshot_ram ? snapshot_addr[12:0] : cache_read_addr;
    always @(posedge clk)
        cache_word <= cache_ram[player_cache_addr];

    reg request = 0;
    reg [16:0] request_group = 0;
    reg [2:0] request_sectors = 0;
    wire request_host;
    synch_3 request_sync(.i(request), .o(request_host), .clk(host_clk));
    wire [13:0] cache_group_bytes = packed_host ? 14'(4 * PACKED_BYTES) : 14'(4 * SECTOR_BYTES);
    wire [30:0] cache_group_offset = request_group * cache_group_bytes;
    reg response = 0;
    reg response_ok = 0;
    wire response_core, host_ready_cdi;
    synch_3 response_sync(.i(response), .o(response_core), .clk(clk));
    synch_3 ready_sync(.i(host_ready), .o(host_ready_cdi), .clk(clk));
    // Both flags start clear, including the stages on the player clock.
    // Data is latched on the host when it publishes the corresponding toggle.
    (* altera_attribute = "-name AUTO_SHIFT_REGISTER_RECOGNITION OFF" *)
    reg [2:0] media_sync = 0, startup_sync = 0;
    wire media_changed = media_sync[2];
    always @(posedge clk) begin
        media_sync <= {media_sync[1:0], media_changed_host};
        startup_sync <= {startup_sync[1:0], startup_published};
    end

    typedef enum logic [3:0] {
        HOST_IDLE, HOST_GETFILE_START, HOST_GETFILE_WAIT, HOST_PATH_WAIT,
        HOST_START, HOST_BUSY, HOST_CUE_WAIT, HOST_OPEN_START, HOST_OPEN_WAIT,
        HOST_OPEN_SIZE, HOST_CDIP_HEADER, HOST_DIVIDE, HOST_PUBLISH
    } host_state_t;
    host_state_t host_state = HOST_IDLE;

    // Read back through the Disc status item in Core Settings.
    localparam [2:0] DISC_OK = 3'd0, DISC_FILE_MISSING = 3'd1, DISC_BAD_CUE = 3'd2,
                     DISC_UNSUPPORTED = 3'd3, DISC_READ_FAILED = 3'd4;
    typedef enum logic [2:0] {READ_SECTORS, READ_HEADER, READ_CUE, READ_CUE_TAIL, READ_PVD,
                              READ_IDENTITY} read_kind_t;
    read_kind_t read_kind = READ_SECTORS;
    reg done_cleared = 0;
    reg [11:0] words_received = 0;
    wire [11:0] transfer_words = target_length[13:2];
    wire buffer_write = bridge_wr && host_state == HOST_BUSY &&
                       bridge_addr == (BUFFER_ADDR | {18'd0, words_received, 2'b00}) &&
                       words_received < transfer_words;
    wire cache_apf_write = buffer_write && read_kind == READ_SECTORS;
    wire [12:0] cache_write_addr = cache_apf_write ? {request_group[0], words_received} : restore_cache_addr;
    wire [31:0] cache_write_data = cache_apf_write ? bridge_data : restore_cache_data;
    always @(posedge host_clk)
        if (cache_apf_write || restore_cache_host)
            cache_ram[cache_write_addr] <= cache_write_data;
    wire preparing;
    synch_3 preparing_sync(.i(preparing_host), .o(preparing), .clk(clk));
    reg inhibit_reads_host = 0;
    always @(posedge host_clk) inhibit_reads_host <= media_selection_pending || preparing_host;
    wire inhibit_reads;
    synch_3 media_selection_sync(.i(inhibit_reads_host), .o(inhibit_reads), .clk(clk));

    reg scan_path = 0, parse_cue = 0;
    wire path_done, path_ntsc, path_is_cue;
    wire [7:0] directory_length, append_index, append_data;
    wire append_byte, cue_done, cue_valid, cue_unsupported;
    cdi_disc_path path (
        .clk(host_clk), .clear(target_getfile), .bridge_rd, .bridge_wr, .bridge_addr, .bridge_data,
        .scan(scan_path), .append_byte, .append_index, .append_data,
        .bridge_selected(path_selected), .bridge_rd_data(path_rd_data),
        .done(path_done), .ntsc(path_ntsc), .cue(path_is_cue), .directory_length
    );

    // Keep all APF reads word-sized. Read a partial CUE tail as the last
    // four bytes of the file and discard the overlapping bytes.
    wire cue_track_write, cue_has_data, cue_first_track_data;
    wire [6:0] cue_track_address, cue_track_count;
    wire [77:0] cue_track_record;
    wire [18:0] cue_gap_sectors, cue_last_index1;
    reg [77:0] cue_track_ram [0:127];
    always @(posedge host_clk)
        if (cue_track_write)
            cue_track_ram[cue_track_address] <= cue_track_record;

    wire tail_read = read_kind == READ_CUE_TAIL;
    wire [1:0] tail_overlap = 2'd0 - image_size[1:0];
    cdi_cue cue (
        .clk(host_clk), .load_word(buffer_write && (read_kind == READ_CUE || tail_read)),
        .load_index(tail_read ? image_size[11:2] : words_received[9:0]),
        .load_data(tail_read ? bridge_data << {tail_overlap, 3'b000} : bridge_data),
        .start(parse_cue), .file_bytes(image_size[12:0]), .directory_length,
        .path_write(append_byte), .path_index(append_index), .path_byte(append_data),
        .track_write(cue_track_write), .track_address(cue_track_address), .track_record(cue_track_record),
        .track_count(cue_track_count), .gap_sectors(cue_gap_sectors), .last_index1(cue_last_index1),
        .has_data(cue_has_data), .first_track_data(cue_first_track_data),
        .done(cue_done), .valid(cue_valid), .unsupported(cue_unsupported)
    );

    reg [31:0] opened_size = 0;
    reg opened_size_seen = 0;
    reg [23:0] size_wait_ticks = 0;
    wire bin_slot_updated = slot_update && slot_update_id == CUE_BIN_SLOT;
    wire [19:0] cue_sectors_total = {1'b0, divide_next[18:0]} + {1'b0, cue_gap_sectors};

    reg [31:0] packed_magic, packed_sectors, packed_toc_frames, packed_audio_flag;
    reg pvd_form1, pvd_native, pvd_bridge, pvd_cd_rtos, pvd_has_application;
    reg pvd_read_ok = 0;
    wire pvd_playable = pvd_read_ok && pvd_form1 && pvd_cd_rtos &&
                        (pvd_native || pvd_bridge) && pvd_has_application;
    reg [31:0] toc_ram [0:1023];
    reg [9:0] toc_read_addr = 0;
    reg [31:0] toc_word;
    always @(posedge clk)
        toc_word <= toc_ram[toc_read_addr];

    // The sector count arrives in the second word of the packed header.
    // Compute the end offset while the remaining TOC words transfer.
    reg [31:0] packed_payload_end;
    always @(posedge host_clk)
        packed_payload_end <= HEADER_BYTES + packed_sectors[18:0] * PACKED_BYTES;
    wire valid_header = packed_magic == 32'h43444931 &&
                        packed_sectors > 0 && packed_sectors <= MAX_SECTORS &&
                        packed_toc_frames >= 12 && packed_toc_frames <= 306 &&
                        packed_audio_flag <= 1 && image_size >= packed_payload_end &&
                        image_size - packed_payload_end < SECTOR_BYTES;
    wire transfer_ok = target_error == 0 &&
                       (words_received == transfer_words ||
                        (buffer_write && words_received == transfer_words - 1'b1));
    wire identity_request, identity_read_bin, identity_quiet, identity_pause_host, identity_ready_core;
    wire [31:0] identity_offset;
    wire [12:0] identity_length;
    wire identity_in_flight = read_kind == READ_IDENTITY && (host_state == HOST_START || host_state == HOST_BUSY);
    wire identity_grant = host_state == HOST_IDLE && host_ready && !media_selection_pending && !new_media &&
                          !media_queued && request_host == response && !identity_pause_host && identity_request;
    generate if (TRACK_IDENTITY) begin : media_identity
        wire digest_valid, consumed_media, mounted_host;
        wire loading_bin = host_state == HOST_OPEN_WAIT || host_state == HOST_OPEN_SIZE;
        wire invalidate_identity = !host_ready || new_media || media_selection_pending ||
                                   (cue_host && !loading_bin && (bin_slot_updated || bin_table_write));
        synch_3 pause_sync (.clk(host_clk), .i(pause_request), .o(identity_pause_host));
        synch_3 quiet_sync (.clk, .i(identity_pause_host && !identity_in_flight), .o(identity_quiet));
        synch_3 consumed_sync (.clk(host_clk), .i(seen_media), .o(consumed_media));
        synch_3 mounted_sync (.clk(host_clk), .i(mounted), .o(mounted_host));
        assign identity_valid = digest_valid && !preparing_host && media_changed_host == consumed_media &&
                                (image_size == 0 || mounted_host);
        synch_3 snapshot_identity_sync (.clk, .i(identity_valid), .o(identity_ready_core));

        // Keep the cache as a simple dual-port RAM. The restore word and address
        // remain stable until the APF clock has used its existing write port.
        reg write_request = 0, write_ack = 0;
        reg [12:0] write_addr = 0;
        reg [31:0] write_data = 0;
        wire request_on_host, ack_on_core;
        synch_3 restore_request_sync (.clk(host_clk), .i(write_request), .o(request_on_host));
        synch_3 restore_ack_sync (.clk, .i(write_ack), .o(ack_on_core));
        assign snapshot_cache_pending = write_request != ack_on_core;
        wire take_restore_word = request_on_host != write_ack && !cache_apf_write;
        assign restore_cache_host = take_restore_word && identity_valid && !invalidate_identity;
        assign restore_cache_addr = write_addr;
        assign restore_cache_data = write_data;
        always @(posedge clk) begin
            if (snapshot_cache_write) begin
                write_addr <= snapshot_addr[12:0];
                write_data <= snapshot_data_in;
                write_request <= !write_request;
            end
        end
        always @(posedge host_clk)
            if (take_restore_word) write_ack <= request_on_host;
        cdi_disc_identity digest (
            .clk(host_clk), .invalidate(invalidate_identity),
            .start(host_state == HOST_PUBLISH && !media_queued && (image_size == 0 || disc_sectors_host != 0)),
            .use_cue(!CDIP_ONLY && cue_host), .media_bytes(image_size), .bin_bytes(opened_size),
            .read_request(identity_request), .read_bin(identity_read_bin),
            .read_offset(identity_offset), .read_length(identity_length), .read_grant(identity_grant),
            .read_done(identity_in_flight && host_state == HOST_BUSY && target_done && done_cleared),
            .read_ok(transfer_ok), .read_word_valid(buffer_write && read_kind == READ_IDENTITY),
            .read_word_index(words_received[9:0]), .read_word(bridge_data),
            .identity_valid(digest_valid), .identity(disc_identity)
        );
    end else begin : without_media_identity
        assign {identity_valid, disc_identity, identity_request, identity_read_bin,
                identity_offset, identity_length, identity_pause_host} = '0;
        assign identity_quiet = 1;
        assign identity_ready_core = 0;
        assign {snapshot_cache_pending, restore_cache_host, restore_cache_addr, restore_cache_data} = '0;
    end endgenerate

    always @(posedge host_clk) begin
        if (buffer_write) begin
            if (read_kind == READ_HEADER) begin
                toc_ram[words_received[9:0]] <= bridge_data;
                case (words_received)
                    0: packed_magic <= bridge_data;
                    1: packed_sectors <= bridge_data;
                    2: packed_toc_frames <= bridge_data;
                    3: packed_audio_flag <= bridge_data;
                    default: ;
                endcase
            end else if (read_kind == READ_PVD) begin
                case (words_received)
                    3: pvd_form1 <= bridge_data[7:0] == 8'd2;
                    4: pvd_form1 <= pvd_form1 && !bridge_data[13];
                    6: begin
                        pvd_native <= bridge_data == 32'h0143442D;  // Type 1, "CD-"
                        pvd_bridge <= bridge_data == 32'h01434430;  // Type 1, "CD0"
                    end
                    7: begin
                        pvd_native <= pvd_native && bridge_data[31:8] == 24'h492001;  // "I ", version 1
                        pvd_bridge <= pvd_bridge && bridge_data[31:8] == 24'h303101;  // "01", version 1
                    end
                    8: pvd_cd_rtos <= bridge_data == "CD-R";
                    9: pvd_cd_rtos <= pvd_cd_rtos && bridge_data == "TOS ";
                    10: pvd_bridge <= pvd_bridge && bridge_data == "CD-B";
                    11: pvd_bridge <= pvd_bridge && bridge_data == "RIDG";
                    12: pvd_bridge <= pvd_bridge && bridge_data == "E   ";
                    149: pvd_has_application <= bridge_data[15:8] > 8'h20 && bridge_data[15:8] < 8'h7f;
                    default: ;
                endcase
            end
        end
    end

    always @(posedge host_clk) begin
        target_read <= 0;
        target_getfile <= 0;
        target_openfile <= 0;
        scan_path <= 0;
        parse_cue <= 0;
        if (!host_ready)
            startup_published <= 0;
        if ((host_state == HOST_OPEN_WAIT || host_state == HOST_OPEN_SIZE) &&
            (bin_table_write || bin_slot_updated)) begin
            opened_size <= bin_table_write ? bridge_data : slot_update_size;
            opened_size_seen <= 1;
        end
        if (new_media) begin
            preparing_host <= 1;
            media_queued <= 1;
            queued_size <= media_size;
            queued_swap <= disc_updated && slot_update_id == SWAP_SLOT;
        end
        case (host_state)
            HOST_IDLE: if (!new_media && !media_selection_pending && host_ready) begin
                if (media_queued) begin
                    media_queued <= 0;
                    disc_error <= DISC_OK;
                    image_size <= queued_size;
                    selected_swap <= queued_swap;
                    response <= request_host;
                    response_ok <= 0;
                    disc_sectors_host <= 0;
                    packed_host <= 0;
                    audio_disc_host <= 0;
                    cue_host <= 0;
                    pvd_read_ok <= 0;
                    toc_frames_host <= 12;
                    ntsc_host <= 0;
                    host_state <= queued_size == 0 ? HOST_PUBLISH : HOST_GETFILE_START;
                end else if (request_host != response) begin
                    target_slot <= cue_host ? CUE_BIN_SLOT : selected_slot;
                    target_offset <= {1'b0, cache_group_offset} + (packed_host ? HEADER_BYTES : 0);
                    target_length <= packed_host ? request_sectors * PACKED_BYTES : request_sectors * SECTOR_BYTES;
                    words_received <= 0;
                    read_kind <= READ_SECTORS;
                    host_state <= HOST_START;
                end else if (identity_grant) begin
                    target_slot <= identity_read_bin ? CUE_BIN_SLOT : selected_slot;
                    target_offset <= identity_offset;
                    target_length <= {19'd0, identity_length};
                    words_received <= 0;
                    read_kind <= READ_IDENTITY;
                    host_state <= HOST_START;
                end
            end
            HOST_GETFILE_START: begin
                target_slot <= selected_slot;
                target_getfile <= 1;
                done_cleared <= 0;
                host_state <= HOST_GETFILE_WAIT;
            end
            HOST_GETFILE_WAIT: begin
                if (!target_done)
                    done_cleared <= 1;
                if (target_done && done_cleared) begin
                    if (media_queued || new_media)
                        host_state <= HOST_IDLE;
                    else if (target_error != 0)
                        host_state <= HOST_CDIP_HEADER;
                    else begin
                        scan_path <= 1;
                        host_state <= HOST_PATH_WAIT;
                    end
                end
            end
            HOST_PATH_WAIT: if (path_done) begin
                ntsc_host <= path_ntsc;
                if (media_queued || new_media)
                    host_state <= HOST_IDLE;
                else if (CDIP_ONLY || !path_is_cue)
                    host_state <= HOST_CDIP_HEADER;
                else if (image_size < 4 || image_size > MAX_CUE_BYTES) begin
                    disc_error <= image_size < 4 ? DISC_BAD_CUE : DISC_UNSUPPORTED;
                    host_state <= HOST_PUBLISH;
                end else begin
                    target_offset <= 0;
                    target_length <= {image_size[31:2], 2'b00};
                    words_received <= 0;
                    read_kind <= READ_CUE;
                    host_state <= HOST_START;
                end
            end
            HOST_CDIP_HEADER: begin
                if (media_queued || new_media)
                    host_state <= HOST_IDLE;
                else if (image_size < HEADER_BYTES + PACKED_BYTES) begin
                    disc_error <= DISC_UNSUPPORTED;
                    host_state <= HOST_PUBLISH;
                end else begin
                    target_slot <= selected_slot;
                    read_kind <= READ_HEADER;
                    target_offset <= 0;
                    target_length <= HEADER_BYTES;
                    words_received <= 0;
                    host_state <= HOST_START;
                end
            end
            HOST_DIVIDE: if (new_media) begin
                host_state <= HOST_IDLE;
            end else begin
                dividend <= divide_next;
                remainder <= divide_remainder[11:0];
                divide_left <= divide_left - 1'b1;
                if (divide_left == 1) begin
                    if (divide_remainder == 0 && divide_next[31:19] == 0 &&
                        divide_next[18:0] > cue_last_index1 && cue_sectors_total <= 20'(MAX_SECTORS)) begin
                        disc_sectors_host <= cue_sectors_total[18:0];
                        published_file_sectors <= divide_next[18:0];
                        toc_frames_host <= 9'(cue_track_count) * 9'd3 + 9'd9;
                        audio_disc_host <= !cue_has_data;
                        if (!cue_has_data)
                            ntsc_host <= 0;
                    end else if (divide_remainder == 0 && divide_next <= MAX_SECTORS &&
                                 cue_sectors_total <= 20'(MAX_SECTORS)) begin
                        disc_error <= DISC_BAD_CUE;
                    end else begin
                        disc_error <= DISC_UNSUPPORTED;
                    end
                    host_state <= HOST_PUBLISH;
                end
            end
            HOST_START: begin
                target_read <= 1;
                done_cleared <= 0;
                host_state <= HOST_BUSY;
            end
            HOST_BUSY: begin
                if (buffer_write)
                    words_received <= words_received + 1'b1;
                if (!target_done)
                    done_cleared <= 1;
                if (target_done && done_cleared) begin
                    host_state <= HOST_IDLE;
                    if (read_kind != READ_IDENTITY && !media_queued && !new_media && !media_selection_pending && !transfer_ok)
                        disc_error <= DISC_READ_FAILED;
                    if (read_kind == READ_SECTORS) begin
                        response_ok <= transfer_ok && !media_queued && !new_media && !media_selection_pending;
                        response <= request_host;
                    end else if (read_kind != READ_IDENTITY && !media_queued && !new_media) begin
                        host_state <= HOST_PUBLISH;
                        if (read_kind == READ_HEADER) begin
                            if (transfer_ok && valid_header) begin
                                packed_host <= 1;
                                disc_sectors_host <= packed_sectors[18:0];
                                audio_disc_host <= packed_audio_flag[0];
                                toc_frames_host <= packed_toc_frames[8:0];
                                if (packed_audio_flag[0])
                                    ntsc_host <= 0;
                                else if (packed_sectors > PVD_SECTOR) begin
                                    read_kind <= READ_PVD;
                                    target_offset <= HEADER_BYTES + PVD_SECTOR * PACKED_BYTES;
                                    target_length <= PVD_PROBE_BYTES;
                                    words_received <= 0;
                                    host_state <= HOST_START;
                                end
                            end else if (transfer_ok) begin
                                disc_error <= DISC_UNSUPPORTED;
                            end
                        end else if (read_kind == READ_PVD) begin
                            pvd_read_ok <= transfer_ok;
                        end else if (transfer_ok) begin
                            if (read_kind == READ_CUE && image_size[1:0] != 0) begin
                                target_offset <= image_size - 32'd4;
                                target_length <= 4;
                                words_received <= 0;
                                read_kind <= READ_CUE_TAIL;
                                host_state <= HOST_START;
                            end else begin
                                parse_cue <= 1;
                                host_state <= HOST_CUE_WAIT;
                            end
                        end
                    end
                end
            end
            HOST_CUE_WAIT: if (cue_done) begin
                if (media_queued || new_media)
                    host_state <= HOST_IDLE;
                else if (cue_valid)
                    host_state <= HOST_OPEN_START;
                else begin
                    disc_error <= cue_unsupported ? DISC_UNSUPPORTED : DISC_BAD_CUE;
                    host_state <= HOST_PUBLISH;
                end
            end
            HOST_OPEN_START: begin
                if (new_media)
                    host_state <= HOST_IDLE;
                else begin
                    target_slot <= CUE_BIN_SLOT;
                    target_openfile <= 1;
                    done_cleared <= 0;
                    opened_size_seen <= 0;
                    host_state <= HOST_OPEN_WAIT;
                end
            end
            HOST_OPEN_WAIT: begin
                if (!target_done)
                    done_cleared <= 1;
                if (target_done && done_cleared) begin
                    if (media_queued || new_media)
                        host_state <= HOST_IDLE;
                    else if (target_error != 0) begin
                        case (target_error)
                            3'd3: disc_error <= DISC_FILE_MISSING;
                            3'd4: disc_error <= DISC_BAD_CUE;
                            default: disc_error <= DISC_READ_FAILED;
                        endcase
                        host_state <= HOST_PUBLISH;
                    end else begin
                        size_wait_ticks <= 0;
                        host_state <= HOST_OPEN_SIZE;
                    end
                end
            end
            HOST_OPEN_SIZE: begin
                if (media_queued || new_media)
                    host_state <= HOST_IDLE;
                else if (opened_size_seen) begin
                    cue_host <= 1;
                    dividend <= opened_size <= MAX_IMAGE_BYTES ? opened_size : 0;
                    remainder <= 0;
                    divide_left <= 32;
                    host_state <= HOST_DIVIDE;
                end else if (&size_wait_ticks) begin
                    disc_error <= DISC_READ_FAILED;
                    host_state <= HOST_PUBLISH;
                end else begin
                    size_wait_ticks <= size_wait_ticks + 1'b1;
                end
            end
            HOST_PUBLISH: begin
                if (!media_queued && !new_media) begin
                    startup_published <= 1;
                    published_playable <= disc_sectors_host != 0 && ((cue_host && cue_first_track_data) || pvd_playable);
                    published_sectors <= disc_sectors_host;
                    if (!cue_host)
                        published_file_sectors <= disc_sectors_host;
                    published_cue_tracks <= cue_host ? cue_track_count : 7'd0;
                    published_toc_frames <= toc_frames_host;
                    published_audio <= audio_disc_host;
                    published_ntsc <= ntsc_host;
                    media_changed_host <= !media_changed_host;
                    preparing_host <= 0;
                end
                host_state <= HOST_IDLE;
            end
            default: host_state <= HOST_IDLE;
        endcase
    end

    reg seen_media = 0;
    reg [18:0] disc_sectors = 0, file_sectors = 0;
    reg [6:0] cue_tracks = 0;
    reg [8:0] toc_frames = 12;
    reg [5:0] mount_ticks = 0;
    reg hold_startup_disc = 0, disc_playable = 0;
    reg [1:0] cache_valid = 0;
    reg [16:0] cache_group [0:1];
    reg filling = 0, discard_fill = 0, retry_wait = 0;
    reg reading = 0, toc = 0;
    reg [18:0] position = 0;
    reg [6:0] cue_toc_point = 0, track_scan_index = 0;
    reg [1:0] cue_toc_repeat = 0;
    typedef enum logic [2:0] {SCAN_WAIT, SCAN_COMPARE, TRACK_WAIT, TRACK_GAP,
                              TRACK_FILE, TRACK_INDEX, TRACK_REVERSE, TRACK_READY} track_state_t;
    track_state_t track_state = SCAN_WAIT;
    wire track_ready = track_state == TRACK_READY;
    reg [77:0] cue_track;
    wire [6:0] track_read_address = toc ? cue_toc_point : track_scan_index;
    always @(posedge clk)
        cue_track <= cue_track_ram[track_read_address];
    wire [18:0] scanned_start = cue_track[75:57];
    wire [18:0] scanned_index1 = cue_track[56:38];
    wire [18:0] disc_sector = position - FIRST_LBA;
    wire cue_disc = !CDIP_ONLY && cue_tracks != 0;
    reg track_synthetic_gap, track_before_index1;
    reg [18:0] track_file_sector, track_relative_time;
    wire synthetic_gap = cue_disc && track_synthetic_gap;
    wire [18:0] file_sector = cue_disc ? track_file_sector : disc_sector;
    wire [16:0] group = file_sector[18:2];
    wire current_hit = cache_valid[group[0]] && cache_group[group[0]] == group;
    wire [16:0] wanted_group = group + {16'd0, current_hit};
    wire wanted_hit = cache_valid[wanted_group[0]] &&
                      cache_group[wanted_group[0]] == wanted_group;
    wire [18:0] sectors_left = file_sectors - {wanted_group, 2'b00};
    wire in_track = position >= FIRST_LBA && disc_sector < disc_sectors;
    wire media_pending = host_ready_cdi && startup_sync[2] && media_changed != seen_media;
    wire starting_with_playable_disc = !initial_media_ready && published_playable;
    assign disc_region_valid = disc_sectors != 0 && !preparing && !media_pending;
    assign playable_disc_loaded = disc_playable && disc_region_valid;
    reg streaming = 0, frame_toc = 0, selected_frame_packed = 0, frame_silence = 0;
    wire frame_packed = CDIP_ONLY || selected_frame_packed;
    reg [10:0] frame_word = 0;
    reg [5:0] word_clock = 0;
    reg [8:0] toc_frame = 0;
    // The caller stops new servo commands and serializes disc changes with capture.
    // Leave both clocks running to finish the frame and consume the host response.
    assign pause_quiet = pause_request && run && initial_media_ready &&
                         !media_pending && !preparing && (mounted || disc_sectors == 0) && !mount &&
                         !seek && !stop && (!cue_disc || !reading || track_ready) &&
                         !streaming && !cd_data_valid && !delivered &&
                         !filling && request == response_core && identity_quiet;

    // The caller compares the disc hash in the file with the current identity
    // before importing. A change during an access session invalidates that
    // session, even when the replacement has the same size and format.
    reg snapshot_canceled = 0;
    wire snapshot_media_stable = run && identity_ready_core && !inhibit_reads && !media_pending && !preparing;
    assign snapshot_ready = snapshot_hold && pause_quiet && snapshot_media_stable && !snapshot_canceled &&
                            !snapshot_cache_pending;
    always @(posedge clk) begin
        if (!snapshot_hold) snapshot_canceled <= 0;
        else if (!snapshot_media_stable) snapshot_canceled <= 1;
    end

    always @* begin
        snapshot_data_out = 0;
        if (snapshot_ram) snapshot_data_out = cache_word;
        else if (snapshot_ready) begin
            case (snapshot_addr)
                14'h2000: snapshot_data_out = {10'd0, retry_wait, toc, reading, position};
                14'h2001: snapshot_data_out = {14'd0, cue_toc_repeat, cue_toc_point, toc_frame};
                14'h2002: snapshot_data_out = {4'd0, track_scan_index, track_before_index1,
                                               track_synthetic_gap, track_file_sector};
                14'h2003: snapshot_data_out = {13'd0, track_relative_time};
                14'h2004: snapshot_data_out = {14'd0, cache_valid[0], cache_group[0]};
                14'h2005: snapshot_data_out = {14'd0, cache_valid[1], cache_group[1]};
                default: ;
            endcase
        end
    end
    wire start_frame = !pause_request && !inhibit_reads && !snapshot_cache_pending &&
                       sector_tick && !streaming && reading && !seek && !stop &&
                       !media_pending && !preparing && mounted && (!cue_disc || track_ready) &&
                       (toc || (in_track && (synthetic_gap || current_hit)));

    // Scan the synchronous track RAM, then reuse the comparison subtractor
    // for mapping the file sector and measuring the distance to INDEX 01.
    reg [18:0] track_subtrahend;
    always @* begin
        case (track_state)
            SCAN_COMPARE: track_subtrahend = scanned_start;
            TRACK_GAP: track_subtrahend = cue_track[37:19];
            TRACK_FILE: track_subtrahend = cue_track[18:0];
            TRACK_REVERSE: track_subtrahend = disc_sector;
            default: track_subtrahend = scanned_index1;
        endcase
    end
    wire [18:0] track_minuend = track_state == TRACK_REVERSE ? scanned_index1 : disc_sector;
    wire [19:0] track_difference = {1'b0, track_minuend} - {1'b0, track_subtrahend};
    always @(posedge clk) begin
        if (!run || media_pending || preparing || seek || start_frame) begin
            track_state <= SCAN_WAIT;
            track_scan_index <= 0;
        end else if (snapshot_store && snapshot_addr == 14'h2000) begin
            // A reading CUE is always at TRACK_READY after the sector drains.
            track_state <= cue_disc && snapshot_data_in[19] ? TRACK_READY : SCAN_WAIT;
        end else if (snapshot_store && snapshot_addr == 14'h2002) begin
            {track_scan_index, track_before_index1, track_synthetic_gap, track_file_sector} <= snapshot_data_in[27:0];
        end else if (snapshot_store && snapshot_addr == 14'h2003) begin
            track_relative_time <= snapshot_data_in[18:0];
        end else if (cue_disc && reading) begin
            case (track_state)
                SCAN_WAIT: track_state <= SCAN_COMPARE;
                SCAN_COMPARE: begin
                    if (toc) begin
                        track_state <= TRACK_READY;
                    end else if (track_scan_index == cue_tracks || track_difference[19]) begin
                        if (track_scan_index != 0)
                            track_scan_index <= track_scan_index - 1'b1;
                        track_state <= TRACK_WAIT;
                    end else begin
                        track_scan_index <= track_scan_index + 1'b1;
                        track_state <= SCAN_WAIT;
                    end
                end
                TRACK_WAIT: track_state <= TRACK_GAP;
                TRACK_GAP: begin
                    track_synthetic_gap <= track_difference[19];
                    track_state <= TRACK_FILE;
                end
                TRACK_FILE: begin
                    track_file_sector <= track_difference[18:0];
                    track_state <= TRACK_INDEX;
                end
                TRACK_INDEX: begin
                    track_before_index1 <= track_difference[19];
                    if (track_difference[19]) begin
                        track_state <= TRACK_REVERSE;
                    end else begin
                        track_relative_time <= track_difference[18:0];
                        track_state <= TRACK_READY;
                    end
                end
                TRACK_REVERSE: begin
                    track_relative_time <= track_difference[18:0];
                    track_state <= TRACK_READY;
                end
                default: ;
            endcase
        end
    end

    always @(posedge clk) begin
        mount <= 0;
        // APF holds reset through asset loading. A declaration initializer
        // alone can let synthesis reduce the one-way ready latch to a constant.
        if (!host_ready_cdi) begin
            initial_media_ready <= 0;
            startup_disc_playable <= 0;
            seen_media <= 0;
            mounted <= 0;
            hold_startup_disc <= 0;
            disc_playable <= 0;
            mount_ticks <= 0;
        end else if (media_pending) begin
            seen_media <= media_changed;
            // Insert a playable disc before the SLAVE starts talking to the servo.
            mounted <= starting_with_playable_disc;
            hold_startup_disc <= starting_with_playable_disc;
            disc_playable <= published_playable;
            if (!initial_media_ready) begin
                initial_media_ready <= 1;
                startup_disc_playable <= published_playable;
            end else if (hold_startup_disc && !run) begin
                startup_disc_playable <= 0;
            end
            disc_sectors <= published_sectors;
            file_sectors <= published_file_sectors;
            cue_tracks <= published_cue_tracks;
            toc_frames <= published_toc_frames;
            audio_disc <= published_audio;
            disc_prefers_ntsc <= published_ntsc;
            mount_ticks <= 0;
        end else if (reinsert_playable_disc && playable_disc_loaded) begin
            // Present the current disc to the player while it restarts.
            mounted <= 1;
            hold_startup_disc <= 1;
            startup_disc_playable <= 1;
            mount_ticks <= 0;
        end else if (!hold_startup_disc && (preparing || !run)) begin
            mounted <= 0;
            mount_ticks <= 0;
        end else if (run) begin
            hold_startup_disc <= 0;
            if (!mounted && disc_sectors != 0 && sector_tick) begin
                mount_ticks <= mount_ticks + 1'b1;
                if (mount_ticks == MOUNT_DELAY) begin
                    mounted <= 1;
                    mount <= 1;
                end
            end
        end

        if ((!pause_request && sector_tick) || seek)
            retry_wait <= 0;
        if (filling && response_core == request) begin
            filling <= 0;
            discard_fill <= 0;
            if (response_ok && !discard_fill && !media_pending && !preparing) begin
                cache_group[request_group[0]] <= request_group;
                cache_valid[request_group[0]] <= 1;
            end else
                retry_wait <= 1;
        end
        if (media_pending || preparing) begin
            cache_valid <= 0;
            discard_fill <= filling && response_core != request;
        end else if (snapshot_cache_write) begin
            // Publish each saved tag only after its bank has been loaded.
            cache_valid[snapshot_addr[12]] <= 0;
        end else if (snapshot_store && snapshot_addr == 14'h2004) begin
            {cache_valid[0], cache_group[0]} <= snapshot_data_in[17:0];
        end else if (snapshot_store && snapshot_addr == 14'h2005) begin
            {cache_valid[1], cache_group[1]} <= snapshot_data_in[17:0];
        end else if (!pause_request && !inhibit_reads && !snapshot_cache_pending &&
                     run && mounted && reading && !toc && in_track &&
                     (!cue_disc || (track_ready && !synthetic_gap)) &&
                     !filling && !retry_wait && !wanted_hit &&
                     {wanted_group, 2'b00} < file_sectors &&
                     !(streaming && cache_read_addr[12] == wanted_group[0]) &&
                     !seek && !stop) begin
            request_group <= wanted_group;
            request_sectors <= sectors_left >= 4 ? 3'd4 : sectors_left[2:0];
            request <= !request;
            filling <= 1;
            cache_valid[wanted_group[0]] <= 0;
        end

        if (!run || media_pending || preparing || stop) begin
            reading <= 0;
        end else if (seek) begin
            reading <= mounted;
            toc <= seek_lba == TOC_LBA;
            position <= seek_lba < 450000 ? seek_lba[18:0] : 19'h7ffff;
            toc_frame <= 0;
            cue_toc_point <= 0;
            cue_toc_repeat <= 0;
        end else if (snapshot_store && snapshot_addr == 14'h2000) begin
            {retry_wait, toc, reading, position} <= snapshot_data_in[21:0];
        end else if (snapshot_store && snapshot_addr == 14'h2001) begin
            {cue_toc_repeat, cue_toc_point, toc_frame} <= snapshot_data_in[17:0];
        end else if (start_frame) begin
            if (toc) begin
                toc_frame <= toc_frame == toc_frames - 1'b1 ? 9'd0 : toc_frame + 1'b1;
                if (cue_toc_repeat == 2) begin
                    cue_toc_point <= toc_frame == toc_frames - 1'b1 ? 7'd0 : cue_toc_point + 1'b1;
                    cue_toc_repeat <= 0;
                end else begin
                    cue_toc_repeat <= cue_toc_repeat + 1'b1;
                end
            end else begin
                position <= position + 1'b1;
            end
        end
    end

    // Convert both Q times with one subtractor while the sector payload is sent.
    typedef enum logic [2:0] {MSF_IDLE, MSF_ABSOLUTE, MSF_ABSOLUTE_SAVE,
                              MSF_RELATIVE, MSF_RELATIVE_SAVE} msf_state_t;
    msf_state_t msf_state = MSF_IDLE;
    reg [18:0] relative_time, msf_left;
    reg [7:0] msf_minutes, msf_seconds;
    reg [23:0] q_relative, q_computed_absolute;
    reg [7:0] q_control = 0, q_track = 0, q_index = 0;
    reg q_fixed_time = 0;
    reg [23:0] q_fixed_msf = 0;
    function automatic [7:0] bcd_increment(input [7:0] bcd);
        bcd_increment = bcd + (bcd[3:0] == 9 ? 8'd7 : 8'd1);
    endfunction
    wire cue_toc_track = cue_toc_point < cue_tracks;
    wire [6:0] cue_q_number = !toc ? track_scan_index + 1'b1 : cue_toc_track ? cue_toc_point + 1'b1 : cue_tracks;
    // These values are consumed well after the lookup, during subchannel transmission.
    (* ramstyle = "M10K" *) reg [7:0] frame_bcd_table [0:127];
    (* ramstyle = "M10K" *) reg [7:0] track_bcd_table [0:127];
    reg [7:0] cue_q_bcd, msf_frames;
    initial begin
        for (integer i = 0; i < 128; i = i + 1) begin
            frame_bcd_table[i] = {4'(i / 10), 4'(i % 10)};
            track_bcd_table[i] = {4'(i / 10), 4'(i % 10)};
        end
    end
    always @(posedge clk) begin
        cue_q_bcd <= track_bcd_table[cue_q_number];
        msf_frames <= frame_bcd_table[msf_left[6:0]];
    end
    wire [1:0] cue_q_flags = cue_track[77:76];
    wire [7:0] cue_q_control = 8'h01 | (cue_q_flags[1] ? 8'h00 : 8'h40) |
                              (cue_q_flags[0] ? 8'h20 : 8'h00);
    wire msf_minutes_left = msf_left >= 19'd4500;
    wire [18:0] msf_step = msf_minutes_left ? 19'd4500 : 19'd75;
    wire [18:0] toc_absolute_sector = (cue_toc_track ? scanned_index1 : disc_sectors) + FIRST_LBA;

    always @(posedge clk) begin
        if (start_frame && cue_disc) begin
            relative_time <= toc ? {10'd0, toc_frame} : track_relative_time;
            msf_left <= toc ? toc_absolute_sector : position;
            msf_minutes <= 0;
            msf_seconds <= 0;
            msf_state <= MSF_ABSOLUTE;
            q_control <= !toc || cue_toc_track ? cue_q_control : 8'h01;
            q_track <= toc ? 8'd0 : cue_q_bcd;
            q_fixed_time <= 0;
            if (!toc) begin
                q_index <= {7'd0, !track_before_index1};
            end else if (cue_toc_track) begin
                q_index <= cue_q_bcd;
            end else if (cue_toc_point == cue_tracks) begin
                q_index <= 8'ha0;
                q_fixed_time <= 1;
                q_fixed_msf <= audio_disc ? 24'h010000 : 24'h012000;
            end else if (cue_toc_point == cue_tracks + 1'b1) begin
                q_index <= 8'ha1;
                q_fixed_time <= 1;
                q_fixed_msf <= {cue_q_bcd, 16'd0};
            end else begin
                q_index <= 8'ha2;
            end
        end else if (streaming && !frame_packed) begin
            case (msf_state)
                MSF_ABSOLUTE, MSF_RELATIVE: begin
                    if (msf_left >= 19'd75) begin
                        msf_left <= msf_left - msf_step;
                        if (msf_minutes_left)
                            msf_minutes <= bcd_increment(msf_minutes);
                        else
                            msf_seconds <= bcd_increment(msf_seconds);
                    end else begin
                        msf_state <= msf_state == MSF_ABSOLUTE ? MSF_ABSOLUTE_SAVE : MSF_RELATIVE_SAVE;
                    end
                end
                MSF_ABSOLUTE_SAVE: begin
                    q_computed_absolute <= {msf_minutes, msf_seconds, msf_frames};
                    msf_left <= relative_time;
                    msf_minutes <= 0;
                    msf_seconds <= 0;
                    msf_state <= MSF_RELATIVE;
                end
                MSF_RELATIVE_SAVE: begin
                    q_relative <= {msf_minutes, msf_seconds, msf_frames};
                    msf_state <= MSF_IDLE;
                end
                default: ;
            endcase
        end
    end

    function automatic [15:0] crc_q_term(input [7:0] data);
        reg [15:0] next_crc;
        begin
            next_crc = {data, 8'd0};
            for (integer i = 0; i < 8; i = i + 1)
                next_crc = (next_crc << 1) ^ (next_crc[15] ? 16'h1021 : 16'd0);
            crc_q_term = next_crc;
        end
    endfunction
    reg [15:0] q_crc = 0;
    reg [7:0] q_byte;
    (* ramstyle = "M10K" *) reg [15:0] q_crc_table [0:255];
    reg [15:0] q_crc_lookup;
    initial begin
        for (integer i = 0; i < 256; i = i + 1)
            q_crc_table[i] = crc_q_term(8'(i));
    end
    // Q bytes stay stable between consecutive word enables.
    always @(posedge clk)
        q_crc_lookup <= q_crc_table[q_crc[15:8] ^ q_byte];
    wire [23:0] q_absolute = q_fixed_time ? q_fixed_msf : q_computed_absolute;
    always @* begin
        case (frame_word)
            SECTOR_WORDS + 0: q_byte = q_control;
            SECTOR_WORDS + 1: q_byte = q_track;
            SECTOR_WORDS + 2: q_byte = q_index;
            SECTOR_WORDS + 3: q_byte = q_relative[23:16];
            SECTOR_WORDS + 4: q_byte = q_relative[15:8];
            SECTOR_WORDS + 5: q_byte = q_relative[7:0];
            SECTOR_WORDS + 7: q_byte = q_absolute[23:16];
            SECTOR_WORDS + 8: q_byte = q_absolute[15:8];
            SECTOR_WORDS + 9: q_byte = q_absolute[7:0];
            SECTOR_WORDS + 10: q_byte = ~q_crc[15:8];
            SECTOR_WORDS + 11: q_byte = ~q_crc[7:0];
            default: q_byte = 0;
        endcase
    end

    // Space the words so CDIC can process headers and commit its buffer
    // before the next 75 Hz tick, even when a seek arrives during delivery.
    localparam Q_WORDS = 12;
    wire [10:0] cache_end = frame_packed ? SECTOR_WORDS + Q_WORDS : SECTOR_WORDS;
    wire [11:0] cache_sector_offset = cue_disc ? 12'(file_sector[1:0] * (SECTOR_BYTES / 4))
                                                : 12'(file_sector[1:0] * (PACKED_BYTES / 4));
    wire [1:0] toc_lane = frame_word[1:0];
    always @(posedge clk) begin
        cd_data_valid <= 0;
        delivered <= 0;
        if (!run || media_pending || preparing) begin
            streaming <= 0;
        end else if (start_frame) begin
            streaming <= 1;
            frame_toc <= toc;
            selected_frame_packed <= !cue_disc;
            frame_silence <= !toc && synthetic_gap;
            frame_word <= 0;
            word_clock <= 0;
            q_crc <= 0;
            cache_read_addr <= {group[0], cache_sector_offset};
            toc_read_addr <= 10'd4 + toc_frame * 10'd3;
        end else if (streaming) begin
            word_clock <= word_clock + 1'b1;
            if (&word_clock) begin
                if (frame_word == FRAME_WORDS) begin
                    streaming <= 0;
                    delivered <= 1;
                end else begin
                    frame_word <= frame_word + 1'b1;
                    cd_data_valid <= 1;
                    if (!frame_toc && frame_word < cache_end) begin
                        cd_data <= frame_silence ? 16'd0 : frame_word[0] ? cache_word[15:0] : cache_word[31:16];
                        if (frame_word[0] && frame_word != cache_end - 1'b1)
                            cache_read_addr <= cache_read_addr + 1'b1;
                    end else if (frame_packed) begin
                        cd_data <= 0;
                        if (frame_toc && frame_word >= SECTOR_WORDS && frame_word < SECTOR_WORDS + Q_WORDS) begin
                            cd_data <= {8'd0, toc_word[31 - {toc_lane, 3'b000} -: 8]};
                            if (toc_lane == 2'd3)
                                toc_read_addr <= toc_read_addr + 1'b1;
                        end
                    end else begin
                        cd_data <= {8'd0, q_byte};
                        if (frame_word >= SECTOR_WORDS && frame_word < SECTOR_WORDS + 10)
                            q_crc <= {q_crc[7:0], 8'd0} ^ q_crc_lookup;
                    end
                end
            end
        end
    end
endmodule

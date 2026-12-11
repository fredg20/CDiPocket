`include "bus.svh"
`include "videotypes.svh"

// Pocket APF connections for the CD-i Mono I.
module cdi_pocket_system #(parameter PROBE_ONLY = 0, TRACK_IDENTITY = 0, PHASE_CONTROL = 0, APF_SAVESTATES = 0) (
    input  wire        host_clk,
    input  wire        host_reset_n,
    input  wire [1:0]  region_mode,
    input  wire        autoplay_enabled,
    input  wire        pause_request,
    output wire        pause_busy,
    output wire        paused,
    // Phase write uses clk30 and is accepted only during snapshot_access_ready.
    input  wire        snapshot_phase_write,
    input  wire [43:0] snapshot_phase_data,
    output wire [43:0] snapshot_phase,
    output wire        snapshot_access_ready,
    input  wire        snapshot_copy_start,
    input  wire        snapshot_copy_full,
    input  wire [19:0] snapshot_copy_pages,
    output wire        snapshot_copy_active,
    output wire        snapshot_copy_done,
    output wire        snapshot_copy_error,
    output wire [31:0] snapshot_copy_cycles,
    input  wire        apf_save_request,
    input  wire        apf_load_query,
    input  wire        apf_load_request,
    output wire        apf_state_supported,
    output wire [31:0] apf_state_addr,
    output wire [31:0] apf_state_bytes,
    output wire [3:0]  apf_save_result,
    output wire [3:0]  apf_load_result,
    output wire        apf_state_selected,
    output wire [31:0] apf_state_read_data,
    input  wire        native_snapshot_hold,
    input  wire        native_snapshot_write,
    input  wire [2:0]  native_snapshot_block,
    input  wire [13:0] native_snapshot_addr,
    input  wire [31:0] native_snapshot_data_in,
    output wire        native_snapshot_ready,
    output wire [31:0] native_snapshot_data_out,
    output wire        state_identity_ready,
    output wire [1:0]  state_identity_flags,
    output wire [31:0] state_bios_crc,
    output wire [31:0] state_slave_crc,
    output wire [255:0] state_disc_identity,
    output wire        boot_done,
    output wire        setup_done,
    output wire        running,
    input  wire        rtc_valid,
    input  wire [31:0] rtc_date_bcd,
    input  wire [31:0] rtc_time_bcd,
    input  wire        slot_request_write,
    input  wire [15:0] slot_id,
    input  wire [31:0] slot_size,
    output wire        slot_ok,
    input  wire        slot_request_read,
    input  wire [15:0] slot_read_id,
    output wire        slot_read_ack,
    output wire        slot_read_ok,
    input  wire        slots_complete,
    input  wire        slot_update,
    input  wire [15:0] slot_update_id,
    input  wire [31:0] slot_update_size,
    output wire        target_read,
    output wire        target_getfile,
    output wire        target_openfile,
    output wire [15:0] target_slot,
    output wire [31:0] target_offset,
    output wire [31:0] target_length,
    input  wire        target_done,
    input  wire [2:0]  target_error,
    input  wire [31:0] bridge_addr,
    input  wire        bridge_rd,
    input  wire        bridge_wr,
    input  wire [31:0] bridge_wr_data,
    output wire [2:0]  disc_error,
    output wire        disc_path_selected,
    output wire [31:0] disc_path_rd_data,
    output wire        slave_rom_selected,
    output wire        slave_rom_ready,
    output wire [31:0] slave_rom_rd_data,
    output wire        nvram_selected,
    output wire [31:0] nvram_rd_data,
    output wire [9:0]  nvram_datatable_addr,
    output wire        nvram_datatable_wren,
    input  wire [6:0]  buttons,
    input  wire        analog_pad_connected,
    input  wire [15:0] left_stick,
    output wire [23:0] video_rgb,
    output wire        video_rgb_clock,
    output wire        video_rgb_clock_90,
    output wire        video_hs,
    output wire        video_vs,
    output wire        video_de,
    output wire        video_skip,
    output wire        audio_mclk,
    output wire        audio_dac,
    output wire        audio_lrck,
    output wire [12:0] dram_a,
    output wire [1:0]  dram_ba,
    inout  wire [15:0] dram_dq,
    output wire [1:0]  dram_dqm,
    output wire        dram_clk,
    output wire        dram_cke,
    output wire        dram_ras_n,
    output wire        dram_cas_n,
    output wire        dram_we_n,
    output  wire    [21:16] cram0_a,
    inout   wire    [15:0]  cram0_dq,
    input   wire            cram0_wait,
    output  wire            cram0_clk,
    output  wire            cram0_adv_n,
    output  wire            cram0_cre,
    output  wire            cram0_ce0_n,
    output  wire            cram0_ce1_n,
    output  wire            cram0_oe_n,
    output  wire            cram0_we_n,
    output  wire            cram0_ub_n,
    output  wire            cram0_lb_n,
    output  wire    [21:16] cram1_a,
    inout   wire    [15:0]  cram1_dq,
    input   wire            cram1_wait,
    output  wire            cram1_clk,
    output  wire            cram1_adv_n,
    output  wire            cram1_cre,
    output  wire            cram1_ce0_n,
    output  wire            cram1_ce1_n,
    output  wire            cram1_oe_n,
    output  wire            cram1_we_n,
    output  wire            cram1_ub_n,
    output  wire            cram1_lb_n
);
    localparam SDRAM_TEST = PROBE_ONLY == 2;
    localparam DVC_ROM_TEST = PROBE_ONLY == 3;
    wire clk30, clk30_phase, clk_audio, pll_locked;
    altera_pll #(
        .fractional_vco_multiplier("true"), .reference_clock_frequency("74.25 MHz"),
        .operation_mode("normal"), .number_of_clocks(3),
        .output_clock_frequency0("30.0 MHz"), .phase_shift0("0 ps"), .duty_cycle0(50),
        .output_clock_frequency1("30.0 MHz"), .phase_shift1("8333 ps"), .duty_cycle1(50),
        .output_clock_frequency2("6.615384 MHz"), .phase_shift2("0 ps"), .duty_cycle2(50),
        .pll_type("General"), .pll_subtype("General")
    ) cdi_pll (
        .refclk(host_clk), .rst(1'b0), .outclk({clk_audio, clk30_phase, clk30}),
        .locked(pll_locked), .fbclk(1'b0), .fboutclk()
    );

    wire clk_mpeg, mpeg_locked, mpeg_locked_cdi;
    altera_pll #(
        .fractional_vco_multiplier("true"), .reference_clock_frequency("74.25 MHz"),
        .operation_mode("normal"), .number_of_clocks(1),
        .output_clock_frequency0("60.0 MHz"), .phase_shift0("0 ps"), .duty_cycle0(50),
        .pll_type("General"), .pll_subtype("General")
    ) dvc_pll (
        .refclk(host_clk), .rst(1'b0), .outclk(clk_mpeg),
        .locked(mpeg_locked), .fbclk(1'b0), .fboutclk()
    );

    synch_3 lock_mpeg(.i(mpeg_locked), .o(mpeg_locked_cdi), .clk(clk30));

    wire pll_locked_cdi, reset_n_cdi, sdram_initialized;
    reg [1:0] region_mode_boot = 0;
    wire [1:0] region_mode_cdi;
    reg autoplay_boot = 1'b1;
    wire autoplay_boot_cdi;
    reg  region_ntsc_boot = 0;
    wire region_setting_changed = region_mode != region_mode_boot;
    wire asset_write = slot_request_write && (!pause_busy || !host_reset_n);
    reg reset_request_host = 0, reset_request_seen = 0;
    reg restart_autoplay_host = 0;
    wire reset_request_sync_cdi, restart_autoplay_cdi;
    reg reset_request_cdi = 0;
    wire host_restart = reset_request_cdi != reset_request_seen;
    wire [6:0] cdi_buttons;
    wire cdi_analog_pad_connected;
    wire [15:0] cdi_left_stick;
    synch_3 lock_main(.i(pll_locked), .o(pll_locked_cdi), .clk(clk30));
    synch_3 mem_setup(.i(sdram_initialized), .o(boot_done), .clk(host_clk));
    synch_3 reset_cdc(.i(host_reset_n), .o(reset_n_cdi), .clk(clk30));
    synch_3 #(2) reset_request_sync(.i({reset_request_host, restart_autoplay_host}),
                                    .o({reset_request_sync_cdi, restart_autoplay_cdi}), .clk(clk30));
    synch_3 #(2) region_cdc(.i(region_mode_boot), .o(region_mode_cdi), .clk(clk30));
    synch_3 autoplay_cdc(.i(autoplay_boot), .o(autoplay_boot_cdi), .clk(clk30));
    synch_3 #(7) pad_cdc(.i(buttons), .o(cdi_buttons), .clk(clk30));
    synch_3 #(17) stick_cdc(.i({analog_pad_connected, left_stick}),
                           .o({cdi_analog_pad_connected, cdi_left_stick}), .clk(clk30));

    always @(posedge host_clk) begin
        // APF can write the same menu value repeatedly. Restart when it changes.
        if ((!host_reset_n || region_setting_changed) && !pause_busy)
            region_mode_boot <= region_mode;
        // Apply the saved preference before Reset Exit.
        if (!host_reset_n)
            autoplay_boot <= autoplay_enabled;
        if (host_reset_n && region_setting_changed && !pause_busy) begin
            reset_request_host <= !reset_request_host;
            restart_autoplay_host <= autoplay_enabled;
        end
    end

    wire slave_ok, slave_error, slave_ready_cdi, slave_error_cdi;
    reg [13:0] slave_byte = 0;
    reg         slave_worm_wr = 0, slave_populated = 0;
    reg [12:0]  slave_worm_adr;
    wire [7:0]  slave_worm_data;
    wire [31:0] slave_rom_crc;
    cdi_slave_rom #(.TRACK_IDENTITY(TRACK_IDENTITY)) slave_rom (
        .clk(host_clk), .request_write(asset_write), .request_id(slot_id),
        .request_size(slot_size), .request_ok(slave_ok), .all_complete(slots_complete),
        .bridge_addr(bridge_addr), .bridge_wr(bridge_wr), .bridge_wr_data(bridge_wr_data),
        .bridge_rd(bridge_rd), .bridge_hit(slave_rom_selected), .bridge_rd_data(slave_rom_rd_data),
        .core_clk(clk30), .core_addr(slave_byte[12:0]), .core_accept(slave_worm_wr), .core_data(slave_worm_data),
        .rom_ready(slave_rom_ready), .rom_error(slave_error), .rom_crc(slave_rom_crc)
    );
    synch_3 slave_ready_sync(.i(slave_rom_ready), .o(slave_ready_cdi), .clk(clk30));
    synch_3 slave_error_sync(.i(slave_error), .o(slave_error_cdi), .clk(clk30));

    always @(posedge clk30) begin
        slave_worm_wr <= slave_ready_cdi && !slave_byte[13];
        if (slave_ready_cdi && !slave_byte[13]) begin
            slave_worm_adr <= slave_byte[12:0];
            slave_byte <= slave_byte + 1'b1;
        end
        if (slave_worm_wr && slave_worm_adr == 13'h1FFF)
            slave_populated <= 1;
    end

    wire bios_ok, bios_ready, bios_error;
    wire [2:0] bios_error_code;
    wire [24:0] boot_addr, cdi_addr;
    wire [15:0] boot_din, cdi_din, mem_out;
    wire boot_rd, boot_wr, mem_busy, mem_valid;
    wire [24:0] test_addr;
    wire [15:0] test_din;
    wire test_rd, test_wr;
    wire cdi_rd, cdi_wr, cdi_word, cdi_burst, cdi_refresh;
    wire nvram_ready, nvram_idle_cdi, nvram_slot_ok;
    wire [12:0] nvram_addr;
    wire [7:0] nvram_restore_data, nvram_backup_data;
    wire nvram_restore_write;
    reg [7:0] refresh_timer = 0;
    wire dvc_ok, dvc_ready, dvc_error, dvc_rd, dvc_wr;
    wire dvc_slot_write = !PROBE_ONLY && asset_write && slot_id == 16'd5;
    wire dvc_transfer = !APF_SAVESTATES && dvc_slot_write && slot_size != 0;
    reg dvc_requested_host = 0;
    wire dvc_requested_cdi;
    always @(posedge host_clk) begin
        if (dvc_transfer) dvc_requested_host <= 1;
    end
    synch_3 dvc_requested_sync(.i(dvc_requested_host), .o(dvc_requested_cdi), .clk(clk30));

    wire [24:0] dvc_addr;
    wire [15:0] dvc_din;
    wire dvc_mem_selected = dvc_rd || dvc_wr;
    reg dvc_read_owner = 0;
    always @(posedge clk30) begin
        if (boot_rd || dvc_rd)
            dvc_read_owner <= dvc_rd;
    end
    wire roms_ready = bios_ready && (DVC_ROM_TEST || (slave_populated && !slave_error_cdi)) &&
                      (!dvc_requested_cdi || dvc_ready);
    wire boot_error = bios_error || (!DVC_ROM_TEST && slave_error_cdi) || dvc_error;
    wire disc_prefers_ntsc, disc_region_valid;
    wire cd_img_mounted;
    wire [31:0] bios_crc;
    // Magnavox CD-i 200 BIOS used by the Mono I release.
    wire cdi200_play_rom = bios_ready && bios_crc == 32'hbe9a65b9;
    wire initial_media_ready, startup_disc_playable, playable_disc_loaded;
    reg boot_media_seen = 0;
    reg autoplay_allowed = 1;
    wire reinsert_playable_disc = host_restart && restart_autoplay_cdi && cdi200_play_rom && playable_disc_loaded;
    wire autoplay_startup = startup_disc_playable && autoplay_allowed;
    wire play_direct = roms_ready && autoplay_startup && cdi200_play_rom;
    wire play_pending, play_applied;
    reg auto_region_locked = 0;
    reg [7:0] reset_ticks = 0;
    wire auto_region_change = region_mode_cdi == 2 && !auto_region_locked && disc_region_valid &&
                              disc_prefers_ntsc != region_ntsc_boot;
    wire restart = host_restart || auto_region_change;
    wire run = !PROBE_ONLY && reset_n_cdi && roms_ready && nvram_idle_cdi && boot_media_seen &&
               !restart && reset_ticks == 0 && !play_pending && (!dvc_ready || mpeg_locked_cdi);

    // Hold the player in reset while the region setting settles. APF and
    // the NVRAM loader stay active so the selected disc can be remounted.
    always @(posedge clk30) begin
        // Let the associated autoplay flag settle before consuming the request.
        reset_request_cdi <= reset_request_sync_cdi;
        reset_request_seen <= reset_request_cdi;
        boot_media_seen <= initial_media_ready;
        // The player can reset itself during startup. Keep the selected
        // boot path until a Pocket reset or region change.
        if (!reset_n_cdi)
            autoplay_allowed <= autoplay_boot_cdi;
        else if (host_restart)
            autoplay_allowed <= reinsert_playable_disc;
        // Select the Auto region on the first mount after a reset. A later
        // disc swap must leave the player running, even if the filenames differ.
        if (!reset_n_cdi || host_restart)
            auto_region_locked <= 0;
        else if (cd_img_mounted && disc_region_valid)
            auto_region_locked <= 1;
        if (!reset_n_cdi || restart || reset_ticks != 0)
            region_ntsc_boot <= region_mode_cdi == 1 ||
                                (region_mode_cdi == 2 && disc_region_valid && disc_prefers_ntsc);
        if (!reset_n_cdi)
            reset_ticks <= 0;
        else if (restart)
            reset_ticks <= 8'hff;
        else if (reset_ticks != 0)
            reset_ticks <= reset_ticks - 1'b1;
    end
    wire refresh_due = !run && refresh_timer == 8'd199;

    always @(posedge clk30) begin
        if (run || (refresh_due && !mem_busy)) refresh_timer <= 0;
        else if (!refresh_due) refresh_timer <= refresh_timer + 1'b1;
    end
    wire assets_done;
    synch_3 assets_sync(.i(roms_ready || boot_error), .o(assets_done), .clk(host_clk));
    assign setup_done = SDRAM_TEST ? boot_done : slots_complete && assets_done && nvram_ready;
    // The APF can display the diagnostic even when the emulated CPUs stay in reset.
    assign running = host_reset_n;
    wire disc_slot_ok;
    assign slot_ok = bios_ok || slave_ok || nvram_slot_ok || dvc_ok || disc_slot_ok ||
                     (dvc_slot_write && slot_size == 0);

    // The host sends the wall clock once, before Reset Exit. Keep it stable
    // across the emulated machine's resets. APF holds rtc_valid and the date
    // long enough for a pending update to take effect after pause release.
    reg [55:0] rtc_host = 56'h06940101000000;
    wire [55:0] rtc_cdi;
    always @(posedge host_clk) begin
        if (rtc_valid && !pause_busy)
            rtc_host <= {4'b0, rtc_time_bcd[27:24], rtc_date_bcd[23:0], rtc_time_bcd[23:0]};
    end
    synch_3 #(56) rtc_sync(.i(rtc_host), .o(rtc_cdi), .clk(clk30));

    cdi_bios_loader #(
        .SLOT_ID(DVC_ROM_TEST ? 16'd5 : 16'd0),
        .BRIDGE_BASE(DVC_ROM_TEST ? 32'h16000000 : 32'h11000000),
        .PHYSICAL_BASE(DVC_ROM_TEST ? 25'h0480000 : 25'h0400000),
        .ROM_BYTES(DVC_ROM_TEST ? 131072 : 524288),
        .PLAY_ROM(!PROBE_ONLY)
    ) bios (
        .host_clk(host_clk), .host_request(asset_write), .host_slot(slot_id),
        .host_size(slot_size), .host_ok(bios_ok), .host_complete(slots_complete),
        .bridge_addr(bridge_addr), .bridge_wr(bridge_wr), .bridge_data(bridge_wr_data),
        .clk(clk30), .reset(!pll_locked_cdi), .busy(mem_busy || dvc_mem_selected), .refresh_due(refresh_due),
        .mem_data(mem_out), .mem_valid(mem_valid && !dvc_read_owner), .address(boot_addr), .write_word(boot_din),
        .wr(boot_wr), .rd(boot_rd), .ready(bios_ready), .error(bios_error), .error_code(bios_error_code),
        .rom_crc(bios_crc), .play_direct, .play_selected(boot_media_seen), .play_pending, .play_applied
    );

    generate if (!PROBE_ONLY && !APF_SAVESTATES) begin : optional_dvc
        cdi_bios_loader #(
            .SLOT_ID(16'd5), .BRIDGE_BASE(32'h16000000), .PHYSICAL_BASE(25'h0480000), .ROM_BYTES(131072)
        ) dvc_rom (
            .host_clk, .host_request(dvc_transfer), .host_slot(slot_id),
            .host_size(slot_size), .host_ok(dvc_ok), .host_complete(slots_complete),
            .bridge_addr, .bridge_wr, .bridge_data(bridge_wr_data),
            .clk(clk30), .reset(!pll_locked_cdi), .busy(mem_busy), .refresh_due,
            .mem_data(mem_out), .mem_valid(mem_valid && dvc_read_owner),
            .address(dvc_addr), .write_word(dvc_din), .wr(dvc_wr), .rd(dvc_rd),
            .ready(dvc_ready), .error(dvc_error), .error_code(), .rom_crc(),
            .play_direct(1'b0), .play_selected(1'b0), .play_pending(), .play_applied()
        );
    end else begin : no_optional_dvc
        assign {dvc_ready, dvc_error, dvc_rd, dvc_wr, dvc_addr, dvc_din} = '0;
        assign dvc_ok = APF_SAVESTATES && dvc_slot_write;
    end endgenerate

    wire pause_sdram_owner, pause_sdram_refresh;
    wire image_active, image_hold, image_write, image_phase_write, native_ready;
    wire [2:0] image_block;
    wire [13:0] image_addr;
    wire [31:0] image_data;
    wire [43:0] image_phase_data;
    wire selected_hold = image_active ? image_hold : native_snapshot_hold;
    wire selected_write = image_active ? image_write : native_snapshot_write;
    wire [2:0] selected_block = image_active ? image_block : native_snapshot_block;
    wire [13:0] selected_addr = image_active ? image_addr : native_snapshot_addr;
    wire [31:0] selected_data = image_active ? image_data : native_snapshot_data_in;
    // Hold the selected port across memory cycles and refresh. Only accept
    // writes once the pause sequencer and the selected port both grant access.
    wire native_access = selected_hold && pause_sdram_owner;
    wire [2:0] native_machine_select = {3{native_access}} &
        {selected_block == 3'd2, selected_block == 3'd1, selected_block == 3'd0};
    wire native_disc = selected_block == 3'd3;
    wire native_peripheral = selected_block == 3'd4;
    wire native_nvram = selected_block == 3'd5;
    wire native_store = selected_write && native_ready;
    wire [31:0] native_read_data;
    assign native_snapshot_ready = native_ready && !image_active;
    assign native_snapshot_data_out = image_active ? 32'd0 : native_read_data;
    wire [31:0] disc_snapshot_data;
    wire disc_snapshot_ready;
    wire snapshot_memory_read, snapshot_memory_write;
    wire [24:0] snapshot_memory_addr;
    wire [15:0] snapshot_memory_data;
    wire apf_pause, apf_protect_media, apf_image_start, apf_image_restore, restore_commit;
    wire apf_memory_read, apf_memory_write;
    wire [24:0] apf_memory_addr;
    wire [15:0] apf_memory_data;
    wire apf_memory_select = apf_memory_read || apf_memory_write;
    reg apf_memory_owner = 0;
    always @(posedge clk30) if (!mem_busy) apf_memory_owner <= apf_memory_select;
    wire cdi_memory_busy = mem_busy && !apf_memory_owner;
    wire cdi_memory_stall = apf_memory_select || (apf_memory_owner && mem_busy);

    generate if (APF_SAVESTATES) begin : native_apf
        cdi_savestate_apf transfer (
            .host_clk, .host_reset_n, .available(state_identity_ready && !pause_request),
            .pause_busy, .paused, .pause_request(apf_pause), .protect_restore_media(apf_protect_media),
            .save_request(apf_save_request), .load_query(apf_load_query), .load_request(apf_load_request),
            .supported(apf_state_supported), .blob_addr(apf_state_addr), .blob_bytes(apf_state_bytes),
            .save_ack(apf_save_result[0]), .save_busy(apf_save_result[1]),
            .save_ok(apf_save_result[2]), .save_error(apf_save_result[3]),
            .load_ack(apf_load_result[0]), .load_busy(apf_load_result[1]),
            .load_ok(apf_load_result[2]), .load_error(apf_load_result[3]),
            .bridge_addr, .bridge_wr, .bridge_rd, .bridge_data(bridge_wr_data),
            .bridge_selected(apf_state_selected), .bridge_read_data(apf_state_read_data),
            .image_start(apf_image_start), .image_restore(apf_image_restore),
            .image_done(snapshot_copy_done), .image_error(snapshot_copy_error),
            .clk(clk30), .reset(!run), .grant(run && !cdi_refresh && !image_active),
            .memory_busy(mem_busy), .memory_valid(mem_valid && apf_memory_owner), .memory_data(mem_out),
            .memory_addr(apf_memory_addr), .memory_read(apf_memory_read), .memory_write(apf_memory_write),
            .memory_write_data(apf_memory_data)
        );
    end else begin : no_native_apf
        assign {apf_pause, apf_protect_media, apf_image_start, apf_image_restore} = '0;
        assign {apf_state_supported, apf_state_addr, apf_state_bytes, apf_state_selected, apf_state_read_data} = '0;
        assign apf_save_result = {apf_save_request, 2'd0, apf_save_request};
        assign apf_load_result = {apf_load_request, 2'd0, apf_load_request};
        assign {apf_memory_read, apf_memory_write, apf_memory_addr, apf_memory_data} = '0;
    end endgenerate

    generate if (PHASE_CONTROL && !SDRAM_TEST) begin : snapshot_copy
        wire start_copy, copy_full, copy_restore, copy_done, copy_error;
        wire [9:0] first_page, page_count;
        wire copy_reset = !pll_locked_cdi || !run;
        wire image_identity_ready;
        wire [1:0] image_flags;
        wire [31:0] image_boot0, image_boot1;
        wire [255:0] image_disc;
        synch_3 #(323) identity_for_image (.clk(clk30),
            .i({state_identity_ready, state_identity_flags, state_bios_crc, state_slave_crc, state_disc_identity}),
            .o({image_identity_ready, image_flags, image_boot0, image_boot1, image_disc}));
        cdi_savestate_copy_command command (
            .host_clk, .host_reset_n, .host_start(apf_image_start || (snapshot_copy_start && pause_request && !apf_pause)),
            .host_full(snapshot_copy_full || apf_image_start), .host_restore(apf_image_restore), .host_pages(snapshot_copy_pages),
            .host_active(snapshot_copy_active), .host_done(snapshot_copy_done),
            .host_error(snapshot_copy_error), .host_cycles(snapshot_copy_cycles),
            .clk(clk30), .reset(copy_reset), .owner(pause_sdram_owner),
            .copy_start(start_copy), .copy_full, .copy_restore, .copy_first_page(first_page), .copy_page_count(page_count),
            .copy_done, .copy_error
        );
        cdi_savestate_image staged_file (
            .clk(clk30), .reset(copy_reset), .owner(pause_sdram_owner), .grant(snapshot_access_ready),
            .start(start_copy), .full_image(copy_full), .restore(copy_restore),
            .uploaded_bytes(apf_state_bytes),
            .first_page, .page_count, .active(image_active), .done(copy_done), .error(copy_error), .restore_commit,
            .identity_ready(image_identity_ready), .machine_flags(image_flags),
            .boot0_crc(image_boot0), .boot1_crc(image_boot1), .disc_id(image_disc),
            .phase(snapshot_phase), .phase_write(image_phase_write), .phase_data(image_phase_data),
            .native_hold(image_hold), .native_write(image_write), .native_block(image_block),
            .native_addr(image_addr), .native_data_in(image_data), .native_data_out(native_read_data), .native_ready,
            .memory_busy(mem_busy), .memory_valid(mem_valid), .memory_data(mem_out),
            .memory_addr(snapshot_memory_addr), .memory_read(snapshot_memory_read), .memory_write(snapshot_memory_write),
            .memory_write_data(snapshot_memory_data)
        );
    end else begin : no_snapshot_copy
        assign {snapshot_copy_active, snapshot_copy_done, snapshot_copy_error, snapshot_copy_cycles} = '0;
        assign {snapshot_memory_read, snapshot_memory_write, snapshot_memory_addr, snapshot_memory_data} = '0;
        assign {image_active, image_hold, image_write, image_block, image_addr, image_data,
                image_phase_write, image_phase_data, restore_commit} = '0;
    end endgenerate

    cdi_pocket_sdram sdram (
        .clk(clk30), .reset(!pll_locked_cdi),
        .addr(SDRAM_TEST ? test_addr : apf_memory_select ? apf_memory_addr : run ? (pause_sdram_owner ? snapshot_memory_addr : cdi_addr) :
              dvc_mem_selected ? dvc_addr : boot_addr),
        .din(SDRAM_TEST ? test_din : apf_memory_select ? apf_memory_data : run ? (pause_sdram_owner ? snapshot_memory_data : cdi_din) :
             dvc_mem_selected ? dvc_din : boot_din),
        .rd(apf_memory_select ? apf_memory_read : run ? (pause_sdram_owner ? pause_sdram_refresh || snapshot_memory_read : cdi_rd) :
                   (SDRAM_TEST ? test_rd : boot_rd || dvc_rd) || refresh_due),
        .wr(SDRAM_TEST ? test_wr : apf_memory_select ? apf_memory_write :
            run ? (pause_sdram_owner ? snapshot_memory_write : cdi_wr) : boot_wr || dvc_wr),
        .word_access(!run || pause_sdram_owner || apf_memory_select || cdi_word),
        .burst(SDRAM_TEST ? test_rd : apf_memory_select ? apf_memory_read :
               run ? (pause_sdram_owner ? snapshot_memory_read : cdi_burst) : boot_rd || dvc_rd),
        .refresh(!apf_memory_select && (run ? (pause_sdram_owner ? pause_sdram_refresh : cdi_refresh) : refresh_due)),
        .dout(mem_out), .busy(mem_busy), .burstdata_valid(mem_valid), .initialized(sdram_initialized),
        .dram_a, .dram_ba, .dram_dq, .dram_dqm, .dram_clk, .dram_cke,
        .dram_ras_n, .dram_cas_n, .dram_we_n
    );

    wire hblank, vblank, hsync, vsync;
    wire even_field, interlaced;
    wire [1:0] next_scaler_slot;
    wire signed [15:0] audio_left, audio_right;
    wire av_paused;
    wire pause_media, media_quiet;
    wire disc_update, media_selection_pending;
    wire [15:0] disc_update_id;
    wire [31:0] disc_update_size;
    reg disc_slots_complete = 0;
    always @(posedge host_clk) if (!pause_busy) disc_slots_complete <= slots_complete;
    rgb888_s rgb;

    wire [31:0] cd_seek_lba;
    wire [15:0] cd_data;
    wire cd_seek_lba_valid, cd_data_valid, cd_sector_tick, cd_sector_delivered;
    wire cd_stop_sector_delivery, cd_img_mount, cd_audio_disc;
    wire disc_identity_ready;
    cdi_pocket_disc #(.TRACK_IDENTITY(TRACK_IDENTITY), .CDIP_ONLY(APF_SAVESTATES)) disc (
        .host_clk, .host_ready(host_reset_n),
        .slot_request_write(asset_write), .slot_id, .slot_write_ok(disc_slot_ok),
        .slots_complete(pause_busy ? disc_slots_complete : slots_complete),
        .slot_update(disc_update), .slot_update_id(disc_update_id), .slot_update_size(disc_update_size),
        .media_selection_pending(media_selection_pending && !apf_protect_media),
        .bridge_rd, .bridge_wr, .bridge_addr, .bridge_data(bridge_wr_data),
        .path_selected(disc_path_selected), .path_rd_data(disc_path_rd_data),
        .target_read, .target_getfile, .target_openfile, .target_slot,
        .target_offset, .target_length, .target_done, .target_error, .disc_error,
        .identity_valid(disc_identity_ready), .disc_identity(state_disc_identity),
        .clk(clk30), .run, .pause_request(pause_media), .pause_quiet(media_quiet),
        .snapshot_hold(native_access && native_disc), .snapshot_write(native_store), .snapshot_addr(selected_addr),
        .snapshot_data_in(selected_data), .snapshot_data_out(disc_snapshot_data), .snapshot_ready(disc_snapshot_ready),
        .reinsert_playable_disc, .sector_tick(cd_sector_tick), .seek_lba(cd_seek_lba),
        .seek(cd_seek_lba_valid), .stop(cd_stop_sector_delivery),
        .mount(cd_img_mount), .mounted(cd_img_mounted), .audio_disc(cd_audio_disc), .cd_data, .cd_data_valid,
        .initial_media_ready, .startup_disc_playable, .playable_disc_loaded,
        .disc_prefers_ntsc, .disc_region_valid, .delivered(cd_sector_delivered)
    );

    generate if (TRACK_IDENTITY) begin : state_identification
        wire roms_identified, applied_region_request;
        synch_3 applied_region_sync (.clk(host_clk), .i(reset_request_seen), .o(applied_region_request));
        synch_3 #(67) context_sync (.clk(host_clk),
            .i({run && slave_populated,
                play_applied, region_ntsc_boot, bios_crc, slave_rom_crc}),
            .o({roms_identified, state_identity_flags, state_bios_crc, state_slave_crc}));
        assign state_identity_ready = host_reset_n && !asset_write && !region_setting_changed &&
                                      applied_region_request == reset_request_host &&
                                      (region_mode_boot[1] || state_identity_flags[0] == region_mode_boot[0]) &&
                                      roms_identified && disc_identity_ready;
    end else begin : no_state_identification
        assign {state_identity_ready, state_identity_flags, state_bios_crc, state_slave_crc} = '0;
    end endgenerate

    generate if (SDRAM_TEST) begin : ram_test
        assign cd_seek_lba = 0;
        assign cd_seek_lba_valid = 0;
        assign cd_sector_tick = 0;
        assign cd_stop_sector_delivery = 0;
        wire done, row_match;
        wire [3:0] row;
        wire [24:0] shown_addr;
        wire [15:0] expected, early, observed, late;
        cdi_sdram_test test_engine (
            .clk(clk30), .reset(!sdram_initialized), .busy(mem_busy),
            .refresh_due(refresh_due), .mem_valid(mem_valid), .mem_out(mem_out), .raw_dq(dram_dq),
            .address(test_addr), .write_word(test_din), .rd(test_rd), .wr(test_wr), .done(done),
            .display_row(row), .display_address(shown_addr), .display_expected(expected),
            .display_early(early), .display_read(observed), .display_late(late), .display_match(row_match)
        );
        cdi_sdram_test_screen screen (
            .clk(clk30), .hblank(hblank), .vblank(vblank), .done(done), .row(row),
            .address(shown_addr), .expected(expected), .early(early),
            .observed(observed), .late(late), .match_word(row_match), .rgb(rgb)
        );
    end else begin : no_ram_test
        assign {test_addr, test_din, test_rd, test_wr} = '0;
    end endgenerate

    generate if (PROBE_ONLY) begin : probe
        // Same clocks, physical SDRAM and ROM loaders as the main core, with
        // the CD-i devices held out of the design for a short diagnostic build.
        assign {cram0_a, cram1_a, cram0_clk, cram1_clk, cram0_cre, cram1_cre} = '0;
        assign {cram0_dq, cram1_dq} = 'z;
        assign {cram0_adv_n, cram0_ce0_n, cram0_ce1_n, cram0_oe_n,
                cram0_we_n, cram0_ub_n, cram0_lb_n} = '1;
        assign {cram1_adv_n, cram1_ce0_n, cram1_ce1_n, cram1_oe_n,
                cram1_we_n, cram1_ub_n, cram1_lb_n} = '1;
        assign {cdi_addr, cdi_din, cdi_rd, cdi_wr, cdi_word, cdi_burst, cdi_refresh} = '0;
        assign {even_field, interlaced, next_scaler_slot} = '0;
        assign {audio_left, audio_right} = 32'd0;
        assign av_paused = 0;
        assign snapshot_phase = '0;
        assign snapshot_access_ready = 0;
        assign {native_ready, native_read_data} = '0;
        assign {pause_busy, paused, pause_media, pause_sdram_owner, pause_sdram_refresh, media_selection_pending} = '0;
        assign {disc_update, disc_update_id, disc_update_size} = {slot_update, slot_update_id, slot_update_size};
        assign {nvram_ready, nvram_idle_cdi} = 2'b11;
        assign {nvram_slot_ok, nvram_selected, nvram_rd_data} = '0;
        assign {nvram_datatable_addr, nvram_datatable_wren} = '0;
        assign slot_read_ack = slot_request_read;
        assign slot_read_ok = 1'b1;
        if (!SDRAM_TEST) assign rgb = '0;
        video_timing timing (
            .clk(clk30), .reset(1'b0), .sm(1'b0), .cf(1'b1), .st(1'b0),
            .cm(1'b0), .fd(1'b0), .hblank(hblank), .vblank(vblank),
            .hsync(hsync), .vsync(vsync), .mode_stable()
        );
    end else begin : console
    wire nvram_read_ack, nvram_read_ok;
    assign slot_read_ack = slot_request_read && (slot_read_id != 16'd3 || nvram_read_ack);
    assign slot_read_ok = slot_read_id != 16'd3 || nvram_read_ok;
    cdi_pocket_nvram nvram (
        .host_clk, .host_reset_n, .slot_write(asset_write), .slot_write_id(slot_id),
        .slot_size, .slot_write_ok(nvram_slot_ok), .slots_complete,
        .slot_read(slot_request_read), .slot_read_id,
        .slot_read_ack(nvram_read_ack), .slot_read_ok(nvram_read_ok), .ready(nvram_ready),
        .datatable_addr(nvram_datatable_addr), .datatable_wren(nvram_datatable_wren),
        .bridge_addr, .bridge_rd, .bridge_wr, .bridge_wr_data,
        .bridge_hit(nvram_selected), .bridge_rd_data(nvram_rd_data),
        .clk(clk30), .core_idle(nvram_idle_cdi), .nvram_addr,
        .nvram_restore_data, .nvram_restore_write, .nvram_backup_data
    );

    ddr_if frame_ddr();
    wire [21:16] psram_a;
    wire [1:0] psram_ce_n;
    wire [3:0] psram_byte_n;
    wire psram_clk, psram_adv_n, psram_cre, psram_oe_n, psram_we_n;
    cdi_dvc_psram_burst frame_memory (
        .clk(clk_mpeg), .addr(frame_ddr.addr[20:0]), .read(frame_ddr.read),
        .write(frame_ddr.write), .burst_count(frame_ddr.burstcnt), .write_data(frame_ddr.wdata),
        .byte_enable(frame_ddr.byteenable), .busy(frame_ddr.busy), .read_data(frame_ddr.rdata),
        .read_valid(frame_ddr.rdata_ready), .trace_read(), .trace_write(),
        .trace_busy(), .ram_a(psram_a), .ram0_dq(cram0_dq), .ram1_dq(cram1_dq),
        .ram_wait({cram1_wait, cram0_wait}), .ram_clk(psram_clk), .ram_adv_n(psram_adv_n),
        .ram_cre(psram_cre), .ram_ce_n(psram_ce_n), .ram_oe_n(psram_oe_n),
        .ram_we_n(psram_we_n), .ram_byte_n(psram_byte_n)
    );
    assign cram0_a = psram_a, cram1_a = psram_a;
    assign cram0_clk = psram_clk, cram1_clk = psram_clk;
    assign cram0_adv_n = psram_adv_n, cram1_adv_n = psram_adv_n;
    assign cram0_cre = psram_cre, cram1_cre = psram_cre;
    assign cram0_oe_n = psram_oe_n, cram1_oe_n = psram_oe_n;
    assign cram0_we_n = psram_we_n, cram1_we_n = psram_we_n;
    assign cram0_ce0_n = psram_ce_n[0], cram1_ce0_n = psram_ce_n[1];
    assign cram0_ce1_n = 1'b1, cram1_ce1_n = 1'b1;
    assign {cram1_ub_n, cram1_lb_n, cram0_ub_n, cram0_lb_n} = psram_byte_n;
    bytestream pad_tx(), slave_tx_unused(), aux_tx_unused(), aux_rx_unused();
    assign aux_rx_unused.write = 0;
    assign aux_rx_unused.data = 0;
    wire slave_rts;
    wire [15:0] joystick = {9'b0, cdi_buttons[6:4], cdi_buttons[0], cdi_buttons[1],
                            cdi_buttons[2], cdi_buttons[3]};
    // Convert both APF axes from unsigned (center 0x80) to signed CD-i deltas.
    wire [15:0] analog_joystick = cdi_analog_pad_connected ? (cdi_left_stick ^ 16'h8080) : 16'd0;
    wire av_step, machine_reset;
    wire peripheral_snapshot_access = native_access && native_peripheral && !av_step && !machine_reset;
    wire [8:0] peripheral_snapshot_addr = selected_addr[8:0];
    wire pointer_selected = peripheral_snapshot_addr[8:2] == 7'h47;
    wire [31:0] pointer_snapshot_data, machine_peripheral_data, machine_native_data;
    wire [31:0] peripheral_snapshot_data_out = pointer_selected ? pointer_snapshot_data : machine_peripheral_data;
    wire access_snapshot_nvram = native_access && native_nvram && nvram_idle_cdi;
    assign native_ready = native_access && snapshot_access_ready && !machine_reset &&
        selected_block <= 3'd5 && (!native_disc || disc_snapshot_ready) && (!native_nvram || nvram_idle_cdi);
    assign native_read_data = !native_access ? 32'd0 :
        native_disc ? disc_snapshot_data : native_nvram ? {24'd0, nvram_backup_data} :
        native_peripheral ? peripheral_snapshot_data_out : machine_native_data;
    pointing_device pad (
        .clk(clk30), .enable(av_step), .mister_joystick(joystick), .mister_joystick_analog(analog_joystick),
        .mister_mouse(25'd0), .rts(slave_rts), .overclock(1'b0), .speed_setting(3'd1),
        .snapshot_write(peripheral_snapshot_access && pointer_selected && native_store),
        .snapshot_addr(peripheral_snapshot_addr[1:0]), .snapshot_data_in(selected_data),
        .snapshot_data_out(pointer_snapshot_data),
        .serial_out(pad_tx)
    );

    wire pause_clients, cpu_quiet, cdic_quiet, cdic_sector_quiet, pause_av;
    wire pause_phase, phase_ready, phase_running, phase_load;
    cdi_pocket_pause_control pause_control (
        .host_clk, .host_reset_n, .host_request(pause_request || apf_pause), .host_busy(pause_busy), .host_paused(paused),
        .region_pending(region_setting_changed), .slot_write(slot_request_write),
        .slot_update, .slot_update_id, .slot_update_size, .disc_update, .disc_update_id, .disc_update_size,
        .media_selection_pending,
        .clk(clk30), .reset(machine_reset), .pause_allowed(!dvc_requested_cdi && !dvc_ready), .restore_commit,
        .pause_clients, .cpu_quiet, .cdic_quiet, .pause_media, .media_quiet, .cdic_sector_quiet,
        .pause_phase, .phase_ready(PHASE_CONTROL ? phase_ready : 1'b1), .phase_running,
        .snapshot_phase_write(image_active ? image_phase_write : snapshot_phase_write), .phase_load,
        .pause_av, .av_quiet(av_paused), .memory_busy(mem_busy), .live_memory_request(cdi_rd || cdi_wr),
        .refresh_due(cdi_refresh), .snapshot_owner(pause_sdram_owner), .snapshot_ready(snapshot_access_ready),
        .snapshot_refresh(pause_sdram_refresh)
    );

    cditop #(.PHASE_CONTROL(PHASE_CONTROL), .DVC_PRESENT(!APF_SAVESTATES)) machine (
        .clk30, .clk_audio, .clk_mpeg, .external_reset(!run), .tvmode_pal(!region_ntsc_boot),
        .machine_reset, .cpu_pause_request(pause_clients), .cpu_pause_quiet(cpu_quiet),
        .cdic_pause_quiet(cdic_quiet), .cdic_sector_quiet,
        .cdic_phase_pause(pause_phase), .cdic_phase_load(phase_load),
        .cdic_phase_in(image_active ? image_phase_data : snapshot_phase_data),
        .cdic_phase_ready(phase_ready), .cdic_phase_running(phase_running), .cdic_phase_out(snapshot_phase),
        .av_pause_request(pause_av), .av_pause_quiet(av_paused), .av_step,
        .native_snapshot_select(native_machine_select), .native_snapshot_write(native_store), .native_snapshot_addr(selected_addr),
        .native_snapshot_data_in(selected_data), .native_snapshot_data_out(machine_native_data),
        .peripheral_snapshot_hold(peripheral_snapshot_access && !pointer_selected),
        .peripheral_snapshot_write(native_store), .peripheral_snapshot_addr,
        .peripheral_snapshot_data_in(selected_data),
        .peripheral_snapshot_data_out(machine_peripheral_data),
        .debug_disable_vcd_clock(1'b0), .debug_activate_vcd_filter(1'b0),
        .debug_uart_fake_space(1'b0), .debug_force_video_plane(2'b0),
        .audio_cd_in_tray(cd_audio_disc), .config_audio_mixing(3'd0),
        .ce_pix(), .HBlank(hblank), .HSync(hsync), .VBlank(vblank), .VSync(vsync),
        .vga_f1(even_field), .video_interlaced(interlaced), .video_60hz(), .next_scaler_mode(next_scaler_slot),
        .vidout(rgb),
        .sdram_addr(cdi_addr), .sdram_rd(cdi_rd), .sdram_wr(cdi_wr), .sdram_word(cdi_word),
        .sdram_din(cdi_din), .sdram_dout(mem_out), .sdram_busy(cdi_memory_busy), .sdram_aux_busy(cdi_memory_stall),
        .sdram_burst(cdi_burst), .sdram_refresh(cdi_refresh),
        .sdram_burstdata_valid(mem_valid && !pause_sdram_owner && !apf_memory_owner),
        .ddrif(frame_ddr), .scc68_uart_tx(), .scc68_uart_rx(1'b1),
        .slave_worm_adr, .slave_worm_data, .slave_worm_wr,
        .nvram_backup_restore_adr(access_snapshot_nvram ? selected_addr[12:0] : nvram_addr),
        .nvram_restore_data(access_snapshot_nvram ? selected_data[7:0] : nvram_restore_data),
        .nvram_backup_data,
        .nvram_restore_write(access_snapshot_nvram ? native_store : nvram_restore_write),
        .nvram_cpu_changed(), .nvram_allow_cpu_access(nvram_idle_cdi),
        .slave_serial_out(slave_tx_unused), .slave_serial_in(pad_tx), .slave_rts, .rc_eye(1'b1),
        .scc68070_bypass_serial_out(aux_tx_unused), .scc68070_bypass_serial_in(aux_rx_unused),
        .scc68070_rts(),
        .cd_seek_lba(cd_seek_lba), .cd_seek_lba_valid(cd_seek_lba_valid),
        .cd_data, .cd_data_valid,
        .cd_sector_tick, .cd_sector_delivered, .cd_stop_sector_delivery,
        .cd_img_mount, .cd_img_mounted, .tray_is_closed(),
        .audio_left(audio_left), .audio_right(audio_right),
        .fail_not_enough_words(), .fail_too_much_data(),
        .config_disable_cpu_starve(1'b0), .config_rgb888(1'b1),
        .config_auto_play(autoplay_startup),
        .config_disable_vmpeg(!dvc_ready), .config_crop_st(1'b0), .hps_rtc({9'b0, rtc_cdi})
    );
    end endgenerate

    assign video_rgb_clock = clk30;
    assign video_rgb_clock_90 = clk30_phase;
    wire [23:0] boot_rgb =
        bios_error_code == 3'd1 ? 24'h2050D0 : // BIOS transfer
        bios_error_code == 3'd2 ? 24'hC020A0 : // FIFO
        bios_error_code == 3'd3 ? 24'hD02020 : // SDRAM CRC
        dvc_error ? 24'hF05000 :
        slave_error_cdi ? 24'h20A0B0 :
        roms_ready ? 24'h207040 : 24'h805010;
    cdi_pocket_video video_output (
        .clk(clk30), .hsync, .vsync, .hblank, .vblank, .rgb(rgb),
        .interlaced, .even_field, .next_scaler_slot,
        .live(run || SDRAM_TEST), .boot_rgb,
        .video_rgb, .video_hs, .video_vs, .video_de, .video_skip
    );
    cdi_pocket_audio audio_output (
        .host_clk, .source_clk(clk30), .run(run && !av_paused), .left(audio_left), .right(audio_right),
        .audio_mclk, .audio_lrck, .audio_dac
    );
endmodule

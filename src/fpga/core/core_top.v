//
// User core top-level
//
// Instantiated by the real top-level: apf_top
//

`default_nettype none

module core_top (

//
// physical connections
//

///////////////////////////////////////////////////
// clock inputs 74.25mhz. not phase aligned, so treat these domains as asynchronous

input   wire            clk_74a, // mainclk1
input   wire            clk_74b, // mainclk1 

///////////////////////////////////////////////////
// cartridge interface
// switches between 3.3v and 5v mechanically
// output enable for multibit translators controlled by pic32

// GBA AD[15:8]
inout   wire    [7:0]   cart_tran_bank2,
output  wire            cart_tran_bank2_dir,

// GBA AD[7:0]
inout   wire    [7:0]   cart_tran_bank3,
output  wire            cart_tran_bank3_dir,

// GBA A[23:16]
inout   wire    [7:0]   cart_tran_bank1,
output  wire            cart_tran_bank1_dir,

// GBA [7] PHI#
// GBA [6] WR#
// GBA [5] RD#
// GBA [4] CS1#/CS#
//     [3:0] unwired
inout   wire    [7:4]   cart_tran_bank0,
output  wire            cart_tran_bank0_dir,

// GBA CS2#/RES#
inout   wire            cart_tran_pin30,
output  wire            cart_tran_pin30_dir,
// when GBC cart is inserted, this signal when low or weak will pull GBC /RES low with a special circuit
// the goal is that when unconfigured, the FPGA weak pullups won't interfere.
// thus, if GBC cart is inserted, FPGA must drive this high in order to let the level translators
// and general IO drive this pin.
output  wire            cart_pin30_pwroff_reset,

// GBA IRQ/DRQ
inout   wire            cart_tran_pin31,
output  wire            cart_tran_pin31_dir,

// infrared
input   wire            port_ir_rx,
output  wire            port_ir_tx,
output  wire            port_ir_rx_disable, 

// GBA link port
inout   wire            port_tran_si,
output  wire            port_tran_si_dir,
inout   wire            port_tran_so,
output  wire            port_tran_so_dir,
inout   wire            port_tran_sck,
output  wire            port_tran_sck_dir,
inout   wire            port_tran_sd,
output  wire            port_tran_sd_dir,
 
///////////////////////////////////////////////////
// cellular psram 0 and 1, two chips (64mbit x2 dual die per chip)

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
output  wire            cram1_lb_n,

///////////////////////////////////////////////////
// sdram, 512mbit 16bit

output  wire    [12:0]  dram_a,
output  wire    [1:0]   dram_ba,
inout   wire    [15:0]  dram_dq,
output  wire    [1:0]   dram_dqm,
output  wire            dram_clk,
output  wire            dram_cke,
output  wire            dram_ras_n,
output  wire            dram_cas_n,
output  wire            dram_we_n,

///////////////////////////////////////////////////
// sram, 1mbit 16bit

output  wire    [16:0]  sram_a,
inout   wire    [15:0]  sram_dq,
output  wire            sram_oe_n,
output  wire            sram_we_n,
output  wire            sram_ub_n,
output  wire            sram_lb_n,

///////////////////////////////////////////////////
// vblank driven by dock for sync in a certain mode

input   wire            vblank,

///////////////////////////////////////////////////
// i/o to 6515D breakout usb uart

output  wire            dbg_tx,
input   wire            dbg_rx,

///////////////////////////////////////////////////
// i/o pads near jtag connector user can solder to

output  wire            user1,
input   wire            user2,

///////////////////////////////////////////////////
// RFU internal i2c bus 

inout   wire            aux_sda,
output  wire            aux_scl,

///////////////////////////////////////////////////
// RFU, do not use
output  wire            vpll_feed,


//
// logical connections
//

///////////////////////////////////////////////////
// video, audio output to scaler
output  wire    [23:0]  video_rgb,
output  wire            video_rgb_clock,
output  wire            video_rgb_clock_90,
output  wire            video_de,
output  wire            video_skip,
output  wire            video_vs,
output  wire            video_hs,
    
output  wire            audio_mclk,
input   wire            audio_adc,
output  wire            audio_dac,
output  wire            audio_lrck,

///////////////////////////////////////////////////
// bridge bus connection
// synchronous to clk_74a
output  wire            bridge_endian_little,
input   wire    [31:0]  bridge_addr,
input   wire            bridge_rd,
output  reg     [31:0]  bridge_rd_data,
input   wire            bridge_wr,
input   wire    [31:0]  bridge_wr_data,

///////////////////////////////////////////////////
// controller data
// 
// key bitmap:
//   [0]    dpad_up
//   [1]    dpad_down
//   [2]    dpad_left
//   [3]    dpad_right
//   [4]    face_a
//   [5]    face_b
//   [6]    face_x
//   [7]    face_y
//   [8]    trig_l1
//   [9]    trig_r1
//   [10]   trig_l2
//   [11]   trig_r2
//   [12]   trig_l3
//   [13]   trig_r3
//   [14]   face_select
//   [15]   face_start
//   [31:28] type
// joy values - unsigned
//   [ 7: 0] lstick_x
//   [15: 8] lstick_y
//   [23:16] rstick_x
//   [31:24] rstick_y
// trigger values - unsigned
//   [ 7: 0] ltrig
//   [15: 8] rtrig
//
input   wire    [31:0]  cont1_key,
input   wire    [31:0]  cont2_key,
input   wire    [31:0]  cont3_key,
input   wire    [31:0]  cont4_key,
input   wire    [31:0]  cont1_joy,
input   wire    [31:0]  cont2_joy,
input   wire    [31:0]  cont3_joy,
input   wire    [31:0]  cont4_joy,
input   wire    [15:0]  cont1_trig,
input   wire    [15:0]  cont2_trig,
input   wire    [15:0]  cont3_trig,
input   wire    [15:0]  cont4_trig
    
);

// not using the IR port, so turn off both the LED, and
// disable the receive circuit to save power
assign port_ir_tx = 0;
assign port_ir_rx_disable = 1;

// bridge endianness
assign bridge_endian_little = 0;

// cart is unused, so set all level translators accordingly
// directions are 0:IN, 1:OUT
assign cart_tran_bank3 = 8'hzz;
assign cart_tran_bank3_dir = 1'b0;
assign cart_tran_bank2 = 8'hzz;
assign cart_tran_bank2_dir = 1'b0;
assign cart_tran_bank1 = 8'hzz;
assign cart_tran_bank1_dir = 1'b0;
assign cart_tran_bank0 = 4'hf;
assign cart_tran_bank0_dir = 1'b1;
assign cart_tran_pin30 = 1'b0;      // reset or cs2, we let the hw control it by itself
assign cart_tran_pin30_dir = 1'bz;
assign cart_pin30_pwroff_reset = 1'b0;  // hardware can control this
assign cart_tran_pin31 = 1'bz;      // input
assign cart_tran_pin31_dir = 1'b0;  // input

// link port is unused, set to input only to be safe
// each bit may be bidirectional in some applications
assign port_tran_so = 1'bz;
assign port_tran_so_dir = 1'b0;     // SO is output only
assign port_tran_si = 1'bz;
assign port_tran_si_dir = 1'b0;     // SI is input only
assign port_tran_sck = 1'bz;
assign port_tran_sck_dir = 1'b0;    // clock direction can change
assign port_tran_sd = 1'bz;
assign port_tran_sd_dir = 1'b0;     // SD is input and not used

// tie off the rest of the pins we are not using
`ifdef CDI_POCKET_MONO
assign cram0_a = 'h0;
assign cram0_dq = {16{1'bZ}};
assign cram0_clk = 0;
assign cram0_adv_n = 1;
assign cram0_cre = 0;
assign cram0_ce0_n = 1;
assign cram0_ce1_n = 1;
assign cram0_oe_n = 1;
assign cram0_we_n = 1;
assign cram0_ub_n = 1;
assign cram0_lb_n = 1;
`endif

assign sram_a = 'h0;
assign sram_dq = {16{1'bZ}};
assign sram_oe_n  = 1;
assign sram_we_n  = 1;
assign sram_ub_n  = 1;
assign sram_lb_n  = 1;

assign dbg_tx = 1'bZ;
assign user1 = 1'bZ;
assign aux_scl = 1'bZ;
assign vpll_feed = 1'bZ;


wire        slave_rom_selected;
wire [31:0] slave_rom_rd_data;
wire        slave_rom_ready;
wire        nvram_selected;
wire [31:0] nvram_rd_data;
wire [9:0]  nvram_datatable_addr;
wire        nvram_datatable_wren;
wire        region_selected = bridge_addr == 32'h14000000;
wire [2:0]  disc_error;
wire        disc_status_selected = bridge_addr == 32'h14000010;
wire        autoplay_selected = bridge_addr == 32'h1400000C;
reg  [1:0]  region_mode = 0;
reg         autoplay_enabled = 1'b1;
wire        pause_busy, paused;
wire [43:0] snapshot_phase;
wire        state_identity_ready;
wire [1:0]  state_identity_flags;
wire [31:0] state_bios_crc, state_slave_crc;
wire [255:0] state_disc_identity;
wire        snapshot_copy_active, snapshot_copy_done, snapshot_copy_error;
wire [31:0] snapshot_copy_cycles;
wire        apf_state_selected;
wire [31:0] apf_state_read_data;
`ifdef CDI_POCKET_SAVESTATE_DIAGNOSTIC
`define CDI_ENABLE_PAUSE_REGISTERS
`elsif CDI_POCKET_PAUSE_DIAGNOSTIC
`define CDI_ENABLE_PAUSE_REGISTERS
`endif
`ifdef CDI_ENABLE_PAUSE_REGISTERS
wire        pause_selected = bridge_addr == 32'h14000014;
wire        copy_selected = bridge_addr == 32'h1400004C;
wire        copy_cycles_selected = bridge_addr == 32'h14000050;
wire        snapshot_copy_start = bridge_wr && copy_selected;
wire        phase_high_selected = bridge_addr == 32'h14000044;
wire        phase_low_selected = bridge_addr == 32'h14000048;
wire        identity_selected = bridge_addr >= 32'h14000018 && bridge_addr <= 32'h14000040 && bridge_addr[1:0] == 0;
wire [2:0]  identity_word = bridge_addr[4:2] - 3'd1;
reg         pause_request = 0;
always @(posedge clk_74a) begin
    if (!reset_n) pause_request <= 0;
    else if (bridge_wr && pause_selected) pause_request <= bridge_wr_data[0];
end
`else
wire        pause_request = 1'b0;
wire        snapshot_copy_start = 1'b0;
`endif

always @(posedge clk_74a) begin
    if (bridge_wr && region_selected)
        // The current menu has PAL and NTSC only.
        region_mode <= bridge_wr_data == 32'd1 ? 2'd1 : 2'd0;
    if (bridge_wr && autoplay_selected)
        autoplay_enabled <= bridge_wr_data == 32'd1;
end

always @(*) begin
    if (bridge_addr[31:24] == 8'hF8)
        bridge_rd_data = cmd_bridge_rd_data;
    else if (apf_state_selected)
        bridge_rd_data = apf_state_read_data;
    else if (slave_rom_selected && slave_rom_ready)
        bridge_rd_data = slave_rom_rd_data;
    else if (nvram_selected)
        bridge_rd_data = nvram_rd_data;
    else if (disc_path_selected)
        bridge_rd_data = disc_path_rd_data;
    else if (region_selected)
        bridge_rd_data = {30'd0, region_mode};
    else if (autoplay_selected)
        bridge_rd_data = {31'd0, autoplay_enabled};
    else if (disc_status_selected)
        bridge_rd_data = {29'd0, disc_error};
`ifdef CDI_ENABLE_PAUSE_REGISTERS
    else if (pause_selected)
        bridge_rd_data = {29'd0, paused, pause_busy, pause_request};
    else if (copy_selected)
        bridge_rd_data = {29'd0, snapshot_copy_error, snapshot_copy_done, snapshot_copy_active};
    else if (copy_cycles_selected)
        bridge_rd_data = snapshot_copy_cycles;
    else if (phase_high_selected)
        bridge_rd_data = paused ? {20'd0, snapshot_phase[43:32]} : 32'd0;
    else if (phase_low_selected)
        bridge_rd_data = paused ? snapshot_phase[31:0] : 32'd0;
    else if (identity_selected) begin
        case (bridge_addr[7:0])
            8'h18: bridge_rd_data = {29'd0, state_identity_flags, state_identity_ready};
            8'h1c: bridge_rd_data = state_bios_crc;
            8'h20: bridge_rd_data = state_slave_crc;
            default: bridge_rd_data = state_disc_identity[255 - 32 * identity_word -: 32];
        endcase
    end
`endif
    else
        bridge_rd_data = 0;
end


//
// host/target command handler
//
    wire            reset_n;                // driven by host commands, can be used as core-wide reset
    wire    [31:0]  cmd_bridge_rd_data;
    
// bridge host commands
// synchronous to clk_74a
    wire            status_boot_done;
    wire            status_setup_done;
    wire            status_running;

    wire            dataslot_requestread;
    wire    [15:0]  dataslot_requestread_id;
    wire            dataslot_requestread_ack;
    wire            dataslot_requestread_ok;

    wire            dataslot_requestwrite;
    wire    [15:0]  dataslot_requestwrite_id;
    wire    [31:0]  dataslot_requestwrite_size;
    // The command handler presents the slot ID and size with requestwrite.
    wire            dataslot_requestwrite_ack = dataslot_requestwrite;
    wire            dataslot_requestwrite_ok;

    wire            dataslot_update;
    wire    [15:0]  dataslot_update_id;
    wire    [31:0]  dataslot_update_size;
    
    wire            dataslot_allcomplete;

    wire     [31:0] rtc_epoch_seconds;
    wire     [31:0] rtc_date_bcd;
    wire     [31:0] rtc_time_bcd;
    wire            rtc_valid;

    wire            savestate_supported;
    wire    [31:0]  savestate_addr;
    wire    [31:0]  savestate_size;

    wire            savestate_start;
    wire            savestate_start_ack, savestate_start_busy, savestate_start_ok, savestate_start_err;

    wire            savestate_load;
    wire            savestate_load_query;
    wire            savestate_load_ack, savestate_load_busy, savestate_load_ok, savestate_load_err;
    
    wire            osnotify_inmenu;

// bridge target commands
// synchronous to clk_74a

    wire            target_dataslot_read;
    wire            target_dataslot_getfile;
    wire            target_dataslot_openfile;
    wire    [15:0]  target_dataslot_id;
    wire            disc_path_selected;
    wire    [31:0]  disc_path_rd_data;
    
    wire            target_dataslot_ack;        
    wire            target_dataslot_done;
    wire    [2:0]   target_dataslot_err;

    wire    [31:0]  target_dataslot_slotoffset;
    wire    [31:0]  target_dataslot_length;

core_bridge_cmd icb (

    .clk                ( clk_74a ),
    .reset_n            ( reset_n ),

    .bridge_endian_little   ( bridge_endian_little ),
    .bridge_addr            ( bridge_addr ),
    .bridge_rd              ( bridge_rd ),
    .bridge_rd_data         ( cmd_bridge_rd_data ),
    .bridge_wr              ( bridge_wr ),
    .bridge_wr_data         ( bridge_wr_data ),
    
    .status_boot_done       ( status_boot_done ),
    .status_setup_done      ( status_setup_done ),
    .status_running         ( status_running ),

    .dataslot_requestread       ( dataslot_requestread ),
    .dataslot_requestread_id    ( dataslot_requestread_id ),
    .dataslot_requestread_ack   ( dataslot_requestread_ack ),
    .dataslot_requestread_ok    ( dataslot_requestread_ok ),

    .dataslot_requestwrite      ( dataslot_requestwrite ),
    .dataslot_requestwrite_id   ( dataslot_requestwrite_id ),
    .dataslot_requestwrite_size ( dataslot_requestwrite_size ),
    .dataslot_requestwrite_ack  ( dataslot_requestwrite_ack ),
    .dataslot_requestwrite_ok   ( dataslot_requestwrite_ok ),

    .dataslot_update            ( dataslot_update ),
    .dataslot_update_id         ( dataslot_update_id ),
    .dataslot_update_size       ( dataslot_update_size ),
    
    .dataslot_allcomplete   ( dataslot_allcomplete ),

    .rtc_epoch_seconds      ( rtc_epoch_seconds ),
    .rtc_date_bcd           ( rtc_date_bcd ),
    .rtc_time_bcd           ( rtc_time_bcd ),
    .rtc_valid              ( rtc_valid ),
    
    .savestate_supported    ( savestate_supported ),
    .savestate_addr         ( savestate_addr ),
    .savestate_size         ( savestate_size ),
    .savestate_maxloadsize  ( savestate_size ),

    .savestate_start        ( savestate_start ),
    .savestate_start_ack    ( savestate_start_ack ),
    .savestate_start_busy   ( savestate_start_busy ),
    .savestate_start_ok     ( savestate_start_ok ),
    .savestate_start_err    ( savestate_start_err ),

    .savestate_load         ( savestate_load ),
    .savestate_load_query   ( savestate_load_query ),
    .savestate_load_ack     ( savestate_load_ack ),
    .savestate_load_busy    ( savestate_load_busy ),
    .savestate_load_ok      ( savestate_load_ok ),
    .savestate_load_err     ( savestate_load_err ),

    .osnotify_inmenu        ( osnotify_inmenu ),
    
    .target_dataslot_read       ( target_dataslot_read ),
    .target_dataslot_write      ( 1'b0 ),
    .target_dataslot_getfile    ( target_dataslot_getfile ),
    .target_dataslot_openfile   ( target_dataslot_openfile ),
    
    .target_dataslot_ack        ( target_dataslot_ack ),
    .target_dataslot_done       ( target_dataslot_done ),
    .target_dataslot_err        ( target_dataslot_err ),

    .target_dataslot_id         ( target_dataslot_id ),
    .target_dataslot_slotoffset ( target_dataslot_slotoffset ),
    .target_dataslot_bridgeaddr ( 32'h12000000 ),
    .target_dataslot_length     ( target_dataslot_length ),

    .target_buffer_param_struct ( 32'h15000000 ),
    .target_buffer_resp_struct  ( 32'h15000000 ),
    
    .datatable_addr         ( nvram_datatable_addr ),
    .datatable_wren         ( nvram_datatable_wren ),
    .datatable_data         ( 32'd8192 ),
    .datatable_q            ()

);

`ifdef CDI_POCKET_SDRAM_TEST
cdi_pocket_system #(.PROBE_ONLY(2)) cdi (
`elsif CDI_POCKET_DVC_ROM_PROBE
cdi_pocket_system #(.PROBE_ONLY(3)) cdi (
`elsif CDI_POCKET_BOOT_PROBE
cdi_pocket_system #(.PROBE_ONLY(1)) cdi (
`elsif CDI_POCKET_SAVESTATE_DIAGNOSTIC
cdi_pocket_system #(.TRACK_IDENTITY(1), .PHASE_CONTROL(1), .APF_SAVESTATES(1)) cdi (
`elsif CDI_POCKET_PAUSE_DIAGNOSTIC
    cdi_pocket_system #(.TRACK_IDENTITY(1), .PHASE_CONTROL(1)) cdi (
`else
cdi_pocket_system cdi (
`endif
    .host_clk(clk_74a), .host_reset_n(reset_n),
    .region_mode(region_mode), .autoplay_enabled(autoplay_enabled),
    .pause_request(pause_request), .pause_busy(pause_busy), .paused(paused),
    .snapshot_phase_write(1'b0), .snapshot_phase_data(44'd0), .snapshot_phase(snapshot_phase), .snapshot_access_ready(),
    .snapshot_copy_start(snapshot_copy_start), .snapshot_copy_full(bridge_wr_data[31]),
    .snapshot_copy_pages(bridge_wr_data[19:0]),
    .snapshot_copy_active(snapshot_copy_active), .snapshot_copy_done(snapshot_copy_done),
    .snapshot_copy_error(snapshot_copy_error), .snapshot_copy_cycles(snapshot_copy_cycles),
    .apf_save_request(savestate_start), .apf_load_query(savestate_load_query), .apf_load_request(savestate_load),
    .apf_state_supported(savestate_supported), .apf_state_addr(savestate_addr), .apf_state_bytes(savestate_size),
    .apf_save_result({savestate_start_err, savestate_start_ok, savestate_start_busy, savestate_start_ack}),
    .apf_load_result({savestate_load_err, savestate_load_ok, savestate_load_busy, savestate_load_ack}),
    .apf_state_selected(apf_state_selected), .apf_state_read_data(apf_state_read_data),
    .native_snapshot_hold(1'b0), .native_snapshot_write(1'b0), .native_snapshot_block(3'd0),
    .native_snapshot_addr(14'd0), .native_snapshot_data_in(32'd0), .native_snapshot_ready(), .native_snapshot_data_out(),
    .state_identity_ready(state_identity_ready), .state_identity_flags(state_identity_flags),
    .state_bios_crc(state_bios_crc), .state_slave_crc(state_slave_crc), .state_disc_identity(state_disc_identity),
    .boot_done(status_boot_done), .setup_done(status_setup_done), .running(status_running),
    .rtc_valid(rtc_valid), .rtc_date_bcd(rtc_date_bcd), .rtc_time_bcd(rtc_time_bcd),
    .slot_request_write(dataslot_requestwrite), .slot_id(dataslot_requestwrite_id),
    .slot_size(dataslot_requestwrite_size), .slot_ok(dataslot_requestwrite_ok),
    .slot_request_read(dataslot_requestread), .slot_read_id(dataslot_requestread_id),
    .slot_read_ack(dataslot_requestread_ack), .slot_read_ok(dataslot_requestread_ok),
    .slots_complete(dataslot_allcomplete),
    .slot_update(dataslot_update), .slot_update_id(dataslot_update_id),
    .slot_update_size(dataslot_update_size), .target_read(target_dataslot_read),
    .target_getfile(target_dataslot_getfile),
    .target_openfile(target_dataslot_openfile), .target_slot(target_dataslot_id),
    .target_offset(target_dataslot_slotoffset), .target_length(target_dataslot_length),
    .target_done(target_dataslot_done), .target_error(target_dataslot_err),
    .disc_error(disc_error), .disc_path_selected(disc_path_selected), .disc_path_rd_data(disc_path_rd_data),
    .bridge_addr(bridge_addr), .bridge_rd(bridge_rd), .bridge_wr(bridge_wr),
    .bridge_wr_data(bridge_wr_data), .slave_rom_selected(slave_rom_selected),
    .slave_rom_ready(slave_rom_ready), .slave_rom_rd_data(slave_rom_rd_data),
    .nvram_selected(nvram_selected), .nvram_rd_data(nvram_rd_data),
    .nvram_datatable_addr(nvram_datatable_addr), .nvram_datatable_wren(nvram_datatable_wren),
    .buttons(cont1_key[6:0]), .analog_pad_connected(cont1_key[31:28] == 4'h3),
    .left_stick(cont1_joy[15:0]), .video_rgb(video_rgb), .video_rgb_clock(video_rgb_clock),
    .video_rgb_clock_90(video_rgb_clock_90), .video_hs(video_hs), .video_vs(video_vs),
    .video_de(video_de), .video_skip(video_skip),
    .audio_mclk(audio_mclk), .audio_dac(audio_dac), .audio_lrck(audio_lrck),
    .dram_a(dram_a), .dram_ba(dram_ba), .dram_dq(dram_dq), .dram_dqm(dram_dqm),
    .dram_clk(dram_clk), .dram_cke(dram_cke), .dram_ras_n(dram_ras_n),
    .dram_cas_n(dram_cas_n), .dram_we_n(dram_we_n),
    .cram0_a(cram0_a), .cram0_dq(cram0_dq), .cram0_wait(cram0_wait), .cram0_clk(cram0_clk), .cram0_adv_n(cram0_adv_n), .cram0_cre(cram0_cre), .cram0_ce0_n(cram0_ce0_n), .cram0_ce1_n(cram0_ce1_n), .cram0_oe_n(cram0_oe_n), .cram0_we_n(cram0_we_n), .cram0_ub_n(cram0_ub_n), .cram0_lb_n(cram0_lb_n),
    .cram1_a(cram1_a), .cram1_dq(cram1_dq), .cram1_wait(cram1_wait), .cram1_clk(cram1_clk), .cram1_adv_n(cram1_adv_n), .cram1_cre(cram1_cre), .cram1_ce0_n(cram1_ce0_n), .cram1_ce1_n(cram1_ce1_n), .cram1_oe_n(cram1_oe_n), .cram1_we_n(cram1_we_n), .cram1_ub_n(cram1_ub_n), .cram1_lb_n(cram1_lb_n)
);

endmodule
`ifdef CDI_ENABLE_PAUSE_REGISTERS
`undef CDI_ENABLE_PAUSE_REGISTERS
`endif

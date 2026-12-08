// APF slot 3 holds the 8 KiB MK48T08 image. Stage a complete
// host write before restoring it, and capture a snapshot before a host read.
module cdi_pocket_nvram (
    input  wire        host_clk,
    input  wire        host_reset_n,
    input  wire        slot_write,
    input  wire [15:0] slot_write_id,
    input  wire [31:0] slot_size,
    output wire        slot_write_ok,
    input  wire        slots_complete,
    input  wire        slot_read,
    input  wire [15:0] slot_read_id,
    output wire        slot_read_ack,
    output wire        slot_read_ok,
    output wire        ready,
    output wire [9:0]  datatable_addr,
    output wire        datatable_wren,
    input  wire [31:0] bridge_addr,
    input  wire        bridge_rd,
    input  wire        bridge_wr,
    input  wire [31:0] bridge_wr_data,
    output wire        bridge_hit,
    output reg  [31:0] bridge_rd_data,
    input  wire        clk,
    output wire        core_idle,
    output reg  [12:0] nvram_addr = 0,
    output wire [7:0]  nvram_restore_data,
    output wire        nvram_restore_write,
    input  wire [7:0]  nvram_backup_data
);
    localparam [15:0] SLOT_ID = 16'd3;
    localparam [31:0] SAVE_BASE = 32'h13000000;
    localparam [11:0] SAVE_WORDS = 12'd2048;

    reg restore_request = 0, backup_request = 0;
    reg restore_done = 0, backup_done = 0;
    wire restore_request_core, backup_request_core;
    wire restore_done_host, backup_done_host;
    synch_3 restore_to_core (.clk(clk), .i(restore_request), .o(restore_request_core));
    synch_3 backup_to_core (.clk(clk), .i(backup_request), .o(backup_request_core));
    synch_3 restore_to_host (.clk(host_clk), .i(restore_done), .o(restore_done_host));
    synch_3 backup_to_host (.clk(host_clk), .i(backup_done), .o(backup_done_host));

    wire transfer_pending = restore_done_host != restore_request || backup_done_host != backup_request;
    reg slot_write_q = 0;
    reg loading = 0, invalid_load = 0, save_valid = 1, snapshot_requested = 0;
    reg [11:0] next_word = 0;
    wire writing_slot = slot_write && slot_write_id == SLOT_ID;
    wire reading_slot = slot_read && slot_read_id == SLOT_ID;
    assign slot_write_ok = writing_slot && slot_size == 32'd8192 && !host_reset_n && !transfer_pending;
    assign slot_read_ok = reading_slot && !host_reset_n && save_valid && snapshot_requested && !transfer_pending;
    assign slot_read_ack = reading_slot && (slot_read_ok || host_reset_n || (!loading && !save_valid));
    assign ready = !loading && !transfer_pending;

    // APF reports zero bytes for a new save even when it fills the buffer.
    // Publish the fixed image size so Quit will request the snapshot.
    reg [4:0] save_slot_index = 0;
    reg save_slot_known = 0, save_slot_empty = 0;
    wire table_write = bridge_wr && bridge_addr[31:8] == 24'hf80020;
    assign datatable_addr = {4'd0, save_slot_index, 1'b1};
    assign datatable_wren = slots_complete && !host_reset_n && ready &&
                            save_valid && save_slot_known && save_slot_empty;

    always @(posedge host_clk) begin
        if (table_write && !bridge_addr[2]) begin
            if (bridge_wr_data == {16'd0, SLOT_ID}) begin
                save_slot_index <= bridge_addr[7:3];
                save_slot_known <= 1;
            end
        end else if (table_write && save_slot_known && bridge_addr[7:3] == save_slot_index) begin
            save_slot_empty <= bridge_wr_data == 0;
        end
        if (datatable_wren)
            save_slot_empty <= 0;
    end

    wire [10:0] bridge_word = bridge_addr[12:2];
    assign bridge_hit = bridge_addr[31:13] == SAVE_BASE[31:13];
    wire ordered_word = bridge_addr[1:0] == 0 && {1'b0, bridge_word} == next_word;
    wire host_write = bridge_wr && bridge_hit && loading;
    wire stage_word = host_write && ordered_word && !invalid_load;
    wire load_complete = !invalid_load && (!host_write || ordered_word)
                      && (next_word == SAVE_WORDS || (stage_word && next_word == SAVE_WORDS-1'b1));

    always @(posedge host_clk) begin
        slot_write_q <= writing_slot;
        if (slot_write_ok && !slot_write_q) begin
            loading <= 1;
            invalid_load <= 0;
            save_valid <= 0;
            next_word <= 0;
        end else if (loading) begin
            if (stage_word)
                next_word <= next_word + 1'b1;
            if (host_write && !ordered_word)
                invalid_load <= 1;
            if (slots_complete) begin
                loading <= 0;
                if (load_complete) begin
                    restore_request <= !restore_request;
                    save_valid <= 1;
                end
            end
        end

        if (!reading_slot) begin
            snapshot_requested <= 0;
        end else if (!host_reset_n && save_valid && ready && !snapshot_requested) begin
            snapshot_requested <= 1;
            backup_request <= !backup_request;
        end
    end

    typedef enum logic [1:0] {IDLE, WAIT_DATA, COPY_BYTE} transfer_state;
    transfer_state state = IDLE;
    reg restoring = 0;
    reg [23:0] backup_bytes = 0;
    reg [31:0] restore_word;
    wire [1:0] byte_lane = nvram_addr[1:0];
    assign core_idle = state == IDLE && restore_request_core == restore_done && backup_request_core == backup_done;
    assign nvram_restore_data = restore_word[31 - {byte_lane, 3'b000} -: 8];
    assign nvram_restore_write = restoring && state == COPY_BYTE;

    // Each transfer buffer has one writer and one reader on separate clocks.
    // The APF bridge is big endian, with CPU byte zero in word bits 31:24.
    (* ramstyle = "no_rw_check" *) reg [31:0] restore_buffer [0:SAVE_WORDS-1];
    (* ramstyle = "no_rw_check" *) reg [31:0] backup_buffer [0:SAVE_WORDS-1];
    always @(posedge host_clk) begin
        if (stage_word)
            restore_buffer[bridge_word] <= bridge_wr_data;
        if (bridge_rd && bridge_hit)
            bridge_rd_data <= backup_buffer[bridge_word];
    end
    always @(posedge clk) begin
        if (state == COPY_BYTE && !restoring && byte_lane == 2'd3)
            backup_buffer[nvram_addr[12:2]] <= {backup_bytes, nvram_backup_data};
        restore_word <= restore_buffer[nvram_addr[12:2]];
    end

    always @(posedge clk) begin
        case (state)
            IDLE: if (!core_idle) begin
                restoring <= restore_request_core != restore_done;
                nvram_addr <= 0;
                state <= WAIT_DATA;
            end
            WAIT_DATA: state <= COPY_BYTE;
            COPY_BYTE: begin
                if (!restoring)
                    backup_bytes <= {backup_bytes[15:0], nvram_backup_data};
                if (nvram_addr == 13'h1fff) begin
                    if (restoring) restore_done <= restore_request_core;
                    else backup_done <= backup_request_core;
                    state <= IDLE;
                end else begin
                    nvram_addr <= nvram_addr + 1'b1;
                    state <= WAIT_DATA;
                end
            end
            default: state <= IDLE;
        endcase
    end
endmodule

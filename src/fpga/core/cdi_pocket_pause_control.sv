// Keep APF media changes outside the pause, including during raster realignment.
module cdi_pocket_pause_control (
    input  wire        host_clk,
    input  wire        host_reset_n,
    input  wire        host_request,
    output wire        host_busy,
    output wire        host_paused,
    input  wire        region_pending,
    input  wire        slot_write,
    input  wire        slot_update,
    input  wire [15:0] slot_update_id,
    input  wire [31:0] slot_update_size,
    output wire        disc_update,
    output wire [15:0] disc_update_id,
    output wire [31:0] disc_update_size,
    output wire        media_selection_pending,

    input  wire        clk,
    input  wire        reset,
    input  wire        pause_allowed,
    input  wire        restore_commit,
    output wire        pause_clients,
    input  wire        cpu_quiet,
    input  wire        cdic_quiet,
    output wire        pause_media,
    input  wire        media_quiet,
    input  wire        cdic_sector_quiet,
    output wire        pause_phase,
    input  wire        phase_ready,
    input  wire        phase_running,
    input  wire        snapshot_phase_write,
    output wire        phase_load,
    output wire        pause_av,
    input  wire        av_quiet,
    input  wire        memory_busy,
    input  wire        live_memory_request,
    input  wire        refresh_due,
    output wire        snapshot_owner,
    output wire        snapshot_ready,
    output wire        snapshot_refresh
);
    reg request_q = 0;
    reg lock_host = 0, cancel_host = 0;
    reg released_core = 0;
    wire lock_core, cancel_core, released_host, parked_host;
    synch_3 lock_to_core (.clk, .i(lock_host), .o(lock_core));
    synch_3 cancel_to_core (.clk, .i(cancel_host), .o(cancel_core));
    synch_3 release_to_host (.clk(host_clk), .i(released_core), .o(released_host));
    synch_3 parked_to_host (.clk(host_clk), .i(snapshot_owner), .o(parked_host));

    wire media_change = slot_update && (slot_update_id == 2 || slot_update_id == 6);
    reg deferred_media = 0;
    reg [15:0] deferred_id;
    reg [31:0] deferred_size;
    wire cancel_now = !host_reset_n || !host_request || region_pending || slot_write || media_change;
    assign host_busy = lock_host || released_host;
    assign host_paused = lock_host && parked_host && !released_host && !cancel_host && !cancel_now;

    wire replay_media = deferred_media && !host_busy && !slot_update;
    assign media_selection_pending = deferred_media || (media_change && host_busy);
    assign disc_update = (slot_update && (!media_change || !host_busy)) || replay_media;
    assign disc_update_id = replay_media ? deferred_id : slot_update_id;
    assign disc_update_size = replay_media ? deferred_size : slot_update_size;

    always @(posedge host_clk) begin
        request_q <= host_request;
        if (lock_host) begin
            if (released_host) begin
                lock_host <= 0;
                cancel_host <= 0;
            end else if (cancel_now) begin
                cancel_host <= 1;
            end
        end else if (!released_host && host_request && !request_q && !cancel_now && !deferred_media) begin
            lock_host <= 1;
        end

        // APF has already updated the slot when 008A is received. Keep the latest
        // selection, and keep passing BIN metadata for any CUE open already under way.
        if (media_change) begin
            deferred_media <= host_busy;
            if (host_busy) begin
                deferred_id <= slot_update_id;
                deferred_size <= slot_update_size;
            end
        end else if (replay_media) begin
            deferred_media <= 0;
        end
    end

    wire pause_request = lock_core && !released_core && !reset &&
                         (restore_commit || (!cancel_core && pause_allowed));
    assign phase_load = snapshot_phase_write && snapshot_ready;
    always @(posedge clk) begin
        if (!lock_core) released_core <= 0;
        else if (!pause_request && !pause_clients && phase_running) released_core <= 1;
    end

    cdi_savestate_pause pause_sequence (
        .clk, .reset, .pause_request, .pause_clients, .cpu_quiet, .cdic_quiet,
        .pause_media, .media_quiet, .cdic_sector_quiet, .pause_av, .av_quiet,
        .pause_phase, .phase_ready, .phase_running,
        .memory_busy, .live_memory_request, .refresh_due,
        .snapshot_owner, .snapshot_ready, .snapshot_refresh
    );
endmodule

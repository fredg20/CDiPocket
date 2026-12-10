// Pause and SDRAM handoff in the emulated machine's clock domain. Each quiet acknowledgement
// must remain asserted until its corresponding pause request is released.
module cdi_savestate_pause (
    input  wire clk,
    input  wire reset,
    input  wire pause_request,

    output wire pause_clients,
    input  wire cpu_quiet,
    input  wire cdic_quiet,

    output wire pause_media,
    input  wire media_quiet,
    input  wire cdic_sector_quiet,

    output wire pause_av,
    input  wire av_quiet,

    input  wire memory_busy,
    input  wire live_memory_request,
    input  wire refresh_due,
    output wire snapshot_owner,
    output wire snapshot_ready,
    output wire snapshot_refresh
);
    typedef enum logic [2:0] {RUNNING, DRAIN_CLIENTS, DRAIN_MEDIA, DRAIN_AV, SNAPSHOT, RESUME_AV} pause_state;
    pause_state state = RUNNING;

    assign pause_clients = state != RUNNING;
    assign pause_media = state == DRAIN_MEDIA || state == DRAIN_AV || state == SNAPSHOT || state == RESUME_AV;
    assign pause_av = state == DRAIN_AV || state == SNAPSHOT;
    assign snapshot_owner = state == SNAPSHOT;
    assign snapshot_ready = snapshot_owner && pause_request && !memory_busy && !refresh_due;
    assign snapshot_refresh = snapshot_owner && !memory_busy && refresh_due;

    always @(posedge clk) begin
        if (reset) begin
            state <= RUNNING;
        end else case (state)
            RUNNING: if (pause_request) state <= DRAIN_CLIENTS;
            DRAIN_CLIENTS: begin
                // Finish CPU and CDIC work before asking the media path to stop.
                if (!pause_request) state <= RUNNING;
                else if (cpu_quiet && cdic_quiet) state <= DRAIN_MEDIA;
            end
            DRAIN_MEDIA: begin
                if (!pause_request) state <= RUNNING;
                else if (media_quiet && cdic_sector_quiet) state <= DRAIN_AV;
            end
            DRAIN_AV: begin
                if (!pause_request || !media_quiet || !cdic_sector_quiet) state <= RESUME_AV;
                else if (av_quiet && !memory_busy && !live_memory_request) state <= SNAPSHOT;
            end
            SNAPSHOT: begin
                // Keep ownership until the last access (including refresh) is done.
                if (!pause_request && !memory_busy && !refresh_due) state <= RESUME_AV;
            end
            RESUME_AV: begin
                // The renderer can need another field before its original raster position returns.
                if (!av_quiet) state <= RUNNING;
            end
            default: state <= RUNNING;
        endcase
    end
endmodule

module cdic_clock_gen #(
    parameter PHASE_CONTROL = 0
) (
    input clk,
    input clk_audio,
    input reset,

    input phase_pause,
    input phase_load,
    input [43:0] phase_in,
    output phase_ready,
    output phase_running,
    output [43:0] phase_out,

    output sector_tick,
    output sample_tick37,
    output sample_tick44,
    output mpeg_45tick
);
    wire reset_audio;

    // We have 30 MHz as system clock for the CD-i CPU and MCD212
    // But for Audio we really want to have a stable sample rate that should
    // be interlocked with the CD sector frequency of 75 Hz
    // When clocked at 30 MHz and a sector rate of 75 Hz
    // 30e6 / 75 = 400000
    // 30e6 / 37800 = 793,650793650794
    // 30e6 / 44100 = 680,272108843538
    // This is not good because I can't device evenly
    // But clocked at 6615000 Hz, this issue is solved
    // 6615000 / 75 = 88200
    // 6615000 / 37800 = 175
    // 6615000 / 44100 = 150
    // MPEG needs 90 kHz as system clock reference
    // Since VMPEG hardware works on half of that, 45 kHz is better here
    // 6615000 / 45000 = 147
    localparam bit [17:0] kSectorPeriod = 88200;
    localparam bit [8:0] kSample37Period = 175;
    localparam bit [8:0] kSample44Period = 150;
    localparam bit [7:0] kMPEG45Period = 147;

    bit [17:0] sector75counter;
    bit [ 8:0] sample37800counter;
    bit [ 8:0] sample44100counter;
    bit [ 7:0] mpeg45counter;

    wire hold_audio, load_audio, suppress_ticks;
    wire [43:0] restored_phase;
    generate if (PHASE_CONTROL) begin : state_port
        bit [1:0] pause_sync, load_sync;
        bit load_request, load_ack, paused_audio;
        bit [2:0] ack_sync;
        bit [3:0] paused_sync;
        bit [43:0] load_data;
        bit [4:0] reset_stretch;
        bit [1:0] reset_sync;

        wire load_pending = load_request != ack_sync[2];
        wire pause_level = phase_pause || load_pending;
        assign hold_audio = pause_sync[1];
        assign load_audio = hold_audio && !reset_audio && load_sync[1] != load_ack;
        assign restored_phase = load_data;
        wire reset_level = reset || reset_stretch != 0;
        assign reset_audio = reset_sync[1];
        assign suppress_ticks = hold_audio || reset_audio;
        assign phase_ready = phase_pause && paused_sync[3] && !load_pending && !reset_level;
        assign phase_running = !phase_pause && !paused_sync[3] && !load_pending;
        // Bundled data. The owner samples phase_out only after phase_ready and
        // keeps phase_pause asserted during the transfer. The return path is
        // longer than the tick synchronizers so the last pulse can drain first.
        assign phase_out = {sector75counter, sample37800counter, sample44100counter, mpeg45counter};

        always_ff @(posedge clk) begin
            ack_sync <= {ack_sync[1:0], load_ack};
            paused_sync <= {paused_sync[2:0], paused_audio};
            // Keep even a one-cycle machine reset visible until the audio clock
            // has canceled any already accepted phase load.
            if (reset) reset_stretch <= '1;
            else if (reset_stretch != 0) reset_stretch <= reset_stretch - 1'b1;
            if (phase_load && phase_ready) begin
                load_data <= phase_in;
                load_request <= !load_request;
            end
        end

        always_ff @(posedge clk_audio) begin
            pause_sync <= {pause_sync[0], pause_level};
            load_sync <= {load_sync[0], load_request};
            reset_sync <= {reset_sync[0], reset_level};
            paused_audio <= hold_audio && !reset_audio;
            if (load_audio || reset_audio) load_ack <= load_sync[1];
        end
    end else begin : free_running
        assign {hold_audio, load_audio, suppress_ticks, restored_phase, phase_ready, phase_out} = '0;
        assign phase_running = 1'b1;
        flag_cross_domain cross_reset (
            .clk_a(clk), .clk_b(clk_audio), .flag_in_clk_a(reset), .flag_out_clk_b(reset_audio)
        );
    end endgenerate

    // Simulate 75 sectors per second
    always_ff @(posedge clk_audio) begin
        if (reset_audio) begin
            sample37800counter <= 0;
            sample44100counter <= 0;
            sector75counter <= 0;
            mpeg45counter <= 0;
        end else if (load_audio) begin
            {sector75counter, sample37800counter, sample44100counter, mpeg45counter} <= restored_phase;
        end else if (!hold_audio) begin
            if (sector75counter == 0) sector75counter <= kSectorPeriod - 1;
            else sector75counter <= sector75counter - 1;

            if (sample44100counter == 0) sample44100counter <= kSample44Period - 1;
            else sample44100counter <= sample44100counter - 1;

            if (sample37800counter == 0) sample37800counter <= kSample37Period - 1;
            else sample37800counter <= sample37800counter - 1;

            if (mpeg45counter == 0) mpeg45counter <= kMPEG45Period - 1;
            else mpeg45counter <= mpeg45counter - 1;
        end
    end

    wire sample_tick37_audio = !suppress_ticks && sample37800counter == 0;
    wire sample_tick44_audio = !suppress_ticks && sample44100counter == 0;
    wire sector_tick_audio = !suppress_ticks && sector75counter == 0;
    wire mpeg_45tick_audio = !suppress_ticks && mpeg45counter == 0;

    flag_cross_domain cross1 (
        .clk_a(clk_audio),
        .clk_b(clk),
        .flag_in_clk_a(sample_tick37_audio),
        .flag_out_clk_b(sample_tick37)
    );
    flag_cross_domain cross2 (
        .clk_a(clk_audio),
        .clk_b(clk),
        .flag_in_clk_a(sample_tick44_audio),
        .flag_out_clk_b(sample_tick44)
    );
    flag_cross_domain cross3 (
        .clk_a(clk_audio),
        .clk_b(clk),
        .flag_in_clk_a(sector_tick_audio),
        .flag_out_clk_b(sector_tick)
    );
    flag_cross_domain cross4 (
        .clk_a(clk_audio),
        .clk_b(clk),
        .flag_in_clk_a(mpeg_45tick_audio),
        .flag_out_clk_b(mpeg_45tick)
    );


endmodule

`timescale 1ns/1ps

module cdi_savestate_cdic_phase_tb;
    bit clk, clk_audio;
    always #5 clk = !clk;
    always #23 clk_audio = !clk_audio;

    bit reset, phase_pause, phase_load;
    bit [43:0] phase_in;
    wire phase_ready;
    wire [43:0] phase_out;
    wire [3:0] ticks, free_ticks;
    int tick_count[4];
    bit compare_free = 1;

    cdic_clock_gen #(.PHASE_CONTROL(1)) dut (
        .clk, .clk_audio, .reset, .phase_pause, .phase_load, .phase_in, .phase_ready, .phase_running(), .phase_out,
        .sector_tick(ticks[3]), .sample_tick37(ticks[2]), .sample_tick44(ticks[1]), .mpeg_45tick(ticks[0])
    );
    cdic_clock_gen free_running (
        .clk, .clk_audio, .reset, .phase_pause, .phase_load, .phase_in, .phase_ready(), .phase_running(), .phase_out(),
        .sector_tick(free_ticks[3]), .sample_tick37(free_ticks[2]), .sample_tick44(free_ticks[1]),
        .mpeg_45tick(free_ticks[0])
    );

    always @(posedge clk) begin
        if (compare_free && ticks != free_ticks) $fatal(1, "Tick differs before first pause");
        for (int i = 0; i < 4; i++) if (ticks[i]) tick_count[i]++;
    end

    task automatic pause_clocks;
        @(negedge clk);
        phase_pause = 1;
        wait (phase_ready);
        @(negedge clk);
    endtask

    task automatic check_held(input int cycles);
        logic [43:0] previous_phase;
        int previous_ticks[4];
        previous_phase = phase_out;
        previous_ticks = tick_count;
        repeat (cycles) @(negedge clk);
        if (phase_out !== previous_phase || tick_count != previous_ticks)
            $fatal(1, "Counter or tick output advanced while held");
    endtask

    task automatic load_phase(input logic [43:0] saved);
        @(negedge clk);
        phase_in = saved;
        phase_load = 1;
        @(negedge clk);
        phase_load = 0;
        phase_in = '1;
        if (phase_ready) $fatal(1, "Load must cross the audio clock before the acknowledgement");
        wait (phase_ready);
        @(negedge clk);
        if (phase_out !== saved) $fatal(1, "Restored phase is %h, expected %h", phase_out, saved);
    endtask

    task automatic check_run(input logic [43:0] saved, input int cycles);
        int delay_left[4], expected[4];
        const int periods[4] = '{147, 150, 175, 88200};
        delay_left = '{int'(saved[7:0]), int'(saved[16:8]), int'(saved[25:17]), int'(saved[43:26])};
        expected = tick_count;
        phase_pause = 0;
        do @(posedge clk_audio); while (dut.hold_audio);
        for (int cycle = 0; cycle < cycles; cycle++) begin
            for (int i = 0; i < 4; i++) begin
                if (delay_left[i] == 0) begin
                    expected[i]++;
                    delay_left[i] = periods[i] - 1;
                end else delay_left[i]--;
            end
            // The faster destination clock sees the pulse before the next audio edge.
            @(posedge clk_audio);
            if (tick_count != expected) $fatal(1, "Missing, early or repeated tick at audio cycle %0d", cycle);
        end
    endtask

    logic [43:0] saved;
    initial begin
        repeat (75) @(negedge clk);
        compare_free = 0;
        reset = 1;
        @(negedge clk);
        reset = 0;
        repeat (1100) @(negedge clk);
        pause_clocks();
        saved = phase_out;
        check_held(700);
        check_run(saved, 90000);
        pause_clocks();
        if (phase_out == saved) $fatal(1, "Source phase should have advanced between captures");
        load_phase(saved);
        check_held(310);
        check_run(saved, 90000);

        // A zero countdown is a tick owed at the first resumed audio edge.
        pause_clocks();
        load_phase(44'd0);
        check_held(1200);
        check_run(44'd0, 1000);

        pause_clocks();
        phase_in = saved;
        phase_load = 1;
        @(negedge clk);
        phase_load = 0;
        reset = 1;
        @(negedge clk);
        reset = 0;
        wait (phase_ready);
        @(negedge clk);
        if (phase_out != 0) $fatal(1, "Canceled load reappeared after machine reset");
        check_run(44'd0, 1000);
        $display("PASS: CDIC phase hold, restore, restart without lost ticks and cancel on reset");
        $finish;
    end

    initial #20000000 $fatal(1, "CDIC phase test timed out");
endmodule

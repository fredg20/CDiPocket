`timescale 1ns / 1ps

module cdi_pocket_pause_control_tb;
    localparam [31:0] APF = 32'hf8000000;
    bit host_clk, clk, clk_audio;
    always #7 host_clk = !host_clk;
    always #17 clk = !clk;
    always #73 clk_audio = !clk_audio;

    bit host_wr, host_rd, host_request, region_pending;
    bit [31:0] host_address, host_data;
    wire [31:0] response;
    wire host_reset_n, reset_n, slot_update;
    wire [15:0] slot_update_id;
    wire [31:0] slot_update_size;
    core_bridge_cmd apf (
        .clk(host_clk), .bridge_endian_little(1'b0), .bridge_addr(host_address),
        .bridge_rd(host_rd), .bridge_rd_data(response), .bridge_wr(host_wr), .bridge_wr_data(host_data),
        .status_boot_done(1'b1), .status_setup_done(1'b1), .status_running(1'b1), .reset_n(host_reset_n),
        .dataslot_update(slot_update), .dataslot_update_id(slot_update_id),
        .dataslot_update_size(slot_update_size),
        .target_dataslot_read(1'b0), .target_dataslot_write(1'b0),
        .target_dataslot_getfile(1'b0), .target_dataslot_openfile(1'b0),
        .datatable_addr(10'd0), .datatable_wren(1'b0), .datatable_data(32'd0)
    );
    synch_3 reset_sync (.clk, .i(host_reset_n), .o(reset_n));

    bit pause_allowed = 1, av_quiet, memory_busy, refresh_due, hold_cpu, slot_write;
    wire host_busy, host_paused, pause_clients, pause_media, pause_av;
    wire snapshot_owner, snapshot_ready, snapshot_refresh;
    wire disc_update, media_selection_pending;
    wire [15:0] disc_update_id;
    wire [31:0] disc_update_size;
    bit sector_quiet = 1, snapshot_phase_write, restore_commit;
    bit [43:0] phase_in;
    wire pause_phase, phase_ready, phase_running, phase_load;
    wire [43:0] phase_out;
    wire [3:0] ticks;
    int source_ticks, drained_ticks;
    bit first_tick_expected;
    cdic_clock_gen #(.PHASE_CONTROL(1)) clock_gen (
        .clk, .clk_audio, .reset(!reset_n), .phase_pause(pause_phase), .phase_load,
        .phase_in, .phase_out, .phase_ready, .phase_running,
        .sector_tick(ticks[3]), .sample_tick37(ticks[2]), .sample_tick44(ticks[1]), .mpeg_45tick(ticks[0])
    );
    cdi_pocket_pause_control dut (
        .host_clk, .host_reset_n, .host_request, .host_busy, .host_paused, .region_pending, .slot_write,
        .slot_update, .slot_update_id, .slot_update_size, .disc_update, .disc_update_id, .disc_update_size,
        .media_selection_pending,
        .clk, .reset(!reset_n), .pause_allowed, .restore_commit, .pause_clients, .cpu_quiet(pause_clients && !hold_cpu),
        .cdic_quiet(1'b1), .pause_media, .media_quiet(pause_media), .cdic_sector_quiet(sector_quiet),
        .pause_phase, .phase_ready, .phase_running, .snapshot_phase_write, .phase_load,
        .pause_av, .av_quiet, .memory_busy, .live_memory_request(1'b0), .refresh_due,
        .snapshot_owner, .snapshot_ready, .snapshot_refresh
    );

    always @(posedge clk) if (reset_n) begin
        if (pause_av && !phase_ready && !snapshot_owner)
            $fatal(1, "Renderer was asked to park before the last tick drained");
        if (|ticks) begin
            source_ticks++;
            if (pause_phase) drained_ticks++;
            if (av_quiet) $fatal(1, "Tick arrived while its audio consumer was parked");
            if (first_tick_expected && !pause_phase) begin
                if (pause_media || pause_clients || ticks != 4'b1111)
                    $fatal(1, "First restored tick lost a consumer or cadence");
                first_tick_expected <= 0;
            end
        end
    end

    int update_count, region_applied;
    logic [47:0] last_update;
    bit disc_update_q;
    always @(posedge host_clk) begin
        // APF holds its update flag through command completion.
        disc_update_q <= disc_update;
        if (disc_update && !disc_update_q) begin
            update_count <= update_count + 1;
            last_update <= {disc_update_id, disc_update_size};
            if (host_busy && (disc_update_id == 2 || disc_update_id == 6))
                $fatal(1, "APF disc change reached the reader before release");
        end
        if (region_pending && !host_busy) region_applied <= region_applied + 1;
    end

    task automatic write_word(input [31:0] address, input [31:0] data);
        @(negedge host_clk);
        host_address = address;
        host_data = data;
        host_wr = 1;
        @(negedge host_clk);
        host_wr = 0;
    endtask

    task automatic command(input [15:0] opcode);
        write_word(APF, {16'h434d, opcode});
        repeat (8) @(negedge host_clk);
        host_address = APF;
        host_rd = 1;
        @(negedge host_clk);
        host_rd = 0;
        if (response != 32'h4f4b0000) $fatal(1, "APF command %h returned %h", opcode, response);
    endtask

    task automatic update_slot(input [15:0] id, input [31:0] size);
        write_word(APF + 'h20, {16'd0, id});
        write_word(APF + 'h24, size);
        command(16'h008a);
    endtask

    task automatic acquire;
        @(negedge host_clk);
        host_request = 1;
        wait (pause_av);
        @(negedge clk);
        av_quiet = 1;
        wait (host_paused);
    endtask

    initial begin
        apf.hstate = 0;
        apf.tstate = 0;
        apf.host_cmd_start = 0;
        command(16'h0011);
        wait (reset_n);
        update_slot(2, 4096);
        if (update_count != 1 || last_update != {16'd2, 32'd4096})
            $fatal(1, "Normal disc update was modified (%0d updates, last %h)", update_count, last_update);

        // A pending sector publication must see the running clocks. Line up the
        // end of the sector drain with a tick still in flight across the clocks.
        @(negedge clk);
        snapshot_phase_write = 1;
        @(negedge clk);
        if (phase_load) $fatal(1, "Phase write escaped outside capture");
        snapshot_phase_write = 0;
        sector_quiet = 0;
        host_request = 1;
        wait (pause_media);
        wait (phase_out[7:0] == 1);
        @(negedge clk);
        if (pause_phase || pause_av) $fatal(1, "Clocks held before CDIC finished publishing the sector");
        sector_quiet = 1;
        wait (pause_av);
        @(negedge clk);
        if (drained_ticks == 0) $fatal(1, "Test missed the tick in flight during pause acquisition");
        av_quiet = 1;
        wait (host_paused && snapshot_ready);

        // Restore a phase that owes all four ticks, then release during the
        // write handshake. Cancellation waits for the write and raster return.
        @(negedge clk);
        phase_in = '0;
        snapshot_phase_write = 1;
        @(negedge clk);
        snapshot_phase_write = 0;
        host_request = 0;
        if (phase_ready || snapshot_ready) $fatal(1, "Phase write had no in-flight interval");
        wait (phase_ready);
        if (phase_out != 0) $fatal(1, "Phase did not arrive in the audio clock domain");
        wait (!pause_av);
        repeat (12) @(negedge clk);
        if (!pause_media || !pause_phase || !host_busy) $fatal(1, "Released the source before raster alignment");
        first_tick_expected = 1;
        av_quiet = 0;
        wait (!first_tick_expected && !host_busy);

        acquire();
        update_slot(4, 9408);
        if (!host_paused || update_count != 2 || last_update != {16'd4, 32'd9408})
            $fatal(1, "CUE BIN metadata was blocked by the media interlock");

        // Treat the active SDRAM cycle as a future snapshot write, then demand refresh.
        @(negedge clk);
        memory_busy = 1;
        update_slot(6, 4096);
        if (host_paused || !snapshot_owner || update_count != 2 || !media_selection_pending)
            $fatal(1, "Disc update failed to invalidate the parked state before SDRAM completed");
        update_slot(6, 8192);
        region_pending = 1;
        @(negedge clk);
        refresh_due = 1;
        memory_busy = 0;
        repeat (3) @(negedge clk);
        if (!snapshot_owner || !snapshot_refresh || snapshot_ready)
            $fatal(1, "Cancellation took ownership away from refresh");
        refresh_due = 0;
        wait (!pause_av);
        repeat (5) @(negedge clk);
        if (!pause_clients || !pause_media || !host_busy || region_applied != 0 || update_count != 2)
            $fatal(1, "Change escaped while the renderer was still parked");
        av_quiet = 0;
        wait (update_count == 3);
        @(negedge host_clk);
        if (host_busy || media_selection_pending || host_paused || region_applied != 1 ||
            last_update != {16'd6, 32'd8192})
            $fatal(1, "Deferred disc and region changes were not applied at release");
        region_pending = 0;
        repeat (6) @(negedge clk);
        if (host_busy || update_count != 3) $fatal(1, "Canceled request rearmed or replayed twice");
        host_request = 0;

        // Dropping the request before the slower clock can see it still releases the lock.
        hold_cpu = 1;
        repeat (2) @(negedge host_clk);
        host_request = 1;
        @(negedge host_clk);
        if (!host_busy) $fatal(1, "Expected the short request to acquire the host interlock");
        host_request = 0;
        wait (!host_busy);
        if (pause_clients || pause_media || pause_av) $fatal(1, "Early cancel left part of the machine paused");
        hold_cpu = 0;

        // A cancellation that crosses while the oscillator is stopping must
        // wait for the return through the audio domain before the next request.
        @(negedge host_clk);
        host_request = 1;
        wait (pause_phase);
        @(negedge host_clk);
        host_request = 0;
        if (phase_ready) $fatal(1, "Test missed the in-flight phase pause");
        wait (!host_busy);
        if (!phase_running || pause_clients || pause_media || pause_av)
            $fatal(1, "Cancellation during phase drain did not release all clients");

        // Once the image has passed validation, keep memory and each client
        // parked until the last restore write has completed.
        acquire();
        @(negedge clk);
        restore_commit = 1;
        update_slot(2, 24576);
        repeat (10) @(negedge clk);
        if (!snapshot_owner || !snapshot_ready || !pause_clients || !pause_media || update_count != 3)
            $fatal(1, "Media change interrupted a committed restoration");
        restore_commit = 0;
        host_request = 0;
        wait (!pause_av);
        av_quiet = 0;
        wait (!host_busy && update_count == 4);
        if (last_update != {16'd2, 32'd24576}) $fatal(1, "The deferred disc was lost after restore");

        // Reject DVC use, then verify a fresh request and APF Reset Enter still work.
        pause_allowed = 0;
        @(negedge host_clk);
        host_request = 1;
        wait (host_busy);
        wait (!host_busy);
        if (pause_clients || host_paused) $fatal(1, "Requested a pause with the DVC enabled");
        @(negedge host_clk);
        host_request = 0;
        pause_allowed = 1;
        repeat (2) @(negedge host_clk);
        acquire();
        command(16'h0010);
        wait (!host_busy);
        if (host_paused || pause_clients || pause_media || snapshot_owner)
            $fatal(1, "APF Reset Enter left the interlock or SDRAM owned by capture");
        $display("PASS: APF interlock, CDIC tick drain, phase restore, cancellation and reset");
        $finish;
    end

    initial begin
        #100000;
        $fatal(1, "Timed out testing host pause interlock");
    end
endmodule

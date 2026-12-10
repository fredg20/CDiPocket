`timescale 1ns / 1ps

module cdi_pocket_pause_control_tb;
    localparam [31:0] APF = 32'hf8000000;
    bit host_clk, clk;
    always #7 host_clk = !host_clk;
    always #17 clk = !clk;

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
    cdi_pocket_pause_control dut (
        .host_clk, .host_reset_n, .host_request, .host_busy, .host_paused, .region_pending, .slot_write,
        .slot_update, .slot_update_id, .slot_update_size, .disc_update, .disc_update_id, .disc_update_size,
        .media_selection_pending,
        .clk, .reset(!reset_n), .pause_allowed, .pause_clients, .cpu_quiet(pause_clients && !hold_cpu),
        .cdic_quiet(1'b1), .pause_media, .media_quiet(pause_media), .cdic_sector_quiet(1'b1),
        .pause_av, .av_quiet, .memory_busy, .live_memory_request(1'b0), .refresh_due,
        .snapshot_owner, .snapshot_ready, .snapshot_refresh
    );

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
        $display("PASS: APF disc and region interlock, canceled ownership, early release and reset");
        $finish;
    end

    initial begin
        #100000;
        $fatal(1, "Timed out testing host pause interlock");
    end
endmodule

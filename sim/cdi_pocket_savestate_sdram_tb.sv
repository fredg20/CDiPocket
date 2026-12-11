`timescale 1ns/1ps

// Uses the Pocket SDRAM controller and the APF bridge to exercise the handoff.
// The test drives the CPU, CDIC and disc cache acknowledgements.
module cdi_pocket_savestate_sdram_tb;
    bit clk = 0, reset = 1;
    always #17 clk = !clk;

    bit pause_request, cpu_quiet, cdic_quiet, disc_cache_quiet, cdic_sector_quiet, av_quiet;
    wire pause_clients, pause_media, pause_av, snapshot_owner, snapshot_ready, snapshot_refresh;
    wire busy, initialized;
    bit live_read, live_write, live_refresh;
    bit snapshot_read, snapshot_write;
    bit [24:0] live_address, snapshot_address;
    bit [15:0] live_data, snapshot_data;
    wire [15:0] memory_data;
    wire live_memory_request = live_read || live_write || live_refresh;

    localparam [31:0] APF_TARGET = 32'hF8001000;
    bit host_clk = 0;
    always #7 host_clk = !host_clk;
    bit host_read, host_write, target_read;
    bit [31:0] host_address, host_write_data;
    wire [31:0] host_read_data;
    wire target_ack, target_done;
    bit target_pending, target_ack_seen;
    wire bridge_quiet;
    wire media_quiet = bridge_quiet && disc_cache_quiet;

    core_bridge_cmd apf (
        .clk(host_clk), .bridge_endian_little(1'b0), .bridge_addr(host_address),
        .bridge_rd(host_read), .bridge_rd_data(host_read_data),
        .bridge_wr(host_write), .bridge_wr_data(host_write_data),
        .status_boot_done(1'b1), .status_setup_done(1'b0), .status_running(1'b1),
        .target_dataslot_read(target_read), .target_dataslot_write(1'b0),
        .target_dataslot_getfile(1'b0), .target_dataslot_openfile(1'b0),
        .target_dataslot_id(16'd4), .target_dataslot_slotoffset(32'd2352),
        .target_dataslot_bridgeaddr(32'h12000000), .target_dataslot_length(32'd2352),
        .target_dataslot_ack(target_ack), .target_dataslot_done(target_done),
        .datatable_addr(10'd0), .datatable_wren(1'b0), .datatable_data(32'd0)
    );

    // Keep the request outstanding until the completion belonging to this read.
    always @(posedge host_clk) begin
        if (target_read) begin
            target_pending <= 1;
            target_ack_seen <= 0;
        end else if (target_pending) begin
            if (target_ack) target_ack_seen <= 1;
            if (target_ack_seen && target_done) target_pending <= 0;
        end
    end
    synch_3 sync_bridge_idle (.clk, .i(!target_pending), .o(bridge_quiet));

    reg [7:0] refresh_timer = 0;
    bit force_refresh;
    wire refresh_due = refresh_timer == 199 || force_refresh;
    always @(posedge clk) begin
        if (!snapshot_owner || snapshot_refresh) refresh_timer <= 0;
        else if (refresh_timer != 199) refresh_timer <= refresh_timer + 1'b1;
    end

    cdi_savestate_pause pause_control (
        .clk, .reset, .pause_request, .pause_clients, .cpu_quiet, .cdic_quiet,
        .pause_media, .media_quiet, .cdic_sector_quiet,
        .pause_phase(), .phase_ready(1'b1), .phase_running(1'b1),
        .pause_av, .av_quiet, .memory_busy(busy), .live_memory_request,
        .refresh_due, .snapshot_owner, .snapshot_ready, .snapshot_refresh
    );

    wire [12:0] a;
    wire [1:0] ba, dqm;
    wire [15:0] dq;
    wire dram_clk, cke, ras, cas, we;
    cdi_pocket_sdram memory_controller (
        .clk, .reset, .addr(snapshot_owner ? snapshot_address : live_address),
        .din(snapshot_owner ? snapshot_data : live_data),
        .rd(snapshot_owner ? snapshot_refresh || (snapshot_ready && snapshot_read) : live_read || live_refresh),
        .wr(snapshot_owner ? (snapshot_ready && snapshot_write) : live_write),
        .word_access(1'b1), .burst(1'b0), .refresh(snapshot_owner ? snapshot_refresh : live_refresh),
        .dout(memory_data), .burstdata_valid(), .busy, .initialized,
        .dram_a(a), .dram_ba(ba), .dram_dq(dq), .dram_dqm(dqm), .dram_clk,
        .dram_cke(cke), .dram_ras_n(ras), .dram_cas_n(cas), .dram_we_n(we)
    );

    reg [15:0] memory [0:3];
    reg [12:0] active_row;
    reg [1:0] active_bank, read_word;
    reg [2:0] read_beats = 0;
    reg drive_dq = 0;
    reg [15:0] read_data;
    integer reads, writes, refreshes;
    assign dq = drive_dq ? read_data : 16'bz;

    always @(posedge dram_clk) begin
        drive_dq <= 0;
        if (read_beats != 0) begin
            drive_dq <= #6 1;
            read_data <= #6 memory[read_word];
            read_word <= read_word + 1'b1;
            read_beats <= read_beats - 1'b1;
        end
        if (cke && initialized) case ({ras, cas, we})
            3'b011: begin
                active_row <= a;
                active_bank <= ba;
            end
            3'b100: begin
                if (active_row != 0 || active_bank != 0 || !a[10] || a[9:2] != 0 || dqm != 0)
                    $fatal(1, "Unexpected SDRAM write address or mask");
                memory[a[1:0]] <= dq;
                writes <= writes + 1;
            end
            3'b101: begin
                if (active_row != 0 || active_bank != 0 || !a[10] || a[9:2] != 0 || read_beats != 0)
                    $fatal(1, "Unexpected SDRAM read address or burst overlap");
                read_word <= a[1:0];
                read_beats <= 4;
                reads <= reads + 1;
            end
            3'b001: refreshes <= refreshes + 1;
            default: ;
        endcase
    end

    task automatic seed_word(input [24:0] addr, input [15:0] value);
        wait (!busy);
        @(posedge dram_clk);
        live_address = addr;
        live_data = value;
        live_write = 1;
        @(posedge dram_clk);
        live_write = 0;
        wait (!busy);
    endtask

    task automatic load_snapshot_word(input [24:0] addr, input [15:0] expected);
        @(posedge dram_clk);
        while (!snapshot_ready) @(posedge dram_clk);
        snapshot_address = addr;
        snapshot_read = 1;
        @(posedge dram_clk);
        snapshot_read = 0;
        wait (!busy);
        @(posedge dram_clk);
        if (memory_data !== expected) $fatal(1, "Snapshot read %h returned %h", addr, memory_data);
    endtask

    task automatic write_host_reply(input [31:0] reply);
        @(negedge host_clk);
        host_address = APF_TARGET;
        host_write_data = reply;
        host_write = 1;
        @(negedge host_clk);
        host_write = 0;
    endtask

    task automatic expect_host_word(input [31:0] offset, input [31:0] expected);
        @(negedge host_clk);
        host_address = APF_TARGET + offset;
        host_read = 1;
        repeat (2) @(negedge host_clk);
        if (host_read_data !== expected) $fatal(1, "Wrong openFPGA bridge word at offset %h", offset);
        host_read = 0;
    endtask

    integer refreshes_before;
    initial begin
        apf.hstate = 0;
        apf.tstate = 0;
        apf.host_cmd_start = 0;
        repeat (6) @(posedge dram_clk);
        reset = 0;
        wait (initialized);
        seed_word(0, 16'h1234);
        seed_word(2, 16'h5678);
        seed_word(4, 16'hABCD);
        seed_word(6, 16'hEF01);

        // Start an actual APF target-data read and delay its completion.
        @(negedge host_clk);
        target_read = 1;
        @(negedge host_clk);
        target_read = 0;
        repeat (8) @(negedge host_clk);
        expect_host_word(0, 32'h636D0180);
        expect_host_word('h20, 4);
        expect_host_word('h24, 2352);
        expect_host_word('h28, 32'h12000000);
        expect_host_word('h2C, 2352);
        write_host_reply(32'h62750180);
        wait (target_ack && !bridge_quiet);

        // Request the pause before any of the clients has finished its work.
        @(posedge dram_clk);
        pause_request = 1;
        repeat (3) @(posedge dram_clk);
        if (!pause_clients || pause_media || snapshot_owner) $fatal(1, "Invalid client-drain phase");
        cpu_quiet = 1;
        repeat (3) @(posedge dram_clk);
        if (pause_media || snapshot_owner) $fatal(1, "Pause request skipped the CDIC acknowledgement");
        cdic_quiet = 1;
        disc_cache_quiet = 1;
        repeat (3) @(posedge dram_clk);
        if (!pause_media || snapshot_owner) $fatal(1, "Pause request skipped the pending APF read");
        disc_cache_quiet = 0;
        write_host_reply(32'h6F6B0000);
        wait (bridge_quiet);
        @(posedge dram_clk);
        if (snapshot_owner) $fatal(1, "APF completion skipped the disc cache acknowledgement");

        // The CDIC still has work after the cache releases the last sector.
        disc_cache_quiet = 1;
        repeat (3) @(posedge dram_clk);
        if (pause_av || snapshot_owner) $fatal(1, "A/V pause skipped the final CDIC sector processing");
        cdic_sector_quiet = 1;
        repeat (3) @(posedge dram_clk);
        if (!pause_av || snapshot_owner) $fatal(1, "Capture skipped the A/V acknowledgement");

        // The A/V acknowledgement can arrive as a live SDRAM command starts.
        live_address = 2;
        live_read = 1;
        av_quiet = 1;
        @(posedge dram_clk);
        live_read = 0;
        if (!busy || snapshot_owner) $fatal(1, "Memory ownership changed during a live SDRAM access");
        wait (!busy);
        wait (snapshot_owner);
        @(posedge dram_clk);
        if (memory_data !== 16'h5678) $fatal(1, "The last live SDRAM read did not complete");

        // A coincident refresh must block the first snapshot request.
        force_refresh = 1;
        snapshot_read = 1;
        snapshot_address = 0;
        @(posedge clk);
        if (snapshot_ready || !snapshot_refresh) $fatal(1, "Snapshot read took priority over refresh");
        @(posedge dram_clk);
        snapshot_read = 0;
        force_refresh = 0;
        load_snapshot_word(0, 16'h1234);
        load_snapshot_word(2, 16'h5678);
        load_snapshot_word(4, 16'hABCD);
        load_snapshot_word(6, 16'hEF01);
        refreshes_before = refreshes;
        repeat (620) @(posedge dram_clk);
        if (!snapshot_owner || !pause_clients || !pause_media || refreshes - refreshes_before < 3)
            $fatal(1, "Refresh stopped while the core was paused");

        // Cancel after a restore write is accepted. Keep the bus until it finishes.
        while (!snapshot_ready) @(posedge dram_clk);
        snapshot_address = 4;
        snapshot_data = 16'hA55A;
        snapshot_write = 1;
        @(posedge dram_clk);
        pause_request = 0;
        snapshot_write = 0;
        if (!busy || !snapshot_owner) $fatal(1, "Restore write was not accepted while paused");
        while (busy) begin
            if (!snapshot_owner || !pause_clients || !pause_media || snapshot_ready)
                $fatal(1, "Execution resumed before the restore write finished");
            @(posedge dram_clk);
        end
        wait (!snapshot_owner);
        @(posedge dram_clk);
        if (pause_av || !pause_clients || !pause_media)
            $fatal(1, "CPU or reader resumed before the renderer was aligned");
        av_quiet = 0;
        wait (!pause_clients);
        @(posedge dram_clk);
        live_address = 4;
        live_read = 1;
        @(posedge dram_clk);
        live_read = 0;
        wait (!busy);
        @(posedge dram_clk);
        if (memory_data !== 16'hA55A || writes != 5 || reads != 6)
            $fatal(1, "An SDRAM transaction was lost or duplicated");

        // A request canceled before the clients are quiet must release the pause.
        cpu_quiet = 0;
        cdic_quiet = 0;
        disc_cache_quiet = 0;
        pause_request = 1;
        @(posedge dram_clk);
        if (!pause_clients || snapshot_owner) $fatal(1, "Expected to drain the clients");
        pause_request = 0;
        @(posedge dram_clk);
        if (pause_clients || pause_media || snapshot_owner) $fatal(1, "Cancel left the clients held");

        $display("PASS: APF read drain, SDRAM handoff, refresh priority and safe resume");
        $finish;
    end

    initial #400000 $fatal(1, "Save State SDRAM handoff timed out");
endmodule

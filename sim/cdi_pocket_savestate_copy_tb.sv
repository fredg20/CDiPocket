`timescale 1ns/1ps

module cdi_pocket_savestate_copy_tb;
    localparam int STAGING = 'h1000040;
    localparam int WORDS = 2048;
    bit clk = 0, reset = 1, owner, start, restore;
    bit [9:0] first_page, page_count;
    always #17 clk = !clk;
    bit host_clk = 0, command_mode, host_start, host_reset_n = 1;
    bit [19:0] host_pages;
    always #7 host_clk = !host_clk;

    wire active, done, error, busy, initialized, data_valid;
    wire memory_read, memory_write;
    wire [24:0] memory_addr;
    wire [15:0] memory_data, write_data;
    wire [12:0] a;
    wire [1:0] ba, dqm;
    wire [15:0] dq;
    wire dram_clk, cke, ras, cas, we;
    bit [7:0] refresh_count;
    wire refresh_due = refresh_count == 199;
    wire refresh = initialized && !busy && refresh_due;
    int clocks, refreshes, reads, writes;
    wire command_start, host_active, host_done, host_error;
    wire [9:0] command_first, command_count;
    wire [31:0] host_cycles;

    cdi_savestate_copy_command command (
        .host_clk, .host_reset_n, .host_start, .host_full(1'b0), .host_restore(1'b0), .host_pages,
        .host_active, .host_done, .host_error, .host_cycles,
        .clk, .reset, .owner, .copy_start(command_start), .copy_full(), .copy_restore(), .copy_first_page(command_first),
        .copy_page_count(command_count), .copy_done(done), .copy_error(error)
    );

    always @(posedge clk) begin
        clocks <= clocks + 1;
        if (!initialized || refresh) refresh_count <= 0;
        else if (!refresh_due) refresh_count <= refresh_count + 1'b1;
        if ((memory_read || memory_write) && (busy || !owner || refresh))
            $fatal(1, "Copy conflicted with the memory owner or refresh");
    end

    cdi_savestate_sdram_copy copy (
        .clk, .reset, .owner, .grant(owner && !refresh_due),
        .start(command_mode ? command_start : start), .restore(!command_mode && restore),
        .first_page(command_mode ? command_first : first_page), .page_count(command_mode ? command_count : page_count),
        .active, .done, .error, .memory_busy(busy), .memory_valid(data_valid), .memory_data,
        .memory_addr, .memory_read, .memory_write, .memory_write_data(write_data)
    );

    cdi_pocket_sdram controller (
        .clk, .reset, .addr(memory_addr), .rd(memory_read || refresh), .wr(memory_write),
        .word_access(1'b1), .burst(memory_read), .refresh, .din(write_data),
        .dout(memory_data), .burstdata_valid(data_valid), .busy, .initialized,
        .dram_a(a), .dram_ba(ba), .dram_dq(dq), .dram_dqm(dqm), .dram_clk,
        .dram_cke(cke), .dram_ras_n(ras), .dram_cas_n(cas), .dram_we_n(we)
    );

    // The hardware controller uses two banks with 8192 rows of 1024 halfwords.
    logic [15:0] ram [0:16777215];
    bit [13:0] row;
    bit [9:0] column;
    bit [2:0] read_beats;
    bit drive_dq;
    bit [15:0] read_data;
    assign dq = drive_dq ? read_data : 16'bz;

    always @(posedge dram_clk) begin
        drive_dq <= 0;
        if (read_beats != 0) begin
            drive_dq <= #6 1;
            read_data <= #6 ram[{row, column}];
            column[1:0] <= column[1:0] + 1'b1;
            read_beats <= read_beats - 1'b1;
        end
        if (cke && initialized) case ({ras, cas, we})
            3'b011: row <= {ba[0], a};
            3'b100: begin
                if (!a[10] || dqm != 0 || read_beats != 0)
                    $fatal(1, "Unexpected write while moving a page");
                ram[{row, a[9:0]}] <= dq;
                writes <= writes + 1;
            end
            3'b101: begin
                if (!a[10] || a[1:0] != 0 || read_beats != 0)
                    $fatal(1, "Invalid read burst while moving a page");
                column <= a[9:0];
                read_beats <= 4;
                reads <= reads + 1;
            end
            3'b001: refreshes <= refreshes + 1;
            default: ;
        endcase
    end

    function automatic int live_base(input int page);
        return page * WORDS + (page >= 512 ? 'h40000 : 0);
    endfunction

    function automatic logic [15:0] fixture(input int page, input int word_index);
        return 16'(word_index * 23) ^ 16'(page * 601) ^ (16'ha017 >> (word_index % 13));
    endfunction

    task automatic request(input int first, input int count, input bit import_page);
        first_page = 10'(first);
        page_count = 10'(count);
        restore = import_page;
        start = 1;
        @(negedge clk);
        start = 0;
    endtask

    task automatic request_from_host(input int first, input int count);
        @(negedge host_clk);
        host_pages = {10'(count), 10'(first)};
        host_start = 1;
        @(negedge host_clk);
        host_start = 0;
        if (!host_active || host_done || host_error)
            $fatal(1, "Host command did not enter busy state");
    endtask

    task automatic verify_host_commands;
        int initial_writes;
        command_mode = 1;
        initial_writes = writes;

        owner = 0;
        request_from_host(0, 1);
        wait (!host_active);
        @(negedge host_clk);
        if (!host_error || host_done || writes != initial_writes)
            $fatal(1, "Host started a copy without a paused memory owner");

        @(negedge clk);
        owner = 1;
        request_from_host(0, 1);
        request_from_host(639, 1);
        wait (!host_active);
        @(negedge host_clk);
        if (host_error || !host_done || host_cycles < 16000 || host_cycles > 18000 ||
            writes - initial_writes != WORDS)
            $fatal(1, "Host reissued the in-flight copy or observed a wrong response");

        request_from_host(639, 2);
        wait (!host_active);
        @(negedge host_clk);
        if (!host_error || host_done || writes - initial_writes != WORDS)
            $fatal(1, "Host out-of-range request masked the result of the previous copy");
        $display("PASS: copy command clock crossing, busy retry, cycle counter and error response");
    endtask

    task automatic round_trip(input int first, input int count);
        int saved_clock, save_cycles, load_cycles;
        int initial_reads, initial_writes, initial_refreshes;
        initial_reads = reads;
        initial_writes = writes;
        initial_refreshes = refreshes;
        for (int page = first; page < first + count; page++)
            for (int word_index = 0; word_index < WORDS; word_index++)
                ram[live_base(page) + word_index] = fixture(page, word_index);

        saved_clock = clocks;
        request(first, count, 0);
        wait (done || error);
        @(negedge clk);
        save_cycles = clocks - saved_clock;
        if (error || busy || active) $fatal(1, "Capture failed before draining memory");
        for (int page = first; page < first + count; page++) begin
            for (int word_index = 0; word_index < WORDS; word_index++) begin
                if (ram[STAGING / 2 + page * WORDS + word_index] !== fixture(page, word_index))
                    $fatal(1, "Wrong staging data at page %0d, word %0d", page, word_index);
                ram[live_base(page) + word_index] = ~fixture(page, word_index);
            end
        end

        saved_clock = clocks;
        request(first, count, 1);
        wait (done || error);
        @(negedge clk);
        load_cycles = clocks - saved_clock;
        if (error || busy || active) $fatal(1, "Restore failed before draining memory");
        for (int page = first; page < first + count; page++)
            for (int word_index = 0; word_index < WORDS; word_index++)
                if (ram[live_base(page) + word_index] !== fixture(page, word_index))
                    $fatal(1, "Wrong restored data at page %0d, word %0d", page, word_index);

        if (reads - initial_reads != count * WORDS / 2 || writes - initial_writes != count * WORDS * 2 ||
            refreshes <= initial_refreshes)
            $fatal(1, "Copy was missing a memory transfer or refresh");
        $display("Pages %0d to %0d: capture %0d cycles, restore %0d cycles at 30 MHz",
                 first, first + count - 1, save_cycles, load_cycles);
    endtask

    int writes_before_cancel;
    initial begin
        repeat (5) @(negedge clk);
        reset = 0;
        wait (initialized);
        @(negedge clk);
        owner = 1;
        ram[STAGING / 2 - 1] = 16'h5eec;
        ram[STAGING / 2 + 640 * WORDS] = 16'hffab;
        ram['h100000] = 16'h3d17;
        if ($test$plusargs("ALL")) begin
            round_trip(0, 640);
        end else begin
            round_trip(0, 1);
            round_trip(255, 2);
            round_trip(511, 2);
            round_trip(639, 1);
        end
        if (ram[STAGING / 2 - 1] !== 16'h5eec || ram[STAGING / 2 + 640 * WORDS] !== 16'hffab ||
            ram['h100000] !== 16'h3d17)
            $fatal(1, "The copy touched the header, the next section or the hole in live RAM");

        request(639, 2, 0);
        if (active || done || !error) $fatal(1, "Out-of-range request was accepted");
        request(0, 0, 0);
        if (active || done || !error) $fatal(1, "Empty request was accepted");
        owner = 0;
        request(0, 1, 0);
        if (active || done || !error) $fatal(1, "Request without ownership was accepted");

        owner = 1;
        request(0, 1, 0);
        wait (memory_write);
        @(posedge clk);
        @(negedge clk);
        if (!busy) $fatal(1, "Expected a write in flight before cancellation");
        owner = 0;
        wait (error);
        @(negedge clk);
        if (active || busy || done) $fatal(1, "Canceled copy failed to drain");
        writes_before_cancel = writes;
        repeat (20) @(negedge clk);
        if (writes != writes_before_cancel) $fatal(1, "A canceled copy issued another write");

        owner = 1;
        round_trip(0, 1);
        verify_host_commands();
        $display("PASS: SDRAM page round trips, refresh, range checks, cancellation and retry");
        $finish;
    end

    initial begin
        #1s;
        $fatal(1, "Timed out waiting for SDRAM copy");
    end
endmodule

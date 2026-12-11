`timescale 1ns/1ps

module cdi_pocket_savestate_apf_tb;
    import cdi_savestate_format::*;
    localparam [31:0] APF = 32'hf8000000;
    localparam [31:0] BLOB = 32'h18000000;
    localparam int WORDS = CDI_IMAGE_BYTES / 4;
    localparam int TIMEOUT = 4096;

    bit host_clk, clk;
    always #7 host_clk = !host_clk;
    always #17 clk = !clk;
    bit host_wr, host_rd;
    bit [31:0] bridge_addr, bridge_data;
    wire [31:0] bridge_read_data, apf_data, staged_data;
    wire reset_n, selected, supported;
    wire [31:0] blob_addr, blob_bytes;
    wire save_request, load_request, load_query;
    wire save_ack, save_busy, save_ok, save_error, load_ack, load_busy, load_ok, load_error;
    wire pause_request, protect_restore_media;
    bit paused, pause_busy;
    wire image_start, image_restore;
    bit image_done, image_error;
    bit [2:0] image_timer;
    int captures, restores;

    core_bridge_cmd commands (
        .clk(host_clk), .reset_n, .bridge_endian_little(1'b0), .bridge_addr, .bridge_rd(host_rd),
        .bridge_rd_data(apf_data), .bridge_wr(host_wr), .bridge_wr_data(bridge_data),
        .status_boot_done(1'b1), .status_setup_done(1'b1), .status_running(reset_n),
        .savestate_supported(supported), .savestate_addr(blob_addr), .savestate_size(blob_bytes), .savestate_maxloadsize(blob_bytes),
        .savestate_start(save_request), .savestate_start_ack(save_ack), .savestate_start_busy(save_busy),
        .savestate_start_ok(save_ok), .savestate_start_err(save_error), .savestate_load_query(load_query),
        .savestate_load(load_request), .savestate_load_ack(load_ack), .savestate_load_busy(load_busy),
        .savestate_load_ok(load_ok), .savestate_load_err(load_error),
        .target_dataslot_read(1'b0), .target_dataslot_write(1'b0),
        .target_dataslot_getfile(1'b0), .target_dataslot_openfile(1'b0),
        .datatable_addr(10'd0), .datatable_wren(1'b0), .datatable_data(32'd0)
    );
    assign bridge_read_data = selected ? staged_data : apf_data;

    wire [24:0] memory_addr;
    wire memory_read, memory_write;
    wire [15:0] memory_write_data;
    bit memory_valid, force_stall;
    bit [15:0] memory_data;
    bit [15:0] sdram[CDI_IMAGE_BYTES / 2];
    bit [21:0] burst_halfword;
    bit [2:0] read_left, write_delay;
    bit [7:0] refresh_ticks;
    wire busy = read_left != 0 || write_delay != 0;
    wire grant = !force_stall && refresh_ticks < 199;
    wire [24:0] sdram_offset = memory_addr - STAGING_BASE;

    cdi_savestate_apf #(.TIMEOUT_CYCLES(TIMEOUT)) transfer (
        .host_clk, .host_reset_n(reset_n), .available(1'b1), .pause_busy, .paused, .pause_request, .protect_restore_media,
        .save_request, .load_query, .load_request, .supported, .blob_addr, .blob_bytes,
        .save_ack, .save_busy, .save_ok, .save_error, .load_ack, .load_busy, .load_ok, .load_error,
        .bridge_addr, .bridge_wr(host_wr), .bridge_rd(host_rd), .bridge_data,
        .bridge_selected(selected), .bridge_read_data(staged_data),
        .image_start, .image_restore, .image_done, .image_error,
        .clk, .reset(!reset_n), .grant, .memory_busy(busy), .memory_valid, .memory_data,
        .memory_addr, .memory_read, .memory_write, .memory_write_data
    );

    function automatic bit [31:0] fixture(input int index, input bit uploaded);
        return ((32'h65a09c12 ^ (32'(index) * 32'h10077)) >> (index % 9)) ^ (uploaded ? 32'habfde824 : 32'd0);
    endfunction

    always @(posedge clk) begin
        refresh_ticks <= refresh_ticks == 204 ? 0 : refresh_ticks + 1'b1;
        memory_valid <= 0;
        if (write_delay != 0) write_delay <= write_delay - 1'b1;
        if (read_left != 0) begin
            memory_data <= sdram[burst_halfword];
            memory_valid <= 1;
            read_left <= read_left - 1'b1;
            burst_halfword <= burst_halfword + 1'b1;
        end
        if (memory_read) begin
            if (busy || !grant || !paused || memory_addr[2:0] != 0 || sdram_offset >= CDI_IMAGE_BYTES)
                $fatal(1, "Invalid APF staging read");
            burst_halfword <= sdram_offset[22:1];
            read_left <= 4;
        end
        if (memory_write) begin
            if (busy || !grant || memory_addr[0] || sdram_offset >= CDI_IMAGE_BYTES)
                $fatal(1, "APF wrote outside the staging area or without a grant");
            sdram[sdram_offset[22:1]] <= memory_write_data;
            write_delay <= 5;
        end
    end

    always @(posedge host_clk) begin
        pause_busy <= pause_request;
        paused <= pause_busy && pause_request;
        if (image_start) begin
            if (!paused) $fatal(1, "Image engine started before the pause");
            image_timer <= 6;
            image_done <= 0;
            image_error <= 0;
            if (image_restore) begin
                if (!protect_restore_media) $fatal(1, "Restore left the media unprotected");
                for (int index = 0; index < WORDS; index++)
                    if ({sdram[index * 2], sdram[index * 2 + 1]} !== fixture(index, 1))
                        $fatal(1, "Restore started with a missing word at %0d", index);
                restores <= restores + 1;
            end else begin
                for (int index = 0; index < WORDS; index++)
                    {sdram[index * 2], sdram[index * 2 + 1]} <= fixture(index, 0);
                captures <= captures + 1;
            end
        end else if (image_timer != 0) begin
            image_timer <= image_timer - 1'b1;
            if (image_timer == 1) image_done <= 1;
        end
    end

    task automatic write_word(input bit [31:0] addr, value);
        @(negedge host_clk);
        bridge_addr = addr;
        bridge_data = value;
        host_wr = 1;
        @(negedge host_clk);
        host_wr = 0;
    endtask

    task automatic read_word(input bit [31:0] addr, output bit [31:0] value);
        @(negedge host_clk);
        bridge_addr = addr;
        repeat (4) @(negedge host_clk);
        value = bridge_read_data;
        host_rd = 1;
        @(negedge host_clk);
        if (addr[31:24] == 8'hf8) value = bridge_read_data;
        host_rd = 0;
    endtask

    task automatic command(input bit [15:0] opcode, input bit execute, output bit [15:0] status);
        bit [31:0] result;
        write_word(APF + 'h20, {31'd0, execute});
        write_word(APF, {16'h434d, opcode});
        repeat (8) @(negedge host_clk);
        read_word(APF, result);
        if (result[31:16] != 16'h4f4b) $fatal(1, "APF command %h hung or failed: %h", opcode, result);
        status = result[15:0];
    endtask

    task automatic await_result(input bit [15:0] opcode, expected);
        bit [15:0] status = 1;
        for (int poll = 0; status == 1 && poll < 256; poll++) command(opcode, 0, status);
        if (status != expected) $fatal(1, "APF command %h result %h, expected %h", opcode, status, expected);
    endtask

    task automatic upload_query;
        bit [15:0] result;
        bit [31:0] value;
        command(16'h00a4, 0, result);
        read_word(APF + 'h40, value);
        if (value != 1) $fatal(1, "The APF refused a new upload");
        read_word(APF + 'h44, value);
        if (value != BLOB) $fatal(1, "Wrong APF staging aperture");
        read_word(APF + 'h48, value);
        if (value != CDI_IMAGE_BYTES) $fatal(1, "Wrong APF size limit");
    endtask

    bit [31:0] actual;
    bit [15:0] status;
    initial begin
        commands.hstate = 0;
        commands.tstate = 0;
        commands.host_cmd_start = 0;
        repeat (10) @(negedge host_clk);
        command(16'h0011, 0, status);

        command(16'h00a0, 0, status);
        if (status != 0 || pause_request) $fatal(1, "The save query paused the machine");
        command(16'h00a0, 1, status);
        if (status != 1) $fatal(1, "Save was not acknowledged as busy");
        await_result(16'h00a0, 2);
        for (int index = 0; index < WORDS; index++) begin
            read_word(BLOB + 4 * index, actual);
            if ((index != 0 && actual !== fixture(index - 1, 0)) || !paused)
                $fatal(1, "Missing prefetched word at %0d: %h instead of %h", index - 1, actual, fixture(index - 1, 0));
            if (index == 37) begin
                read_word(BLOB + 4 * index, actual);
                if (actual !== fixture(index, 0)) $fatal(1, "A repeated read lost the preceding response");
            end
            repeat (29) @(negedge host_clk);
        end
        read_word(BLOB + CDI_IMAGE_BYTES, actual);
        if (actual !== fixture(WORDS - 1, 0)) $fatal(1, "The last read response was not retained");
        if (paused || captures != 1) $fatal(1, "The full APF read did not release the pause");

        upload_query();
        write_word(BLOB, fixture(0, 1));
        write_word(BLOB + 8, fixture(2, 1));
        command(16'h00a4, 1, status);
        if (status != 3 || restores != 0 || pause_request) $fatal(1, "An incomplete or unordered upload reached the engine");

        upload_query();
        force_stall = 1;
        for (int index = 0; index <= 1024; index++) write_word(BLOB + 4 * index, fixture(index, 1));
        force_stall = 0;
        command(16'h00a4, 1, status);
        if (status != 3 || restores != 0) $fatal(1, "An overflowing upload reached the engine");

        upload_query();
        write_word(BLOB, fixture(0, 1));
        repeat (TIMEOUT + 20) @(negedge host_clk);
        if (pause_request || !load_error) $fatal(1, "An abandoned upload did not expire");

        upload_query();
        for (int index = 0; index < WORDS; index++) begin
            write_word(BLOB + 4 * index, fixture(index, 1));
            if (pause_request) $fatal(1, "The core paused before the restore request");
            if (index != WORDS - 1) repeat (54) @(negedge host_clk);
        end
        command(16'h00a4, 1, status);
        if (status != 1) $fatal(1, "Restore was not acknowledged as busy");
        await_result(16'h00a4, 2);
        repeat (6) @(negedge host_clk);
        if (restores != 1 || paused || protect_restore_media) $fatal(1, "The restore did not complete cleanly");
        command(16'h00a0, 1, status);
        if (status != 1) $fatal(1, "A save could not follow a restore immediately");
        command(16'h0010, 0, status);
        repeat (6) @(negedge host_clk);
        if (pause_request || paused) $fatal(1, "Reset Enter did not release a save in progress");
        $display("PASS: APF 00A0/00A4, full %0d-byte transfers, prefetch, rejection, timeout and retry", CDI_IMAGE_BYTES);
        $finish;
    end

    initial begin
        #2s;
        $fatal(1, "Timed out waiting for the APF state transport");
    end
endmodule

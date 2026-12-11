`timescale 1ns/1ps

// Exercise the full-size file and the real page copier with a burst model.
// Simple registered native ports let every serialized byte be checked.
module cdi_pocket_savestate_image_tb;
    localparam int STAGE = 'h1000000;
    localparam int FILE_BYTES = 'h28e990;
    localparam int RAM_HALFWORDS = 'h140000;
    localparam int NATIVE_WORDS = 25486;
    localparam logic [43:0] SAVED_PHASE = {18'd82992, 9'd171, 9'd148, 8'd145};
    localparam logic [255:0] DISC = 256'h18bd34f870ab7325918bc9db5004b24ae4af8b734f9a0be95d95e1ac8364c803;
    localparam logic [31:0] BIOS_CRC = 32'h312535fc, SLAVE_CRC = 32'hb1fb7896;

    bit clk = 0, reset = 1, start, restore, owner = 1, full_image = 1;
    always #5 clk = !clk;
    bit [31:0] uploaded_bytes = FILE_BYTES;
    bit identity_ready = 1;
    bit [1:0] machine_flags = 3;
    bit [31:0] boot0_crc = BIOS_CRC, boot1_crc = SLAVE_CRC;
    bit [255:0] disc_id = DISC;
    wire active, done, error, restore_commit;

    wire native_hold, native_write, phase_write;
    wire [2:0] native_block;
    wire [13:0] native_addr;
    wire [31:0] native_data_in;
    bit [31:0] native_data_out;
    bit [43:0] phase = SAVED_PHASE;
    wire [43:0] phase_data;
    bit [2:0] native_wait, phase_wait;
    bit [31:0] native_words[6][16384];
    int native_writes, live_writes, stage_writes, phase_writes;
    bit allow_restore;
    wire native_ready = native_hold && native_wait == 0;

    wire memory_read, memory_write;
    wire [24:0] memory_addr;
    wire [15:0] memory_write_data;
    bit [15:0] memory_data;
    bit memory_valid;
    bit [15:0] sdram_words[16777216];
    bit [2:0] beats;
    bit write_recovery;
    bit [23:0] burst_addr;
    wire busy = beats != 0 || write_recovery;
    bit [7:0] refresh_count;
    wire grant = refresh_count != 199 && phase_wait == 0;

    cdi_savestate_image dut (
        .clk, .reset, .owner, .grant, .start, .full_image, .restore, .uploaded_bytes,
        .first_page(10'd0), .page_count(10'd0), .active, .done, .error, .restore_commit,
        .identity_ready, .machine_flags, .boot0_crc, .boot1_crc, .disc_id,
        .phase, .phase_write, .phase_data, .native_hold, .native_write, .native_block,
        .native_addr, .native_data_in, .native_data_out, .native_ready,
        .memory_busy(busy), .memory_valid, .memory_data, .memory_addr, .memory_read,
        .memory_write, .memory_write_data
    );

    always @(posedge clk) begin
        refresh_count <= refresh_count == 199 ? 8'd0 : refresh_count + 1'b1;
        memory_valid <= 0;
        write_recovery <= memory_write;
        if (memory_read) begin
            if (busy || !grant || memory_addr[2:0] != 0) $fatal(1, "Invalid SDRAM burst request");
            burst_addr <= memory_addr[24:1];
            beats <= 4;
        end else if (beats != 0) begin
            memory_data <= sdram_words[burst_addr];
            burst_addr <= burst_addr + 1'b1;
            beats <= beats - 1'b1;
            memory_valid <= 1;
        end
        if (memory_write) begin
            if (busy || !grant || memory_addr[0]) $fatal(1, "Invalid SDRAM write request");
            sdram_words[memory_addr[24:1]] <= memory_write_data;
            if (memory_addr < 25'(STAGE)) begin
                if (!allow_restore || !restore_commit) $fatal(1, "Live RAM changed before validation");
                live_writes <= live_writes + 1;
            end else begin
                if (restore || memory_addr >= 25'(STAGE + FILE_BYTES)) $fatal(1, "Invalid staging write");
                stage_writes <= stage_writes + 1;
            end
        end

        if (native_hold) native_data_out <= native_words[native_block][native_addr];
        if (native_wait != 0) native_wait <= native_wait - 1'b1;
        if (native_write) begin
            if (!allow_restore || !restore_commit || !native_ready) $fatal(1, "Native write before validation or ready");
            native_words[native_block][native_addr] <= native_data_in;
            native_writes <= native_writes + 1;
            if (native_block == 3 && native_addr < 'h2000) native_wait <= 5;
        end
        if (phase_wait != 0) phase_wait <= phase_wait - 1'b1;
        if (phase_write) begin
            if (!allow_restore || !restore_commit || phase_wait != 0 || native_writes != NATIVE_WORDS)
                $fatal(1, "Cadence restored before the other ports finished");
            phase <= phase_data;
            phase_wait <= 6;
            phase_writes <= phase_writes + 1;
        end
    end

    function automatic int physical(input int word_index);
        return word_index + (word_index >= 'h100000 ? 'h40000 : 0);
    endfunction

    function automatic logic [15:0] ram_fixture(input int word_index);
        return 16'((word_index * 109) ^ (word_index >> 6) ^ 'hb13f);
    endfunction

    function automatic logic [31:0] native_fixture(input int port_id, input int word_index);
        return ((32'h35d2a10f ^ (32'h19281703 * (port_id + 1))) + 20483 * word_index) ^ (word_index << 18);
    endfunction

    function automatic logic [31:0] file_word(input int byte_offset);
        return {sdram_words[(STAGE + byte_offset) / 2], sdram_words[(STAGE + byte_offset) / 2 + 1]};
    endfunction

    // Reference by byte with an independently generated reflected CRC table.
    function automatic logic [31:0] crc_reference;
        logic [31:0] table_crc[256];
        logic [31:0] crc;
        logic [15:0] halfword;
        for (int index = 0; index < 256; index++) begin
            crc = 32'(index);
            for (int i = 0; i < 8; i++) crc = (crc & 1) ? (crc >> 1) ^ 32'hedb88320 : crc >> 1;
            table_crc[index] = crc;
        end
        crc = '1;
        for (int word_index = (STAGE + 64) / 2; word_index < (STAGE + FILE_BYTES) / 2; word_index++) begin
            halfword = sdram_words[word_index];
            crc = table_crc[crc[7:0] ^ halfword[15:8]] ^ (crc >> 8);
            crc = table_crc[crc[7:0] ^ halfword[7:0]] ^ (crc >> 8);
        end
        return ~crc;
    endfunction

    task automatic put_file_word(input int byte_offset, input logic [31:0] value);
        sdram_words[(STAGE + byte_offset) / 2] = value[31:16];
        sdram_words[(STAGE + byte_offset) / 2 + 1] = value[15:0];
    endtask

    task automatic check_section(input int byte_offset, block_id, base, count, width);
        logic [31:0] expected, actual, in_file;
        logic [15:0] word_value;
        int current_byte;
        for (int element = 0; element < count; element++) begin
            expected = native_fixture(block_id, base + element) & (32'hffffffff >> (32 - 8 * width));
            in_file = 0;
            for (int i = 0; i < width; i++) begin
                current_byte = byte_offset + element * width + i;
                word_value = sdram_words[(STAGE + current_byte) / 2];
                in_file = {in_file[23:0], (current_byte & 1) == 0 ? word_value[15:8] : word_value[7:0]};
            end
            actual = restore ? native_words[block_id][base + element] : in_file;
            if (actual !== expected)
                $fatal(1, "Block %0d address %h restored=%b value=%h expected=%h", block_id, base + element, restore, actual, expected);
        end
    endtask

    task automatic check_local_state;
        check_section('h280040, 2, 'h0000, 8192, 2);
        check_section('h284040, 5, 'h0000, 8192, 1);
        check_section('h286040, 1, 'h0100, 256, 3);
        check_section('h286340, 4, 'h0000, 256, 1);
        check_section('h286440, 2, 'h2120, 64, 2);
        check_section('h2864c0, 2, 'h2180, 64, 2);
        check_section('h286550, 3, 'h0000, 8192, 4);
        check_section('h28e558, 0, 'h0000, 70, 4);
        check_section('h28e670, 1, 'h0000, 141, 4);
        check_section('h28e8a4, 2, 'h2000, 13, 4);
        check_section('h28e8d8, 2, 'h2100, 3, 4);
        check_section('h28e8e4, 2, 'h2108, 7, 4);
        check_section('h28e900, 2, 'h2160, 2, 4);
        check_section('h28e908, 2, 'h21c0, 2, 4);
        check_section('h28e910, 3, 'h2000, 6, 4);
        check_section('h28e928, 4, 'h0100, 12, 4);
        check_section('h28e958, 4, 'h0110, 10, 4);
        check_section('h28e980, 4, 'h011c, 4, 4);
    endtask

    task automatic request(input bit loading);
        restore = loading;
        start = 1;
        @(negedge clk);
        start = 0;
    endtask

    task automatic expect_success;
        wait (!active);
        @(negedge clk);
        if (!done || error || restore_commit || phase_wait != 0) $fatal(1, "State operation failed or did not drain");
    endtask

    task automatic expect_rejection;
        request(1);
        wait (!active);
        @(negedge clk);
        if (done || !error || restore_commit || live_writes != 0 || native_writes != 0 || phase_writes != 0)
            $fatal(1, "Bad image was accepted or touched the live machine");
    endtask

    initial begin
        logic [31:0] saved_crc;
        for (int index = 0; index < RAM_HALFWORDS; index++)
            sdram_words[physical(index)] = ram_fixture(index);
        for (int block_id = 0; block_id < 6; block_id++)
            for (int index = 0; index < 16384; index++)
                native_words[block_id][index] = native_fixture(block_id, index);
        repeat (4) @(negedge clk);
        reset = 0;
        request(0);
        expect_success();
        saved_crc = crc_reference();
        if (file_word(0) != 32'h43444953 || file_word(4) != 1 || file_word(8) != FILE_BYTES ||
            file_word(12) != 32'h43444931 || file_word(16) != 3 || file_word(20) != BIOS_CRC ||
            file_word(24) != SLAVE_CRC || file_word(28) != saved_crc || stage_writes != FILE_BYTES / 2)
            $fatal(1, "Invalid base CD-i header or CRC");
        for (int index = 0; index < 8; index++)
            if (file_word(32 + index * 4) != DISC[255 - index * 32 -: 32]) $fatal(1, "Wrong disc identity");
        for (int index = 0; index < RAM_HALFWORDS; index++)
            if (sdram_words[(STAGE + 64) / 2 + index] != ram_fixture(index)) $fatal(1, "Wrong bulk RAM data");
        for (int index = 'h286540; index < 'h286550; index += 4)
            if (file_word(index) != 0) $fatal(1, "Reserved bytes were not zero");
        if ({file_word('h28e550), file_word('h28e554)} != {20'd0, SAVED_PHASE}) $fatal(1, "Wrong CDIC phase");
        check_local_state();
        $display("Captured %0d bytes, CRC %08x, and checked every section", FILE_BYTES, saved_crc);

        uploaded_bytes = FILE_BYTES - 4;
        expect_rejection();
        uploaded_bytes = FILE_BYTES + 4;
        expect_rejection();
        uploaded_bytes = FILE_BYTES;
        full_image = 0;
        expect_rejection();
        full_image = 1;
        put_file_word(4, 2);
        expect_rejection();
        put_file_word(4, 1);
        put_file_word(8, FILE_BYTES - 4);
        expect_rejection();
        put_file_word(8, FILE_BYTES);
        put_file_word(12, 32'h54455354);
        expect_rejection();
        put_file_word(12, 32'h43444931);
        machine_flags = 2;
        expect_rejection();
        machine_flags = 1;
        expect_rejection();
        machine_flags = 3;
        boot0_crc ^= 32'd1;
        expect_rejection();
        boot0_crc = BIOS_CRC;
        boot1_crc ^= 32'd1;
        expect_rejection();
        boot1_crc = SLAVE_CRC;
        disc_id ^= 256'd1;
        expect_rejection();
        disc_id = DISC;
        identity_ready = 0;
        expect_rejection();
        identity_ready = 1;

        sdram_words[(STAGE + FILE_BYTES) / 2 - 1] ^= 16'd1;
        expect_rejection();
        sdram_words[(STAGE + FILE_BYTES) / 2 - 1] ^= 16'd1;
        put_file_word('h28e554, {SAVED_PHASE[31:8], 8'd147});
        put_file_word(28, crc_reference());
        expect_rejection();
        put_file_word('h28e554, SAVED_PHASE[31:0]);
        put_file_word('h286540, 32'd1);
        put_file_word(28, crc_reference());
        expect_rejection();
        put_file_word('h286540, 32'd0);
        put_file_word(28, saved_crc);

        request(1);
        repeat (200) @(negedge clk);
        disc_id ^= 256'd1;
        wait (!active);
        @(negedge clk);
        if (!error || live_writes != 0 || native_writes != 0) $fatal(1, "Identity change was not rejected");
        disc_id = DISC;

        for (int index = 0; index < RAM_HALFWORDS; index++) sdram_words[physical(index)] = 16'hdead;
        for (int block_id = 0; block_id < 6; block_id++)
            for (int index = 0; index < 16384; index++) native_words[block_id][index] = 32'hdeadbeef;
        phase = 0;
        allow_restore = 1;
        request(1);
        expect_success();
        check_local_state();
        for (int index = 0; index < RAM_HALFWORDS; index++)
            if (sdram_words[physical(index)] !== ram_fixture(index)) $fatal(1, "Wrong restored RAM at %h", index);
        if (live_writes != RAM_HALFWORDS || phase != SAVED_PHASE || phase_writes != 1 ||
            native_words[4]['h10c] != 32'hdeadbeef || native_words[1]['h1ff] != {8'd0, 24'(native_fixture(1, 'h1ff))})
            $fatal(1, "Restore missed a section or touched an unrelated port");
        $display("PASS: complete staged capture, validation before writes and restore of RAM, local state and phase");
        $finish;
    end

    initial begin
        #500ms;
        $fatal(1, "Timed out waiting for the complete state image");
    end
endmodule

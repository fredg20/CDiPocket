`timescale 1ns/1ps

// Exercise the real APF bridge with a small state model before wiring a CD-i snapshot.
module cdi_pocket_savestate_transport_tb;
    import cdi_savestate_format::*;
    localparam [31:0] APF = 32'hF8000000;
    localparam [31:0] STATE_BUFFER = 32'h17000000;
    localparam [31:0] LAYOUT_ID = 32'h54455354;
    localparam int PAYLOAD_WORDS = 2051;
    localparam int WORD_COUNT = HEADER_WORDS + PAYLOAD_WORDS;
    localparam int STATE_SIZE = WORD_COUNT * 4;
    localparam [31:0] BIOS_CRC = 32'hBE9A65B9;
    localparam [31:0] SLAVE_CRC = 32'h3B540230;
    // Reference disc_identity.py digest of b"CDIP" followed by 1 MiB + 17 zero bytes.
    localparam [255:0] DISC_ID = 256'h442cb816bc346c5ff09c978dbcf9a9177c5c5b3fc67b0f0acaf49b37ad271315;

    bit clk = 0;
    always #5 clk = ~clk;

    bit [31:0] address, write_data;
    bit rd, wr;
    wire [31:0] apf_data;
    wire save_request, load_request;
    bit save_ack, load_ack;
    wire save_busy, load_busy;
    bit save_ok, load_ok, load_error;

    core_bridge_cmd apf (
        .clk, .bridge_endian_little(1'b0), .bridge_addr(address),
        .bridge_rd(rd), .bridge_rd_data(apf_data), .bridge_wr(wr), .bridge_wr_data(write_data),
        .status_boot_done(1'b1), .status_setup_done(1'b1), .status_running(1'b1),
        .savestate_supported(1'b1), .savestate_addr(STATE_BUFFER),
        .savestate_size(STATE_SIZE), .savestate_maxloadsize(STATE_SIZE),
        .savestate_start(save_request), .savestate_start_ack(save_ack),
        .savestate_start_busy(save_busy), .savestate_start_ok(save_ok), .savestate_start_err(1'b0),
        .savestate_load(load_request), .savestate_load_ack(load_ack),
        .savestate_load_busy(load_busy), .savestate_load_ok(load_ok), .savestate_load_err(load_error),
        .target_dataslot_read(1'b0), .target_dataslot_write(1'b0),
        .target_dataslot_getfile(1'b0), .target_dataslot_openfile(1'b0),
        .datatable_addr(10'd0), .datatable_wren(1'b0), .datatable_data(32'd0)
    );

    bit [31:0] live_pc = 32'h0042ACE8;
    bit [31:0] live_ram = 32'h12345678;
    bit [31:0] live_lba = 400;
    bit advance;
    bit identity_ready = 1;
    bit [1:0] machine_flags = 2'b01;
    bit [255:0] live_disc_id = DISC_ID;

    bit [31:0] captured [0:WORD_COUNT-1];
    bit [31:0] incoming [0:WORD_COUNT-1];
    bit [31:0] file_words [0:WORD_COUNT-1];
    wire [31:0] byte_offset = address - STATE_BUFFER;
    wire upload_word = wr && !load_busy && byte_offset < 32'h10000;
    wire buffer_selected = byte_offset < STATE_SIZE && address[1:0] == 0;
    wire [$clog2(WORD_COUNT)-1:0] word_index = byte_offset[$clog2(WORD_COUNT)+1:2];
    wire [31:0] read_data = buffer_selected ? captured[word_index] : apf_data;

    bit save_request_q, load_request_q;
    bit capturing, load_valid;
    bit [5:0] load_work;
    int capture_index;
    logic [31:0] capture_crc;
    wire consume = load_request && !load_request_q;
    wire image_valid;
    integer saves, loads;
    assign save_busy = capturing;
    assign load_busy = load_work != 0;

    cdi_savestate_validator #(.LAYOUT_ID(LAYOUT_ID), .PAYLOAD_WORDS(PAYLOAD_WORDS)) validator (
        .clk, .reset(1'b0), .write_word(upload_word), .byte_offset, .write_data, .consume,
        .identity_ready, .machine_flags, .boot0_crc(BIOS_CRC), .boot1_crc(SLAVE_CRC),
        .disc_id(live_disc_id), .image_valid
    );

    logic [31:0] capture_data;
    always_comb begin
        case (capture_index)
            0: capture_data = live_pc;
            1: capture_data = live_ram;
            2: capture_data = live_lba;
            default: capture_data = 32'ha55a5aa5 ^ (capture_index * 32'h01234567);
        endcase
    end
    wire [31:0] next_capture_crc = crc_word(capture_crc, capture_data);

    always @(posedge clk) begin
        save_request_q <= save_request;
        load_request_q <= load_request;
        save_ack <= 0;
        load_ack <= 0;

        if (advance) begin
            live_pc <= live_pc + 2;
            live_ram <= live_ram + 1;
            live_lba <= live_lba + 1;
        end

        if (save_request && !save_request_q) begin
            save_ack <= 1;
            capturing <= 1;
            capture_index <= 0;
            capture_crc <= 32'hffffffff;
            save_ok <= 0;
            saves <= saves + 1;
        end else if (save_busy) begin
            captured[HEADER_WORDS + capture_index] <= capture_data;
            capture_crc <= next_capture_crc;
            capture_index <= capture_index + 1;
            if (capture_index == PAYLOAD_WORDS - 1) begin
                for (int index = 0; index < HEADER_WORDS; index++)
                    captured[index] <= header_word(index, STATE_SIZE, LAYOUT_ID, {30'd0, machine_flags},
                                                   BIOS_CRC, SLAVE_CRC, ~next_capture_crc, live_disc_id);
                save_ok <= 1;
                capturing <= 0;
            end
        end

        if (upload_word && buffer_selected) begin
            incoming[word_index] <= write_data;
        end

        if (consume) begin
            load_ack <= 1;
            load_work <= 6'd32;
            load_valid <= image_valid;
            load_ok <= 0;
            load_error <= 0;
            loads <= loads + 1;
        end else if (load_busy) begin
            load_work <= load_work - 1'b1;
            if (load_work == 1) begin
                if (load_valid) begin
                    live_pc <= incoming[HEADER_WORDS];
                    live_ram <= incoming[HEADER_WORDS + 1];
                    live_lba <= incoming[HEADER_WORDS + 2];
                    load_ok <= 1;
                end else begin
                    load_error <= 1;
                end
            end
        end
    end

    task automatic write_word(input [31:0] addr, input [31:0] value);
        @(negedge clk);
        address = addr;
        write_data = value;
        wr = 1;
        @(negedge clk);
        wr = 0;
    endtask

    task automatic read_word(input [31:0] addr, output [31:0] value);
        @(negedge clk);
        address = addr;
        rd = 1;
        repeat (2) @(negedge clk);
        value = read_data;
        rd = 0;
    endtask

    task automatic expect_word(input [31:0] addr, input [31:0] expected);
        reg [31:0] value;
        read_word(addr, value);
        if (value !== expected) $fatal(1, "Bridge %h: got %h, expected %h", addr, value, expected);
    endtask

    task automatic command(input [15:0] opcode, input bit request, input [15:0] result);
        write_word(APF + 'h20, {31'd0, request});
        write_word(APF, {16'h434D, opcode});
        repeat (8) @(negedge clk);
        expect_word(APF, {16'h4F4B, result});
    endtask

    task automatic expect_live(input [31:0] pc, ram_word, lba);
        if ({live_pc, live_ram, live_lba} !== {pc, ram_word, lba})
            $fatal(1, "Live fixture changed unexpectedly: %h %h %0d", live_pc, live_ram, live_lba);
    endtask

    task automatic request_restore(input [15:0] expected);
        command(16'h00A4, 1, 1);
        command(16'h00A4, 0, 1);
        repeat (32) @(negedge clk);
        command(16'h00A4, 0, expected);
    endtask

    task automatic upload_file(input int words, input int skipped_word = -1);
        for (int index = 0; index < words; index++) begin
            if (index % 1024 == 0) repeat (3) @(negedge clk);
            if (index != skipped_word)
                write_word(STATE_BUFFER + 4*index, file_words[index]);
        end
    endtask

    task automatic reject_corruption(input int index);
        file_words[index] ^= 32'd1;
        upload_file(WORD_COUNT);
        request_restore(3);
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        file_words[index] ^= 32'd1;
    endtask

    initial begin
        apf.hstate = 0;
        apf.tstate = 0;
        apf.host_cmd_start = 0;
        repeat (6) @(negedge clk);
        // zlib.crc32(b"12345678") == 0x9ae0daaf checks byte and bit order.
        if (~crc_word(crc_word(32'hffffffff, 32'h31323334), 32'h35363738) != 32'h9ae0daaf)
            $fatal(1, "CRC byte order differs from the file format");

        command(16'h00A0, 0, 0);
        expect_word(APF + 'h40, 1);
        expect_word(APF + 'h44, STATE_BUFFER);
        expect_word(APF + 'h48, STATE_SIZE);
        command(16'h00A4, 0, 0);
        expect_word(APF + 'h40, 1);
        expect_word(APF + 'h44, STATE_BUFFER);
        expect_word(APF + 'h48, STATE_SIZE);
        if (saves != 0 || loads != 0) $fatal(1, "A query started an operation");

        command(16'h00A0, 1, 1);
        command(16'h00A0, 0, 1);
        wait (save_ok);
        command(16'h00A0, 0, 2);
        expect_word(STATE_BUFFER, MAGIC);
        expect_word(STATE_BUFFER + 4, FORMAT_VERSION);
        expect_word(STATE_BUFFER + 8, STATE_SIZE);
        expect_word(STATE_BUFFER + 16, 32'd1);
        expect_word(STATE_BUFFER + 32, DISC_ID[255:224]);
        expect_word(STATE_BUFFER + HEADER_BYTES, live_pc);
        expect_word(STATE_BUFFER + HEADER_BYTES + 4, live_ram);
        expect_word(STATE_BUFFER + HEADER_BYTES + 8, live_lba);
        for (integer index = 0; index < WORD_COUNT; index++)
            read_word(STATE_BUFFER + 4*index, file_words[index]);

        advance = 1;
        @(negedge clk);
        advance = 0;
        expect_live(32'h0042ACEA, 32'h12345679, 401);

        upload_file(WORD_COUNT - 1);
        request_restore(3);
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        for (int index = 0; index < 9; index++) reject_corruption(index);
        reject_corruption(1024); // First word of the second transfer block.
        upload_file(WORD_COUNT, 2048);
        request_restore(3);
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        upload_file(WORD_COUNT);
        write_word(STATE_BUFFER + STATE_SIZE, 32'h01234567);
        request_restore(3);
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        upload_file(WORD_COUNT);
        live_disc_id = ~DISC_ID;
        request_restore(3);
        live_disc_id = DISC_ID;
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        upload_file(WORD_COUNT);
        identity_ready = 0;
        request_restore(3);
        identity_ready = 1;
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        request_restore(3); // The previous attempt consumed its upload.
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        upload_file(WORD_COUNT);
        request_restore(2);
        expect_live(32'h0042ACE8, 32'h12345678, 400);
        advance = 1;
        @(negedge clk);
        advance = 0;
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        if (saves != 1 || loads != 17) $fatal(1, "Unexpected number of APF operations");
        $display("PASS: APF Save State format %0d, %0d bytes, 16 unsuccessful restores and valid retry", FORMAT_VERSION, STATE_SIZE);
        $finish;
    end

    initial #2000000 $fatal(1, "APF Save State transport timed out");
endmodule

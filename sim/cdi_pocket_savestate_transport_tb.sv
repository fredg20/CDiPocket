`timescale 1ns/1ps

// Exercise the real APF bridge with a small state model before wiring a CD-i snapshot.
module cdi_pocket_savestate_transport_tb;
    localparam [31:0] APF = 32'hF8000000;
    localparam [31:0] STATE_BUFFER = 32'h17000000;
    localparam [31:0] STATE_SIZE = 24;
    localparam [31:0] MAGIC = 32'h43445354;
    localparam [31:0] FORMAT_VERSION = 1;
    localparam [31:0] DISC_ID = 32'hC01DF00D;
    localparam integer WORD_COUNT = 6;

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

    bit [31:0] captured [0:WORD_COUNT-1];
    bit [31:0] incoming [0:WORD_COUNT-1];
    bit [WORD_COUNT-1:0] received;
    bit [31:0] file_words [0:WORD_COUNT-1];
    wire buffer_selected = address >= STATE_BUFFER && address < STATE_BUFFER + STATE_SIZE && address[1:0] == 0;
    wire [2:0] word_index = address[4:2];
    wire [31:0] read_data = buffer_selected ? captured[word_index] : apf_data;

    bit save_request_q, load_request_q;
    bit [5:0] save_work, load_work;
    integer saves, loads;
    assign save_busy = save_work != 0;
    assign load_busy = load_work != 0;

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
            save_work <= 6'd32;
            save_ok <= 0;
            saves <= saves + 1;
        end else if (save_busy) begin
            save_work <= save_work - 1'b1;
            if (save_work == 1) begin
                captured <= '{MAGIC, FORMAT_VERSION, DISC_ID, live_pc, live_ram, live_lba};
                save_ok <= 1;
            end
        end

        if (wr && buffer_selected && !load_busy) begin
            incoming[word_index] <= write_data;
            if (word_index == 0) received <= 1;
            else received[word_index] <= 1;
        end

        if (load_request && !load_request_q) begin
            load_ack <= 1;
            load_work <= 6'd32;
            load_ok <= 0;
            load_error <= 0;
            loads <= loads + 1;
        end else if (load_busy) begin
            load_work <= load_work - 1'b1;
            if (load_work == 1) begin
                received <= 0;
                if (&received && incoming[0] == MAGIC && incoming[1] == FORMAT_VERSION && incoming[2] == DISC_ID) begin
                    live_pc <= incoming[3];
                    live_ram <= incoming[4];
                    live_lba <= incoming[5];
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

    task automatic restore_file(input integer words, input [15:0] expected);
        for (integer index = 0; index < words; index++)
            write_word(STATE_BUFFER + 4*index, file_words[index]);
        command(16'h00A4, 1, 1);
        command(16'h00A4, 0, 1);
        repeat (32) @(negedge clk);
        command(16'h00A4, 0, expected);
    endtask

    initial begin
        apf.hstate = 0;
        apf.tstate = 0;
        apf.host_cmd_start = 0;
        repeat (6) @(negedge clk);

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
        repeat (32) @(negedge clk);
        command(16'h00A0, 0, 2);
        expect_word(STATE_BUFFER, MAGIC);
        expect_word(STATE_BUFFER + 4, FORMAT_VERSION);
        expect_word(STATE_BUFFER + 8, DISC_ID);
        expect_word(STATE_BUFFER + 12, live_pc);
        expect_word(STATE_BUFFER + 16, live_ram);
        expect_word(STATE_BUFFER + 20, live_lba);
        for (integer index = 0; index < WORD_COUNT; index++)
            read_word(STATE_BUFFER + 4*index, file_words[index]);

        advance = 1;
        @(negedge clk);
        advance = 0;
        expect_live(32'h0042ACEA, 32'h12345679, 401);

        restore_file(WORD_COUNT - 1, 3);
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        file_words[2] = ~DISC_ID;
        restore_file(WORD_COUNT, 3);
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        file_words[2] = DISC_ID;
        file_words[1] = FORMAT_VERSION + 1;
        restore_file(WORD_COUNT, 3);
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        file_words[1] = FORMAT_VERSION;
        restore_file(WORD_COUNT, 2);
        expect_live(32'h0042ACE8, 32'h12345678, 400);
        advance = 1;
        @(negedge clk);
        advance = 0;
        expect_live(32'h0042ACEA, 32'h12345679, 401);
        if (saves != 1 || loads != 4) $fatal(1, "Unexpected number of APF operations");
        $display("PASS: APF Save State transport, valid restore and three rejected fixtures");
        $finish;
    end

    initial #100000 $fatal(1, "APF Save State transport timed out");
endmodule

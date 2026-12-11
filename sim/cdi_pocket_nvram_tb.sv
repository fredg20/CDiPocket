`timescale 1ns/1ps

module cdi_pocket_nvram_tb;
    localparam [31:0] APF = 32'hF8000000;
    localparam [31:0] SAVE = 32'h13000000;
    localparam [31:0] TABLE = 32'hF8002000;
    localparam integer NVRAM_INDEX = 6;

    reg host_clk = 0, clk = 0;
    always #5 host_clk = ~host_clk;
    always #13 clk = ~clk;

    reg [31:0] address = 0, write_data = 0;
    reg wr = 0, rd = 0;
    wire [31:0] apf_data, save_data;
    wire save_hit, reset_n, reset_n_core, core_idle, ready, complete;
    wire slot_read, slot_write, slot_read_ok, slot_read_ack, slot_write_ok;
    wire [15:0] read_id, write_id;
    wire [31:0] slot_size;
    wire [9:0] datatable_addr;
    wire datatable_wren;
    wire [31:0] read_data = address[31:24] == 8'hF8 ? apf_data : save_hit ? save_data : 32'd0;

    core_bridge_cmd apf (
        .clk(host_clk), .reset_n, .bridge_endian_little(1'b0),
        .bridge_addr(address), .bridge_wr(wr), .bridge_wr_data(write_data),
        .bridge_rd(rd), .bridge_rd_data(apf_data), .status_boot_done(1'b1),
        .status_setup_done(ready && complete), .status_running(reset_n),
        .dataslot_requestread(slot_read), .dataslot_requestread_id(read_id),
        .dataslot_requestread_ack(slot_read && (read_id != 16'd3 || slot_read_ack)),
        .dataslot_requestread_ok(read_id != 16'd3 || slot_read_ok),
        .dataslot_requestwrite(slot_write), .dataslot_requestwrite_id(write_id),
        .dataslot_requestwrite_size(slot_size), .dataslot_requestwrite_ack(slot_write),
        .dataslot_requestwrite_ok(slot_write_ok), .dataslot_allcomplete(complete),
        .datatable_addr, .datatable_wren, .datatable_data(32'd8192), .datatable_q()
    );

    wire [12:0] nvram_addr;
    wire [7:0] restore_data, backup_data;
    wire restore_write;
    cdi_pocket_nvram dut (
        .host_clk, .host_reset_n(reset_n), .slot_write, .slot_write_id(write_id),
        .slot_size, .slot_write_ok, .slots_complete(complete), .slot_read,
        .slot_read_id(read_id), .slot_read_ack, .slot_read_ok, .ready,
        .datatable_addr, .datatable_wren,
        .bridge_addr(address), .bridge_rd(rd), .bridge_wr(wr), .bridge_wr_data(write_data),
        .bridge_hit(save_hit), .bridge_rd_data(save_data), .clk, .core_idle, .nvram_addr,
        .nvram_restore_data(restore_data), .nvram_restore_write(restore_write),
        .nvram_backup_data(backup_data)
    );

    reg [12:0] cpu_address = 0;
    reg [7:0] cpu_din = 0;
    wire [7:0] cpu_dout;
    reg cpu_cs = 0, cpu_write = 0;
    wire cpu_ack;
    reg [55:0] host_rtc = 56'h00261203123456;
    reg rtc_write = 0, rtc_high = 0;
    reg [31:0] rtc_data_in = 0;
    wire [31:0] rtc_data_out;
    synch_3 reset_sync (.clk(clk), .i(reset_n), .o(reset_n_core));
    mk48t08b nvram (
        .clk, .reset(!reset_n_core || !core_idle), .cpu_address, .cpu_din, .cpu_dout,
        .cs(cpu_cs), .write_strobe(cpu_write), .bus_ack(cpu_ack),
        .nvram_backup_restore_adr(nvram_addr), .nvram_restore_data(restore_data),
        .nvram_backup_data(backup_data), .nvram_restore_write(restore_write),
        .nvram_allow_cpu_access(core_idle), .hps_rtc({9'd0, host_rtc}),
        .snapshot_rtc_write(rtc_write), .snapshot_rtc_high(rtc_high),
        .snapshot_rtc_in(rtc_data_in), .snapshot_rtc_out(rtc_data_out)
    );

    task automatic write_word(input [31:0] addr, input [31:0] value);
        @(negedge host_clk);
        address = addr;
        write_data = value;
        wr = 1;
        @(negedge host_clk);
        wr = 0;
    endtask

    task automatic read_word(input [31:0] addr, output reg [31:0] value);
        @(negedge host_clk);
        address = addr;
        rd = 1;
        repeat (2) @(negedge host_clk);
        value = read_data;
        rd = 0;
    endtask

    task automatic expect_word(input [31:0] addr, input [31:0] expected);
        reg [31:0] value;
        read_word(addr, value);
        if (value !== expected)
            $fatal(1, "Read at %h returned %h, expected %h", addr, value, expected);
    endtask

    task automatic expect_table_size(input integer index, input [31:0] expected);
        @(negedge host_clk);
        address = TABLE + index * 8 + 4;
        repeat (4) @(negedge host_clk);
        expect_word(address, expected);
    endtask

    task automatic command(input [15:0] opcode, input [15:0] result);
        write_word(APF, {16'h434D, opcode});
        repeat (8) @(negedge host_clk);
        expect_word(APF, {16'h4F4B, result});
    endtask

    task automatic start_restore(input [31:0] bytes, input [15:0] result);
        write_word(APF + 'h20, 3);
        write_word(APF + 'h24, bytes);
        command(16'h0082, result);
    endtask

    task automatic expect_cpu(input [12:0] addr, input [7:0] expected);
        @(negedge clk);
        cpu_address = addr;
        cpu_cs = 1;
        @(negedge clk);
        if (!cpu_ack || cpu_dout !== expected)
            $fatal(1, "CPU read at %h returned %h, expected %h", addr, cpu_dout, expected);
        cpu_cs = 0;
        @(negedge clk);
    endtask

    task automatic cpu_store(input [12:0] addr, input [7:0] data);
        @(negedge clk);
        cpu_address = addr;
        cpu_din = data;
        cpu_cs = 1;
        cpu_write = 1;
        @(negedge clk);
        cpu_cs = 0;
        cpu_write = 0;
    endtask

    function automatic [31:0] fixture(input integer index);
        fixture = 32'h12345678 ^ (index * 32'hA1021311);
    endfunction

    task automatic wait_ready;
        wait (ready && core_idle);
        repeat (4) @(negedge clk);
    endtask

    task automatic check_rtc_restore;
        reg [31:0] date_high, date_low;
        rtc_high = 0;
        @(negedge clk);
        date_low = rtc_data_out;
        rtc_high = 1;
        @(negedge clk);
        date_high = rtc_data_out;
        host_rtc = 56'h04260504112233;
        expect_cpu(13'h1ff9, 8'h33);

        rtc_high = 0;
        rtc_data_in = date_low;
        rtc_write = 1;
        @(negedge clk);
        rtc_write = 0;
        expect_cpu(13'h1ff9, 8'h33);
        rtc_high = 1;
        rtc_data_in = date_high;
        rtc_write = 1;
        @(negedge clk);
        rtc_write = 0;
        expect_cpu(13'h1ff9, 8'h56);
        expect_cpu(13'h1ffe, 8'h12);
        expect_cpu(13'h1ffc, 8'h01);
        expect_cpu(13'd1, 8'hDE);

        host_rtc = 56'h04260504112234;
        expect_cpu(13'h1ff9, 8'h34);
        expect_cpu(13'h1ffe, 8'h05);
        expect_cpu(13'h1ffc, 8'h05);
        $display("PASS: full RTC restore, atomic activation and subsequent host update");
    endtask

    integer index;
    reg [31:0] snapshot [0:2047];
    initial begin
        apf.hstate = 0;
        apf.tstate = 0;
        apf.host_cmd_start = 0;
        repeat (12) @(negedge host_clk);

        // APF reports zero bytes for an absent file even after initializing its slot.
        write_word(TABLE + NVRAM_INDEX * 8, 3);
        write_word(TABLE + NVRAM_INDEX * 8 + 4, 0);
        write_word(TABLE + (NVRAM_INDEX + 1) * 8, 4);
        write_word(TABLE + (NVRAM_INDEX + 1) * 8 + 4, 32'h1234);
        expect_table_size(NVRAM_INDEX, 0);
        command(16'h008F, 0);
        expect_table_size(NVRAM_INDEX, 8192);
        expect_table_size(NVRAM_INDEX + 1, 32'h1234);
        command(16'h0011, 0);
        repeat (4) @(negedge clk);
        expect_cpu(13'd0, 8'd0);
        cpu_store(13'd0, 8'hAA);
        expect_cpu(13'd0, 8'hAA);
        write_word(APF + 'h20, 3);
        command(16'h0080, 2);

        command(16'h0010, 0);
        expect_table_size(NVRAM_INDEX, 8192);
        write_word(APF + 'h20, 3);
        write_word(APF, 32'h434D0080);
        repeat (8) @(negedge host_clk);
        expect_word(APF, 32'h42550080);
        wait_ready();
        repeat (8) @(negedge host_clk);
        expect_word(APF, 32'h4F4B0000);
        expect_word(SAVE, 32'hAA000000);

        start_restore(8191, 2);
        start_restore(8192, 0);
        for (index = 0; index < 2048; index = index + 1)
            write_word(SAVE + 4*index, fixture(index));
        if (ready)
            $fatal(1, "Setup announced before restore was committed");
        command(16'h008F, 0);
        if (ready)
            $fatal(1, "Setup announced before the clock-domain transfer finished");
        wait_ready();
        command(16'h0011, 0);
        repeat (4) @(negedge clk);
        expect_cpu(13'd0, 8'h12);
        expect_cpu(13'd3, 8'h78);
        expect_cpu(13'h1ff9, 8'h56);
        cpu_store(13'd1, 8'hDE);
        cpu_store(13'h1ff7, 8'hAD);
        command(16'h0010, 0);

        // A previous request ID must not acknowledge the NVRAM read prematurely.
        write_word(APF + 'h20, 2);
        command(16'h0080, 0);
        write_word(APF + 'h20, 3);
        write_word(APF, 32'h434D0080);
        repeat (8) @(negedge host_clk);
        expect_word(APF, 32'h42550080);
        wait_ready();
        repeat (8) @(negedge host_clk);
        expect_word(APF, 32'h4F4B0000);
        for (index = 0; index < 2048; index = index + 1) begin
            snapshot[index] = fixture(index);
            if (index == 0) snapshot[index][23:16] = 8'hDE;
            if (index == 2045) snapshot[index][7:0] = 8'hAD;
            expect_word(SAVE + 4*index, snapshot[index]);
        end
        expect_word(SAVE + 8192, 0);

        start_restore(8192, 0);
        write_word(SAVE, 32'hFFFFFFFF);
        command(16'h008F, 0);
        write_word(APF + 'h20, 3);
        command(16'h0080, 2);
        start_restore(8192, 0);
        write_word(SAVE + 4, 32'hFFFFFFFF);
        command(16'h008F, 0);
        command(16'h0011, 0);
        repeat (4) @(negedge clk);
        expect_cpu(13'd0, 8'h12);
        expect_cpu(13'd1, 8'hDE);
        cpu_store(13'd1, 8'h00);

        // Reload the captured file after altering the live copy.
        command(16'h0010, 0);
        start_restore(8192, 0);
        for (index = 0; index < 2048; index = index + 1)
            write_word(SAVE + 4*index, snapshot[index]);
        command(16'h008F, 0);
        wait_ready();
        command(16'h0011, 0);
        repeat (4) @(negedge clk);
        expect_cpu(13'd1, 8'hDE);
        expect_cpu(13'h1ff7, 8'hAD);
        expect_cpu(13'h1ff9, 8'h56);
        check_rtc_restore();
        $display("PASS: fresh save table length and snapshot, existing file restore, malformed transfer and retry");
        $finish;
    end

    initial begin
        #5000000;
        $fatal(1, "NVRAM transfer timed out");
    end
endmodule

// Functional data table for simulators without the Quartus RAM model.
`ifdef CDI_POCKET_TEST_DATATABLE
module mf_datatable (
    input wire [7:0] address_a, address_b,
    input wire clock_a, clock_b,
    input wire [31:0] data_a, data_b,
    input wire wren_a, wren_b,
    output reg [31:0] q_a, q_b
);
    reg [31:0] words [0:255];

    always @(posedge clock_a) begin
        if (wren_a)
            words[address_a] <= data_a;
        q_a <= wren_a ? data_a : words[address_a];
    end

    always @(posedge clock_b) begin
        if (wren_b)
            words[address_b] <= data_b;
        q_b <= wren_b ? data_b : words[address_b];
    end
endmodule
`endif

`timescale 1ns/1ps
module cdi_dvc_trace_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg reset = 1, play = 0;
    reg [9:0] events = 0;
    reg [159:0] cdic_context = 0;
    reg [31:0] driver_pc = 0;
    reg driver_read = 0;
    reg [15:0] driver_data = 0;
    reg driver_byte_read = 0, driver_write = 0;
    reg [7:0] driver_byte = 0;
    reg [23:0] driver_address = 0;
    reg [15:0] driver_write_data = 0;
    wire driver_control_write = 0;
    wire video_ready = 0;
    wire [31:0] driver_d0 = 0, driver_d4 = 0;
    wire [5:0] resume_valid;
    wire [95:0] resume_values;
    wire [1:0] timestamp_valid;
    wire [159:0] timestamp_values;
    wire armed;
    wire [9:0] seen;
    wire [159:0] times;
    wire [159:0] stop_context;
    wire [9:0] driver_seen;
    wire [159:0] driver_values;
    cdi_dvc_trace dut(.*);

    task pulse(input integer event_index);
        @(negedge clk);
        events[event_index] = 1;
        @(negedge clk);
        events[event_index] = 0;
    endtask

    task write_word(input [31:0] pc, input [23:0] addr, input [15:0] word);
        @(negedge clk);
        driver_pc = pc;
        driver_address = addr;
        driver_write_data = word;
        driver_write = 1;
        @(negedge clk);
        driver_write = 0;
    endtask

    task read_byte(input [31:0] pc, input [23:0] addr, input [7:0] value);
        @(negedge clk);
        driver_pc = pc;
        driver_address = addr;
        driver_byte = value;
        driver_byte_read = 1;
        @(negedge clk);
        driver_byte_read = 0;
    endtask

    task execute(input [31:0] pc, input bit reads_word, input [15:0] word);
        @(negedge clk);
        driver_pc = pc;
        driver_read = reads_word;
        driver_data = word;
        @(negedge clk);
        driver_read = 0;
    endtask

    initial begin
        repeat (2) @(negedge clk);
        reset = 0;
        pulse(8);
        if (armed || seen) $fatal(1, "Captured an event before playback");

        @(negedge clk);
        play = 1;
        pulse(0);
        if (!armed || seen != 10'd1 || times[15:0] != 0)
            $fatal(1, "Unexpected playback start or picture timestamp");
        repeat (30000) @(negedge clk);
        pulse(2);
        repeat (30000) @(negedge clk);
        pulse(2);
        pulse(4);
        cdic_context = 160'ha0ee_0042_012a_0062_0015_0020_002a_4000_0024_0024;
        pulse(8);
        cdic_context = 0;
        pulse(8);
        @(negedge clk);
        play = 0;
        pulse(9);
        if (seen != 10'b1100010101 || times[47:32] != 1 ||
            times[79:64] != 2 || times[159:144] != 2)
            $fatal(1, "First-event timestamps or event order incorrect");
        if (stop_context != 160'ha0ee_0042_012a_0062_0015_0020_002a_4000_0024_0024)
            $fatal(1, "First stop context was overwritten");

        reset = 1;
        @(negedge clk);
        if (armed || seen || times || stop_context) $fatal(1, "Trace did not clear on reset");
        reset = 0;
        play = 1;
        read_byte(32'h0042a5f4, 24'h01c120, 8'h81);
        write_word(32'h0042a60c, 24'h019836, 16'h00f4);
        write_word(32'h0043a570, 24'h019836, 16'h0000);
        execute(32'h0042a4e6,0,0);
        execute(32'h0042a4ea,1,16'h0020);
        execute(32'h0042a4f6,1,16'h0000);
        execute(32'h0042a4f6,1,16'h0001);
        execute(32'h0042a524,0,0);
        execute(32'h0042a528,0,0);
        execute(32'h0042a492,0,0);
        execute(32'h0042aca8,0,0);
        execute(32'h0042ace8,0,0);
        cdic_context = 160'hace8_0042_012a_0062_0015_0020_002a_0000_002e_db14;
        pulse(8);
        if (driver_seen != 10'b0000_111011 || driver_values != 160'h0000_0000_0000_0000_0001_0020_a524_0000_a492_0042)
            $fatal(1, "Incorrect driver context at the first stop");
        execute(32'h0042acfa,1,16'h00f4);
        write_word(32'h0042ad0c, 24'h019836, 16'h0000);
        execute(32'h0042ad00,1,16'h00f4);
        execute(32'h0042acfa,1,16'h0012);
        if (driver_seen != 10'b1111_111111 || driver_values != 160'hc120_0081_00f4_a60c_0001_0020_a524_00f4_a492_0042)
            $fatal(1, "Status write and descriptor context were not retained");

        reset = 1;
        @(negedge clk);
        reset = 0;
        write_word(32'h0042a60c, 24'h019836, 16'h00f4);
        pulse(8);
        driver_address = 24'h019838;
        execute(32'h0042acfa,1,16'h00f4);
        if (driver_seen != 10'b0000_000100 || driver_values[159:96] != 0)
            $fatal(1, "A status write from another address was attributed to this request");

        reset = 1;
        @(negedge clk);
        reset = 0;
        read_byte(32'h0042aa16, 24'h004000, 8'h90);
        read_byte(32'h0042aa26, 24'h004001, 8'h02);
        execute(32'h0042aa30,0,0);
        execute(32'h0042aa40,0,0);
        write_word(32'h0042aa46, 24'h019836, 16'h00f4);
        pulse(8);
        execute(32'h0042acfa,1,16'h00f4);
        if (driver_seen != 10'b1111_000100 || driver_values[159:96] != 64'haa30_9002_00f4_aa46)
            $fatal(1, "DMA status, error code, or branch were lost");
        $display("PASS: trace retains the matching status writer and context at the first stop");
        $finish;
    end
endmodule

module cdi_dvc_buffer_trace_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg reset = 1;
    wire video_ready = 0;
    wire [31:0] d0 = 0, d4 = 0;
    wire [5:0] resume_valid;
    wire [95:0] resume_values;
    wire [1:0] timestamp_valid;
    wire [159:0] timestamp_values;
    reg [31:0] pc = 0;
    reg byte_read = 0, word_read = 0, control_write = 0, word_write = 0;
    reg [7:0] byte_data = 1;
    reg [23:0] address = 0;
    reg [15:0] write_data = 0, read_data = 0;
    wire [9:0] seen;
    wire [159:0] values;
    localparam [23:0] TARGET = 24'hd01350;
    localparam [23:0] COLLISION = 24'hd01b50;
    cdi_dvc_buffer_trace dut(.*);

    task update_control(input [31:0] instruction, input [23:0] addr, input [15:0] data);
        pc = instruction;
        address = addr;
        write_data = data;
        control_write = 1;
        @(negedge clk);
        control_write = 0;
    endtask

    task select_buffer(input [23:0] addr);
        pc = 32'h00e53bec;
        address = addr;
        byte_read = 1;
        @(negedge clk);
        byte_read = 0;
    endtask

    task sample_fifo(input [23:0] addr, input [15:0] data);
        pc = 32'h00e5329a;
        address = addr;
        read_data = data;
        word_read = 1;
        @(negedge clk);
        word_read = 0;
    endtask

    task overrun(input [23:0] addr);
        pc = 32'h0042a5f4;
        address = addr;
        byte_read = 1;
        @(negedge clk);
        byte_read = 0;
        @(negedge clk);
        pc = 32'h0042a60c;
        write_data = 16'h00f4;
        word_write = 1;
        @(negedge clk);
        word_write = 0;
    endtask

    initial begin
        repeat (2) @(negedge clk);
        reset = 0;
        repeat (1025) @(negedge clk);
        update_control(32'h0042a56a, TARGET, 16'h0100);
        select_buffer(TARGET);
        update_control(32'h00e54714, TARGET, 16'h0000);
        update_control(32'h0042a56a, TARGET, 16'h0100);
        select_buffer(TARGET);
        select_buffer(COLLISION);
        update_control(32'h00e50cbc, COLLISION, 16'h0000);
        sample_fifo(24'he0405c, 16'h0000);
        sample_fifo(24'he0405e, 16'h0000);
        repeat (30000) @(negedge clk);
        sample_fifo(24'he0405e, 16'h2000);
        overrun(TARGET);
        if (~&seen || values != 160'h0001_0001_0001_2000_0001_00d0_1b50_0001_00d0_1350)
            $fatal(1, "Wrong descriptor age, selection details or FIFO observations: %h %h", seen, values);
        update_control(32'h00e54714, TARGET, 16'h0000);
        overrun(COLLISION);
        if (values[31:0] != 32'h00d01350)
            $fatal(1, "A later event overwrote the first overrun");

        reset = 1;
        @(negedge clk);
        reset = 0;
        repeat (1025) @(negedge clk);
        update_control(32'h0042a56a, TARGET, 16'h0100);
        update_control(32'h0042a56a, COLLISION, 16'h0100);
        overrun(TARGET);
        if (seen != 10'b1110000011 || values[31:0] != 32'h00d01350)
            $fatal(1, "A different RAM tag was reported as this descriptor's history");
        $display("PASS: buffer trace matches full addresses and associates selected descriptors with FIFO status at first overrun");
        $finish;
    end
endmodule

module cdi_dvc_resume_trace_tb;
    reg clk = 0, reset = 1;
    always #5 clk = !clk;
    reg [31:0] pc = 0;
    reg [23:0] address = 0;
    reg word_read = 0, word_write = 0;
    reg [15:0] read_data = 0, write_data = 0, milliseconds = 0;
    reg [31:0] d0 = 0, d4 = 0;
    reg fifo_read = 0, fifo_blocked = 0, video_ready = 0, freeze = 0;
    wire [5:0] valid;
    wire [95:0] values;
    wire [1:0] timestamp_valid;
    wire [159:0] timestamp_values;
    cdi_dvc_resume_trace dut (.*);

    task irq_read(input [31:0] access_pc, input [15:0] data);
        pc = access_pc;
        address = 24'he04062;
        read_data = data;
        word_read = 1;
        @(negedge clk);
        word_read = 0;
    endtask

    task reject_packet(input [15:0] time_ms, input [31:0] packet_scr, input [31:0] delta);
        milliseconds = time_ms;
        pc = 32'h00e53224;
        @(negedge clk);
        d0 = packet_scr;
        d4 = delta;
        pc = 32'h00e53238;
        @(negedge clk);
        if (delta[31]) begin
            pc = 32'h00e53242;
            @(negedge clk);
        end
        pc = 32'h00e53266;
        @(negedge clk);
        pc = 32'h00e5327c;
        @(negedge clk);
        pc = 32'h00e53312;
        @(negedge clk);
    endtask

    initial begin
        repeat (2) @(negedge clk);
        reset = 0;
        address = 24'he04060;
        word_write = 1;
        write_data = 16'hf7cf;
        @(negedge clk);
        word_write = 0;
        irq_read(32'h00e52e42, 16'h0100);
        fifo_blocked = 1;
        video_ready = 1;
        milliseconds = 10;
        @(negedge clk);
        irq_read(32'h00e52e42, 16'h0108);
        irq_read(32'h00e529ec, 16'h0100);
        irq_read(32'h00e52e42, 16'h2000);
        reject_packet(16'd11, 32'd10000, -32'sd5200);
        reject_packet(16'd25, 32'd10000, -32'sd5515);
        @(negedge clk);
        milliseconds = 27;
        freeze = 1;
        @(negedge clk);
        freeze = 0;
        if (valid != 6'b111111 || values != 96'h0011_327c_0002_0001_2000_f7cf)
            $fatal(1, "Wrong resume trace: %h %h", valid, values);
        if (timestamp_valid != 2'b11 ||
            timestamp_values != {16'd15, 16'd1, 32'd10000, -32'sd5515, 32'd10000, -32'sd5200})
            $fatal(1, "Wrong signed timestamp samples: %h %h", timestamp_valid, timestamp_values);
        reject_packet(16'd40, 32'd20000, 32'd350);
        if (timestamp_values != {16'd15, 16'd1, 32'd10000, -32'sd5515, 32'd10000, -32'sd5200})
            $fatal(1, "Post-stop comparisons changed a frozen sample");

        reset = 1;
        @(negedge clk);
        reset = 0;
        word_write = 1;
        address = 24'he04060;
        @(negedge clk);
        word_write = 0;
        // The first CPU read can observe the hardware becoming ready on
        // the same tick, while the previous blocked flag is still asserted.
        freeze = 0;
        fifo_read = 1;
        fifo_blocked = 1;
        read_data = 16'h2000;
        @(negedge clk);
        fifo_read = 0;
        fifo_blocked = 0;
        freeze = 1;
        @(negedge clk);
        if (valid != 6'b000001)
            $fatal(1, "Started a phantom gap when the first ready read coincided with hardware readiness");
        $display("PASS: trace retains signed timestamp samples and ignores comparisons made after the stop");
        $finish;
    end
endmodule

module cdi_dvc_worker_profile_tb;
    reg clk = 0, reset = 1;
    always #5 clk = !clk;
    reg play = 0, fifo_full = 0, capture = 0;
    reg [7:0] worker_state = 0;
    reg worker_read = 0, worker_write = 0;
    reg bridge_busy = 0, psram_busy = 0;
    reg [1:0] psram_read = 0, psram_write = 0;
    reg frame_committed = 0;
    wire captured;
    wire [159:0] result;
    cdi_dvc_worker_profile dut (.*);

    initial begin
        @(negedge clk);
        reset = 0;
        play = 1;
        capture = 1;
        @(negedge clk);
        @(negedge clk);
        if (captured) $fatal(1, "A profile was captured without a FIFO recovery");
        play = 0;
        capture = 0;
        @(negedge clk);
        play = 1;
        fifo_full = 1;
        @(negedge clk);

        worker_state = 33;
        worker_read = 1;
        bridge_busy = 1;
        psram_busy = 1;
        psram_read = 2;
        frame_committed = 1;
        @(negedge clk);
        frame_committed = 0;
        repeat (255) @(negedge clk);
        psram_read = 0;
        repeat (3840) @(negedge clk);
        fifo_full = 0;
        @(negedge clk);

        fifo_full = 1;
        worker_state = 34;
        worker_read = 0;
        worker_write = 1;
        psram_busy = 0;
        psram_write = 1;
        repeat (512) @(negedge clk);
        psram_write = 0;
        repeat (3584) @(negedge clk);
        fifo_full = 0;
        @(negedge clk);

        worker_state = 35;
        worker_write = 0;
        bridge_busy = 0;
        repeat (4096) @(negedge clk);
        worker_state = 36;
        capture = 1;
        @(negedge clk);
        capture = 0;
        if (!captured || result != 160'h0024_0001_0002_0002_0001_0002_0001_0001_0002_0002)
            $fatal(1, "Wrong profile at the last FIFO recovery: %h", result);

        play = 0;
        @(negedge clk);
        play = 1;
        @(negedge clk);
        if (captured) $fatal(1, "A new playback retained the previous profile");
        $display("PASS: worker profile samples the last FIFO recovery and resets on new playback");
        $finish;
    end
endmodule

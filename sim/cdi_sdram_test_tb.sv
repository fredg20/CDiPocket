`timescale 1ns/1ps

module cdi_sdram_test_tb;
    reg clk = 0, reset = 1;
    always #17 clk = ~clk;

    wire [24:0] address, shown_address;
    wire [15:0] din, dout, expected, early, observed, late;
    wire rd, wr, done, matched, busy, initialized, valid;
    wire [12:0] a;
    wire [1:0] ba, dqm;
    wire [15:0] dq;
    wire ram_clk, cke, ras, cas, we;
    reg [3:0] display_row = 0;
    reg cpu_test = 0, cpu_rd = 0;
    reg [7:0] refresh_count = 0;
    wire refresh = refresh_count == 199;
    always @(posedge clk) begin
        if (!initialized || (refresh && !busy)) refresh_count <= 0;
        else if (!refresh) refresh_count <= refresh_count + 1'b1;
    end

    cdi_sdram_test tester (
        .clk, .reset(!initialized), .busy, .refresh_due(refresh),
        .mem_valid(valid), .mem_out(dout), .raw_dq(dq), .address,
        .write_word(din), .rd, .wr, .done, .display_row, .display_address(shown_address),
        .display_expected(expected), .display_early(early), .display_read(observed),
        .display_late(late), .display_match(matched)
    );
    cdi_pocket_sdram memory_controller (
        .clk, .reset, .addr(cpu_test ? 25'h0400004 : address),
        .rd((cpu_test ? cpu_rd : rd) || refresh), .wr, .word_access(1'b1),
        .burst(!cpu_test && rd), .refresh, .din, .dout, .burstdata_valid(valid), .busy, .initialized,
        .dram_a(a), .dram_ba(ba), .dram_dq(dq), .dram_dqm(dqm), .dram_clk(ram_clk),
        .dram_cke(cke), .dram_ras_n(ras), .dram_cas_n(cas), .dram_we_n(we)
    );

    wire aliasing = $test$plusargs("ALIAS");
    wire shifted = $test$plusargs("SHIFT");
    reg [15:0] memory [0:35];
    reg [12:0] active_row;
    reg [1:0] active_bank;
    reg [5:0] read_word;
    reg [2:0] read_beats = 0;
    reg [1:0] latency = 0;
    reg drive = 0;
    reg [15:0] read_data;
    integer writes = 0, reads = 0;
    assign dq = drive ? read_data : 16'bz;

    function automatic [5:0] model_word(input [24:0] byte_address);
        reg [3:0] index;
        begin
            case ({byte_address[24:3], 3'b000})
                25'h0000000: index = 0;
                25'h0000008: index = 1;
                25'h0000800: index = 2;
                25'h0000FF8: index = 3;
                25'h0400000: index = 4;
                25'h0400008: index = aliasing ? 4 : 5;
                25'h0400800: index = 6;
                25'h047FFF8: index = 7;
                25'h1000000: index = 8;
                default: $fatal(1, "Unexpected byte address %h", byte_address);
            endcase
            model_word = {index, byte_address[2:1]};
        end
    endfunction

    always @(posedge ram_clk) begin
        drive <= 0;
        if (latency != 0) latency <= latency - 1'b1;
        if (read_beats != 0 && latency <= 1) begin
            drive <= #6 1;
            read_data <= #6 memory[read_word];
            read_word[1:0] <= read_word[1:0] + 1'b1;
            read_beats <= read_beats - 1'b1;
        end
        if (cke && initialized) case ({ras, cas, we})
            3'b011: begin
                active_row <= a;
                active_bank <= ba;
            end
            3'b100: begin
                if (!a[10] || dqm != 0 || reads != 0)
                    $fatal(1, "Expected an unmasked write before any reads");
                memory[model_word({active_bank[0], active_row, a[9:0], 1'b0})] <= dq;
                writes <= writes + 1;
            end
            3'b101: begin
                if (writes != 36 || (!cpu_test && a[1:0] != 0) || read_beats != 0)
                    $fatal(1, "Expected all writes to complete before reading aligned bursts");
                read_word <= model_word({active_bank[0], active_row, a[9:0], 1'b0});
                read_beats <= 4;
                // With CL=2 the chip starts driving after the first clock.
                latency <= shifted ? 2 : 1;
                reads <= reads + 1;
            end
            default: ;
        endcase
    end

    always @(posedge clk) begin
        if (cpu_test && valid) $fatal(1, "Single-word CPU read emitted burst-valid");
    end

    initial begin
        repeat (6) @(negedge clk);
        reset = 0;
        wait (done);
        for (integer row = 0; row < 9; row++) begin
            display_row = row[3:0];
            @(negedge clk);
            if (shifted) begin
                if (late !== expected || matched) $fatal(1, "Row %d did not show a one-cycle shift", row);
            end else if (aliasing && row == 4) begin
                if (observed === expected || matched) $fatal(1, "Row 4 did not expose address aliasing");
            end else if (observed !== expected || !matched) begin
                $fatal(1, "Row %d failed: expected %h, got %h", row, expected, observed);
            end
        end
        if (reads != 9) $fatal(1, "Expected nine bursts");
        if (!aliasing && !shifted) begin
            @(negedge clk);
            while (busy || refresh) @(negedge clk);
            cpu_test = 1;
            cpu_rd = 1;
            @(negedge clk);
            cpu_rd = 0;
            wait (!busy);
            @(negedge clk);
            if (reads != 10 || dout !== memory[18])
                $fatal(1, "Single-word CPU read returned %h instead of %h", dout, memory[18]);
        end
        $display("PASS: nine SDRAM rows, alias=%b shift=%b", aliasing, shifted);
        $finish;
    end
    initial begin
        #500000;
        $fatal(1, "SDRAM self-test timed out");
    end
endmodule

`timescale 1ns/1ps

module cdi_bios_loader_tb #(parameter DVC = 0);
    localparam [15:0] SLOT_ID = DVC ? 5 : 0;
    localparam [31:0] BRIDGE_BASE = DVC ? 32'h16000000 : 32'h11000000;
    localparam [24:0] PHYSICAL_BASE = DVC ? 25'h0480000 : 25'h0400000;
    localparam integer ROM_BYTES = DVC ? 131072 : 524288;
    reg host_clk = 0, clk = 0, reset = 1;
    always #7 host_clk = ~host_clk;
    always #17 clk = ~clk;

    reg request = 0, complete = 0, bridge_wr = 0;
    reg [31:0] bridge_addr = 0, bridge_data = 0;
    wire host_ok, ready, error, busy, initialized, rd, wr, valid;
    reg play_direct = 0, play_selected = 0, testing_play = 0;
    bit use_bios_image;
    reg [15:0] bios_image [0:ROM_BYTES/2-1];
    wire play_pending, play_applied;
    wire [31:0] rom_crc;
    integer play_writes = 0;
    wire [2:0] error_code;
    wire [24:0] address;
    wire [15:0] din, dout;
    reg [7:0] refresh_count = 0;
    wire refresh = refresh_count == 199;
    always @(posedge clk) begin
        if (!initialized || (refresh && !busy)) refresh_count <= 0;
        else if (!refresh) refresh_count <= refresh_count + 1'b1;
    end

    cdi_bios_loader #(.SLOT_ID(SLOT_ID), .BRIDGE_BASE(BRIDGE_BASE),
                      .PHYSICAL_BASE(PHYSICAL_BASE), .ROM_BYTES(ROM_BYTES), .PLAY_ROM(!DVC)) loader (
        .host_clk, .host_request(request), .host_slot(SLOT_ID), .host_size(ROM_BYTES),
        .host_ok, .host_complete(complete), .bridge_addr, .bridge_wr, .bridge_data,
        .clk, .reset, .busy, .refresh_due(refresh), .mem_data(dout), .mem_valid(valid),
        .address, .write_word(din), .rd, .wr, .ready, .error, .error_code,
        .rom_crc, .play_direct, .play_selected, .play_pending, .play_applied
    );

    wire [12:0] a;
    wire [1:0] ba, dqm;
    wire [15:0] dq;
    wire sdram_clk, cke, ras, cas, we;
    cdi_pocket_sdram controller (
        .clk, .reset, .addr(address), .rd(rd || refresh), .wr,
        .word_access(1'b1), .burst(rd), .refresh, .din, .dout,
        .burstdata_valid(valid), .busy, .initialized, .dram_a(a), .dram_ba(ba),
        .dram_dq(dq), .dram_dqm(dqm), .dram_clk(sdram_clk), .dram_cke(cke),
        .dram_ras_n(ras), .dram_cas_n(cas), .dram_we_n(we)
    );

    // CL=2 drives DQ after T1 so the first word is stable by T2.
    // The ROM starts on a 256-row boundary in bank 0.
    reg [15:0] memory [0:ROM_BYTES/2-1];
    reg [7:0] active_row;
    reg [9:0] read_col;
    reg [2:0] read_beats = 0;
    reg [1:0] cas_delay = 0;
    integer init_stage = 0, writes = 0, reads = 0;
    integer clock_count = 0, last_refresh = 0;
    reg drive = 0;
    reg [15:0] read_data;
    wire corrupt_first = $test$plusargs("CORRUPT");
    wire corrupt_play = $test$plusargs("BAD_PLAY");
    wire corrupt = corrupt_first || corrupt_play;
    wire corrupt_read_word = (corrupt_first && reads == 1) ||
                             (corrupt_play && {active_row, read_col} == 18'h3308d);
    assign dq = drive ? read_data : 16'bz;
    always @(posedge sdram_clk) begin
        clock_count <= clock_count + 1;
        drive <= 0;
        if (cas_delay != 0) cas_delay <= cas_delay - 1'b1;
        if (read_beats != 0 && cas_delay <= 1) begin
            drive <= #6 1;
            read_data <= #6 memory[{active_row, read_col}] ^ (corrupt_read_word ? 16'h0001 : 16'h0000);
            read_col[1:0] <= read_col[1:0] + 1'b1;
            read_beats <= read_beats - 1'b1;
        end
        if (initialized && clock_count - last_refresh > 235)
            $fatal(1, "SDRAM refresh gap too long");
        if (cke) case ({ras, cas, we})
            3'b010: if (init_stage == 0 && a[10]) init_stage <= 1;
            3'b001: begin
                last_refresh <= clock_count;
                if (init_stage == 1 || init_stage == 2) init_stage <= init_stage + 1;
            end
            3'b000: begin
                if (init_stage == 3 && ba == 0 && a == 13'h222) init_stage <= 4;
                else if (init_stage == 4 && ba == 2 && a == 0) init_stage <= 5;
                else $fatal(1, "Unexpected mode register write");
            end
            3'b011: begin
                if (init_stage != 5 || ba != 0 || a[12:8] != PHYSICAL_BASE[23:19] ||
                    int'(a[7:0]) >= ROM_BYTES/2048)
                    $fatal(1, "Unexpected ACT, bank %d row %h", ba, a);
                active_row <= a[7:0];
            end
            3'b100: begin
                if (!a[10] || dqm != 0)
                    $fatal(1, "Incorrect SDRAM write command");
                if (testing_play) begin
                    play_writes <= play_writes + 1;
                end else begin
                    if (dq !== (use_bios_image ? play_pattern(writes) : pattern(writes)))
                        $fatal(1, "Incorrect SDRAM write at word %d: got %h", writes, dq);
                    if ({active_row, a[9:0]} !== writes[17:0])
                        $fatal(1, "Incorrect SDRAM address at word %d", writes);
                    writes <= writes + 1;
                end
                memory[{active_row, a[9:0]}] <= dq;
            end
            3'b101: begin
                if (!a[10] || a[1:0] != 0 || read_beats != 0)
                    $fatal(1, "Unexpected SDRAM burst");
                read_col <= a[9:0];
                read_beats <= 4;
                cas_delay <= 1;
                reads <= reads + 1;
            end
            default: ;
        endcase
    end

    function automatic [15:0] pattern(input integer word_index);
        if (use_bios_image) return bios_image[word_index];
        case (word_index)
            'h3308d, 'h3308f: pattern = 16'h2d46;
            'h3308e: pattern = 16'h8010;
            'h3f45f: pattern = 16'h0005;
            'h3f460: pattern = 16'h0fa0;
            default: pattern = 16'hA63C ^ word_index[15:0] ^ {word_index[17:16], 14'b0};
        endcase
    endfunction

    function automatic [15:0] play_pattern(input integer word_index);
        case (word_index)
            'h3308d: play_pattern = 16'h7201;
            'h3308e: play_pattern = 16'h4e40;
            'h3308f: play_pattern = 16'h0006;
            'h3f45f: play_pattern = 16'h00ad;
            'h3f460: play_pattern = 16'h8ac6;
            default: play_pattern = pattern(word_index);
        endcase
    endfunction

    task automatic check_play_image(input bit patched);
        if (play_applied !== patched) $fatal(1, "Exported BIOS patch flag disagrees with the image");
        for (integer i = 0; i < ROM_BYTES/2; i++) begin
            if (memory[i] !== (patched ? play_pattern(i) : pattern(i)))
                $fatal(1, "Incorrect play module word at index %h", i);
        end
    endtask

    initial begin
        reg short_upload, flood;
        string bios_path;
        int first_play_writes;
        reg [31:0] original_crc;
        use_bios_image = $value$plusargs("BIOS_WORDS=%s", bios_path);
        if (use_bios_image) $readmemh(bios_path, bios_image);
        short_upload = $test$plusargs("SHORT");
        flood = $test$plusargs("FLOOD");
        repeat (6) @(negedge clk);
        reset = 0;
        wait (initialized);
        @(negedge host_clk);
        if (!host_ok) $fatal(1, "%0d KiB firmware request rejected", ROM_BYTES/1024);
        request = 1;
        @(negedge host_clk);
        request = 0;
        for (integer i = 0; i < (short_upload ? 16 : (flood ? 512 : ROM_BYTES/4)); i++) begin
            bridge_addr = BRIDGE_BASE + 4*i;
            bridge_data = {pattern(2*i), pattern(2*i+1)};
            bridge_wr = 1;
            @(negedge host_clk);
            bridge_wr = 0;
            if (!flood) repeat (34) @(negedge host_clk);
        end
        complete = 1;
        wait (ready || error);
        @(negedge clk);
        if (short_upload || flood) begin
            if (ready || error_code != (flood ? 3'd2 : 3'd1))
                $fatal(1, "Incorrect upload error classification: %d", error_code);
            $display("PASS: classified %s upload error as %d", flood ? "FIFO" : "short", error_code);
        end else begin
            if (error != corrupt || ready == corrupt || writes != ROM_BYTES/2 ||
                reads != (corrupt_play ? 'h3308d / 4 + 1 : ROM_BYTES/8))
                $fatal(1, "Incorrect end state: ready=%b error=%b writes=%d reads=%d", ready, error, writes, reads);
            if (error_code != (corrupt ? 3'd3 : 3'd0))
                $fatal(1, "Incorrect SDRAM error classification: %d", error_code);
            $display("PASS: wrote and verified %0d KiB through the SDRAM pins (injected corruption: %b)", ROM_BYTES/1024, corrupt);
        end
        if (ready && use_bios_image) begin
            if (rom_crc != 32'hbe9a65b9 || play_pending || play_writes != 0)
                $fatal(1, "Original BIOS identification failed or preparation required extra writes");
            check_play_image(1);
        end
        if ($test$plusargs("MANUAL") && use_bios_image && ready) begin
            testing_play = 1;
            play_selected = 1;
            @(negedge clk);
            if (!play_pending) $fatal(1, "Manual startup did not wait for BIOS restoration");
            wait (!play_pending);
            check_play_image(0);
            if (play_writes != 5) $fatal(1, "Unexpected write count for manual startup");
            $display("PASS: manual startup restores the player shell before leaving reset");
        end
        if ($test$plusargs("PLAY") && !DVC && ready) begin
            original_crc = rom_crc;
            testing_play = 1;
            play_direct = 1;
            play_selected = 1;
            @(negedge clk);
            if (play_pending == use_bios_image)
                $fatal(1, "Unexpected patch state on initial CUE selection");
            wait (!play_pending);
            check_play_image(1);
            first_play_writes = use_bios_image ? 0 : 5;

            @(negedge clk);
            play_direct = 0;
            @(negedge clk);
            if (!play_pending) $fatal(1, "CPU could leave reset before restoring the BIOS");
            wait (!play_pending);
            check_play_image(0);
            if (rom_crc !== original_crc) $fatal(1, "Autoplay changed the original BIOS CRC");

            // Cancel a request after two writes. Neither direction may end
            // half-written or let the player execute a partially patched image.
            @(negedge clk);
            play_direct = 1;
            wait (play_writes == first_play_writes + 7);
            @(negedge clk);
            play_direct = 0;
            if (!play_pending) $fatal(1, "Cancelled update stopped holding the CPU in reset");
            wait (!play_pending);
            check_play_image(0);
            if (play_writes != first_play_writes + 15 || !ready || error)
                $fatal(1, "Unexpected SDRAM state after play patch writes");
            $display("PASS: play module patch, restoration, and cancellation through the SDRAM pins");
        end
        $finish;
    end
    initial begin
        #200000000;
        $fatal(1, "BIOS transfer test timed out");
    end
endmodule

// Behavioral substitutes for the two Quartus primitives used by this test.
module altddio_out #(
    parameter intended_device_family = "", parameter width = 1
) (
    input wire outclock, datain_h, datain_l, outclocken, oe, aclr, aset, sclr, sset,
    output wire dataout
);
    assign dataout = outclock ? datain_h : datain_l;
endmodule

module dcfifo #(
    parameter intended_device_family = "", parameter lpm_numwords = 256,
    parameter lpm_width = 32, parameter lpm_widthu = 8, parameter lpm_showahead = "",
    parameter overflow_checking = "", parameter underflow_checking = "", parameter use_eab = "",
    parameter read_aclr_synch = "", parameter write_aclr_synch = ""
) (
    input wire wrclk, wrreq, rdclk, rdreq, aclr,
    input wire [lpm_width-1:0] data,
    output wire [lpm_width-1:0] q,
    output wire wrfull, rdempty
);
    reg [lpm_width-1:0] model [0:lpm_numwords-1];
    integer write_index = 0, read_index = 0;
    assign wrfull = write_index - read_index == lpm_numwords;
    assign rdempty = write_index == read_index;
    assign q = model[read_index[lpm_widthu-1:0]];
    always @(posedge wrclk or posedge aclr) if (aclr) write_index <= 0;
    else if (wrreq && !wrfull) begin
        model[write_index[lpm_widthu-1:0]] <= data;
        write_index <= write_index + 1;
    end
    always @(posedge rdclk or posedge aclr) if (aclr) read_index <= 0;
    else if (rdreq && !rdempty) read_index <= read_index + 1;
endmodule

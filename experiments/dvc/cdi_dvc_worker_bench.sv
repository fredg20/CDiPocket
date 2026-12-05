`timescale 1ns/1ps

// Runs the staged worker firmware against the Pocket's two-port bridge.
module cdi_dvc_worker_bench;
    localparam STRIDE = 352, DEST = 8192, DESC_SIZE = 288;
    // Reference pixels from the original C IDCT for the coefficients below.
    localparam [511:0] IDCT_PIXELS = {
        64'h1111100f0f0f0f0f, 64'h1111100f0f0f0f0f,
        64'h1111100f0f0f0f0f, 64'h11111010100f0f0f,
        64'h1111111010100f0f, 64'h1111111111100f0f,
        64'h1111111111100f0f, 64'h1111111111100f0f
    };
    reg clk = 0, reset = 1;
    always #5 clk = !clk;
    reg producer_write = 0;
    reg [31:0] producer_addr = 0, producer_data = 0;
    wire [7:0] worker_state;
    wire worker_read, worker_write;
    ddr_if ddr ();

    macroblock_worker worker (
        .clk_mpeg(clk), .reset_dsp_enabled_clk_mpeg(reset),
        .dmem_cmd_valid_1(producer_write), .dmem_cmd_ready_1(1'b1),
        .dmem_cmd_payload_address_1(producer_addr), .dmem_cmd_payload_data_1(producer_data),
        .dmem_cmd_payload_mask_1(4'hf), .dmem_cmd_payload_write_1(1'b1), .shared12_out_1(),
        .trace_worker_state(worker_state), .trace_worker_read(worker_read), .trace_worker_write(worker_write),
        .ddrif(ddr)
    );

    wire [22:0] psram_addr;
    wire [1:0] psram_read, psram_write;
    wire [31:0] psram_data;
    wire [3:0] psram_byte_enable;
    reg [1:0] psram_busy = 0, psram_valid = 0;
    reg [31:0] psram_read_data = 0;
    cdi_dvc_psram #(.PORTS(2)) bridge (
        .clk(clk), .addr(ddr.addr[20:0]), .read(ddr.read), .write(ddr.write),
        .burst_count(ddr.burstcnt), .write_data(ddr.wdata), .byte_enable(ddr.byteenable),
        .busy(ddr.busy), .read_data(ddr.rdata), .read_valid(ddr.rdata_ready),
        .psram_addr, .psram_read, .psram_write, .psram_data, .psram_byte_enable,
        .psram_busy, .psram_valid, .psram_read_data
    );

    reg [7:0] pixels [16384];
    integer clocks_left [2] = '{default: 0};
    integer memory_addr [2];
    integer psram_clocks = 6;
    reg [1:0] pending_read = 0;
    always @(posedge clk) begin
        psram_valid <= 0;
        for (integer p = 0; p < 2; p = p + 1) begin
            if (psram_read[p] || psram_write[p]) begin
                integer byte_addr;
                byte_addr = int'(psram_addr)*4 + p*2;
                if (psram_busy[p] || byte_addr + 1 >= $size(pixels))
                    $fatal(1, "invalid PSRAM transfer at byte %h", byte_addr);
                clocks_left[p] <= psram_clocks;
                memory_addr[p] <= byte_addr;
                psram_busy[p] <= 1;
                pending_read[p] <= psram_read[p];
                if (psram_write[p]) begin
                    if (psram_byte_enable[p*2]) pixels[byte_addr] <= psram_data[p*16 +: 8];
                    if (psram_byte_enable[p*2+1]) pixels[byte_addr+1] <= psram_data[p*16+8 +: 8];
                end
            end else if (psram_busy[p]) begin
                clocks_left[p] <= clocks_left[p] - 1;
                if (clocks_left[p] == 1) begin
                    psram_busy[p] <= 0;
                    psram_valid[p] <= pending_read[p];
                    psram_read_data[p*16 +: 16] <= {pixels[memory_addr[p]+1], pixels[memory_addr[p]]};
                end
            end
        end
    end

    integer cycles = 0, idct_cycles = 0, wait_reads = 0, wait_writes = 0;
    integer read_bursts = 0, word_writes = 0;
    always @(posedge clk) begin
        cycles <= cycles + 1;
        if (worker_state == 10) idct_cycles <= idct_cycles + 1;
        if (worker_read && !worker_write) wait_reads <= wait_reads + 1;
        if (worker_write) wait_writes <= wait_writes + 1;
        if (ddr.read && !ddr.busy) read_bursts <= read_bursts + 1;
        if (ddr.write && !ddr.busy) word_writes <= word_writes + 1;
    end

    integer descriptor_index = 0;
    reg [31:0] descriptor [71];
    task execute(input string name, input [7:0] command_code);
        integer cycle_start, idct_start, read_start, write_start, burst_start, words_start;
        integer ready_offset;
        ready_offset = descriptor_index*DESC_SIZE + 284;
        for (integer i = 0; i < 71; i = i + 1) begin
            @(negedge clk);
            producer_write = 1;
            producer_addr = 32'h40000000 + descriptor_index*DESC_SIZE + i*4;
            producer_data = descriptor[i];
        end
        @(negedge clk);
        cycle_start = cycles;
        idct_start = idct_cycles;
        read_start = wait_reads;
        write_start = wait_writes;
        burst_start = read_bursts;
        words_start = word_writes;
        producer_addr = 32'h40000000 + ready_offset;
        producer_data = {16'b0, 8'(descriptor_index+1), command_code};
        @(negedge clk);
        producer_write = 0;
        do @(posedge clk); while (!(worker.dmem_cmd_valid_2 && worker.dmem_cmd_ready_2 &&
             worker.dmem_cmd_payload_write_2 && worker.dmem_cmd_payload_mask_2[0] &&
             worker.dmem_cmd_payload_address_2 == 32'h40000000 + ready_offset &&
             worker.dmem_cmd_payload_data_2[7:0] == 0));
        @(negedge clk);
        while (ddr.busy || ddr.acquire) @(negedge clk);
        $display("%s,%0d,%0d,%0d,%0d,%0d,%0d", name, cycles-cycle_start, idct_cycles-idct_start,
                 wait_reads-read_start, wait_writes-write_start, read_bursts-burst_start, word_writes-words_start);
        descriptor_index = descriptor_index + 1;
    endtask

    function automatic [7:0] source_pixel(input integer x, input integer y);
        source_pixel = 8'(207 + x*17 + y*11 + x*y*3);
    endfunction

    task motion(input string name, input bit half_pixel, input bit interpolate, input integer width,
                input integer source_x = 0, input integer source_y = 0);
        reg [7:0] expected [256];
        descriptor = '{default: 0};
        descriptor[1] = DEST;
        descriptor[2] = int'(half_pixel);
        descriptor[3] = int'(half_pixel);
        descriptor[4] = int'(interpolate);
        descriptor[5] = STRIDE;
        descriptor[7] = source_y*STRIDE + source_x;
        descriptor[8] = width;
        for (integer y = 0; y < width; y = y + 1) begin
            for (integer x = 0; x < width; x = x + 1) begin
                integer prediction;
                prediction = int'(source_pixel(x + source_x, y + source_y));
                if (half_pixel) begin
                    prediction = (prediction + int'(source_pixel(x + source_x + 1, y + source_y)) +
                                  int'(source_pixel(x + source_x, y + source_y + 1)) +
                                  int'(source_pixel(x + source_x + 1, y + source_y + 1)) + 2) >> 2;
                end
                if (interpolate) prediction = (prediction + int'(pixels[DEST+y*STRIDE+x]) + 1) >> 1;
                expected[y*width+x] = 8'(prediction);
            end
        end
        execute(name, 2);
        for (integer y = 0; y < width; y = y + 1)
            for (integer x = 0; x < width; x = x + 1)
                if (pixels[DEST+y*STRIDE+x] !== expected[y*width+x])
                    $fatal(1, "%s pixel (%0d,%0d) mismatch", name, x, y);
    endtask

    initial begin
        if ($value$plusargs("psram_clocks=%d", psram_clocks) && psram_clocks < 1)
            $fatal(1, "PSRAM latency must be at least one cycle");
        for (integer y = 0; y < 24; y = y + 1)
            for (integer x = 0; x < 24; x = x + 1)
                pixels[y*STRIDE+x] = source_pixel(x, y);
        repeat (4) @(negedge clk);
        reset = 0;
        wait (worker_state == 35);
        $display("PSRAM latency %0d cycles per transfer", psram_clocks);
        $display("command,cycles,idct_cycles,read_pending,write_pending,read_bursts,word_writes");

        descriptor = '{default: 0};
        descriptor[0] = 4096;
        descriptor[64] = 1;
        descriptor[65] = 1;
        descriptor[68] = DEST;
        descriptor[69] = STRIDE;
        execute("intra_dc_8x8", 1);
        for (integer y = 0; y < 8; y = y + 1)
            for (integer x = 0; x < 8; x = x + 1)
                if (pixels[DEST+y*STRIDE+x] !== 8'd16) $fatal(1, "DC output mismatch");

        // A coefficient distribution that exercises the full IDCT.
        descriptor[1] = 256;
        descriptor[8] = -128;
        descriptor[10] = 192;
        descriptor[65] = 4;
        execute("intra_idct_8x8", 1);
        for (integer y = 0; y < 8; y = y + 1)
            for (integer x = 0; x < 8; x = x + 1)
                if (pixels[DEST+y*STRIDE+x] !== IDCT_PIXELS[511-(y*8+x)*8 -: 8])
                    $fatal(1, "IDCT pixel (%0d,%0d) mismatch", x, y);

        motion("motion_copy_8x8", 0, 0, 8);
        motion("motion_half_pixel_blend_8x8", 1, 1, 8);
        motion("motion_copy_16x16", 0, 0, 16);
        motion("motion_half_pixel_blend_16x16", 1, 1, 16);
        motion("motion_half_pixel_copy_8x8", 1, 0, 8, 3, 2);
        motion("motion_half_pixel_copy_16x16", 1, 0, 16, 3, 2);
        motion("motion_half_pixel_blend_unaligned_16x16", 1, 1, 16, 5, 3);
        $finish;
    end

    initial begin
        #1000000;
        $fatal(1, "worker timed out, state %h PC %h", worker_state, worker.imem_cmd_payload_address_2);
    end
endmodule

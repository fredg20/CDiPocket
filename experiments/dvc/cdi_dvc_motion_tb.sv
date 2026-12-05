`timescale 1ns/1ps
`include "bus.svh"

module cdi_dvc_motion_tb;
    localparam int STRIDE = 40;
    localparam int SOURCE_BASE = 384;
    localparam int DEST_BASE = 1536;
    localparam int WORDS = 512;

    reg clk = 0, reset = 1, start = 0;
    always #5 clk = !clk;
    reg [31:0] command_data = 0;
    reg load_source = 0, load_destination = 0;
    reg horizontal = 0, vertical = 0, blend = 0, wide = 0;
    wire busy;
    ddr_if memory ();
    cdi_dvc_motion dut (
        .clk, .reset, .start, .load_source, .load_destination, .command_data, .busy, .memory
    );

    reg [63:0] pixels [WORDS];
    reg [7:0] expected [WORDS * 8];
    integer tick = 0, read_bursts = 0, words_written = 0;
    reg [7:0] pending = 0;
    reg [8:0] read_address = 0;
    integer latency = 0;
    assign memory.busy = pending != 0 || tick[2:0] == 0 || tick[2:0] == 4;
    always @(posedge clk) begin
        tick <= tick + 1;
        memory.rdata_ready <= 0;
        if (pending != 0) begin
            if (latency != 0) latency <= latency - 1;
            else if (tick[1:0] != 0) begin
                memory.rdata <= pixels[read_address];
                memory.rdata_ready <= 1;
                pending <= pending - 1'b1;
                read_address <= read_address + 1'b1;
            end
        end else if (memory.acquire && !memory.busy && (memory.read || memory.write)) begin
            if (memory.addr[28:9] != 20'h30000)
                $fatal(1, "unexpected frame address %h", memory.addr);
            if (memory.read) begin
                read_address <= memory.addr[8:0];
                pending <= memory.burstcnt;
                latency <= 5;
                read_bursts <= read_bursts + 1;
            end else begin
                if (memory.byteenable != 8'hff || memory.burstcnt != 1)
                    $fatal(1, "unexpected write size");
                pixels[memory.addr[8:0]] <= memory.wdata;
                words_written <= words_written + 1;
            end
        end
    end

    function automatic int pixel_at(input int address);
        return int'(pixels[address / 8][8*(address % 8) +: 8]);
    endfunction

    task automatic check_block(input int size, offset, mode);
        int previous_reads, previous_writes, cycles;
        int a, b, c, d, prediction, dest_address, src_address;
        {blend, vertical, horizontal} = 3'(mode);
        wide = size == 16;
        for (int index = 0; index < WORDS; index++)
            pixels[index] = {$urandom, $urandom};
        for (int index = 0; index < WORDS*8; index++)
            expected[index] = 8'(pixel_at(index));
        for (int y = 0; y < size; y++) begin
            for (int x = 0; x < size; x++) begin
                src_address = SOURCE_BASE + offset + y*STRIDE + x;
                dest_address = DEST_BASE + y*STRIDE + x;
                a = pixel_at(src_address);
                b = pixel_at(src_address + 1);
                c = pixel_at(src_address + STRIDE);
                d = pixel_at(src_address + STRIDE + 1);
                case ({vertical, horizontal})
                    2'b00: prediction = a;
                    2'b01: prediction = (a + b + 1) >> 1;
                    2'b10: prediction = (a + c + 1) >> 1;
                    2'b11: prediction = (a + b + c + d + 2) >> 2;
                endcase
                if (blend) prediction = (pixel_at(dest_address) + prediction + 1) >> 1;
                expected[dest_address] = 8'(prediction);
            end
        end

        previous_reads = read_bursts;
        previous_writes = words_written;
        command_data = 32'(SOURCE_BASE + offset);
        load_source = 1;
        @(negedge clk);
        load_source = 0;
        command_data = 32'(DEST_BASE);
        load_destination = 1;
        @(negedge clk);
        load_destination = 0;
        command_data = 32'(STRIDE) | (32'(wide) << 19) | (32'(mode) << 16);
        start = 1;
        @(negedge clk);
        start = 0;
        cycles = 0;
        while (busy && cycles < 4000) begin
            @(negedge clk);
            cycles++;
        end
        if (busy) $fatal(1, "motion timeout");
        if (read_bursts - previous_reads != size + int'(vertical) + (blend ? size : 0))
            $fatal(1, "unexpected number of source or destination transactions");
        if (words_written - previous_writes != size * (size / 8))
            $fatal(1, "destination row length changed");
        for (int index = 0; index < WORDS*8; index++)
            if (pixel_at(index) != int'(expected[index]))
                $fatal(1, "size=%0d offset=%0d mode=%0d byte=%0d got=%h expected=%h",
                       size, offset, mode, index, pixel_at(index), expected[index]);
    endtask

    initial begin
        repeat (2) @(negedge clk);
        reset = 0;
        for (int size = 8; size <= 16; size *= 2)
            for (int offset = 0; offset < 8; offset++)
                for (int mode = 0; mode < 8; mode++)
                    check_block(size, offset, mode);
        $display("PASS: 128 motion blocks, all alignments and modes, source row reuse verified");
        $finish;
    end
endmodule

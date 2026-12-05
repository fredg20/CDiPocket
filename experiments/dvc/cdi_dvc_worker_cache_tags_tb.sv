`timescale 1ns/1ps

module cdi_dvc_worker_cache_tags_tb;
    reg clk = 0;
    always #5 clk = !clk;
    reg flush = 0, fill = 0, invalidate_word = 0;
    reg [20:0] word_addr = 0;
    reg [2:0] fill_slot = 0;
    wire hit;
    wire [2:0] hit_slot;
    wire [1:0] hit_word;
    cdi_dvc_worker_cache_tags dut (.*);

    task insert(input [20:0] addr, input [2:0] slot);
        word_addr = addr;
        fill_slot = slot;
        fill = 1;
        @(negedge clk);
        fill = 0;
    endtask

    task write_word(input [20:0] addr);
        word_addr = addr;
        invalidate_word = 1;
        @(negedge clk);
        invalidate_word = 0;
    endtask

    task check(input [20:0] addr, input expected_hit, input [2:0] slot, input [1:0] word_offset);
        word_addr = addr;
        @(negedge clk);
        if (hit !== expected_hit || (expected_hit && (hit_slot !== slot || hit_word !== word_offset)))
            $fatal(1, "address %h expected hit %b slot %d word %d, got %b %d %d",
                   addr, expected_hit, slot, word_offset, hit, hit_slot, hit_word);
    endtask

    initial begin
        @(negedge clk);
        insert(21'h20, 0);
        insert(21'h22, 1);
        insert(21'h40, 7);
        repeat (12) @(negedge clk);
        check(21'h20, 1, 0, 0);
        check(21'h21, 1, 0, 1);
        check(21'h22, 1, 1, 0);
        check(21'h24, 1, 1, 2);
        write_word(21'h25);
        check(21'h24, 1, 1, 2);
        write_word(21'h22);
        check(21'h20, 0, 0, 0);
        check(21'h22, 0, 0, 0);
        check(21'h24, 0, 0, 0);
        check(21'h42, 1, 7, 2);

        insert(21'h1fffff, 3);
        check(21'h1fffff, 1, 3, 0);
        check(0, 1, 3, 1);
        check(1, 1, 3, 2);
        write_word(0);
        check(21'h1fffff, 0, 0, 0);
        check(21'h40, 1, 7, 0);
        insert(21'h50, 7);
        check(21'h40, 0, 0, 0);
        check(21'h50, 1, 7, 0);

        flush = 1;
        fill = 1;
        @(negedge clk);
        flush = 0;
        fill = 0;
        check(21'h50, 0, 0, 0);
        $display("PASS: cache retention, overlapping invalidation, address wrap, replacement and flush");
        $finish;
    end
endmodule

`timescale 1ns / 1ps

module cdi_sha256_stream_tb;
    bit clk, reset = 1, start, valid, last;
    bit [7:0] data;
    wire ready, done;
    wire [255:0] digest;
    always #5 clk = !clk;
    cdi_sha256_stream dut (.*);

    task automatic check_hash(input int length, input [255:0] expected);
        @(negedge clk);
        start = 1;
        @(negedge clk);
        start = 0;
        for (int index = 0; index < length; index++) begin
            while (!ready) @(negedge clk);
            if (index % 11 == 0) repeat (2) @(negedge clk);
            valid = 1;
            data = length == 3 ? 8'h61 + 8'(index) : 8'(index);
            last = index == length - 1;
            @(negedge clk);
            valid = 0;
        end
        wait (done);
        @(negedge clk);
        if (digest !== expected) $fatal(1, "SHA-256 mismatch for %0d bytes: %h", length, digest);
    endtask

    initial begin
        repeat (3) @(negedge clk);
        reset = 0;
        check_hash(3, 256'hba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad);
        // Sequential bytes, independently hashed with Python hashlib.
        check_hash(55, 256'h463eb28e72f82e0a96c0a4cc53690c571281131f672aa229e0d45ae59b598b59);
        check_hash(56, 256'hda2ae4d6b36748f2a318f23e7ab1dfdf45acdc9d049bd80e59de82a60895f562);
        check_hash(63, 256'h29af2686fd53374a36b0846694cc342177e428d1647515f078784d69cdb9e488);
        check_hash(64, 256'hfdeab9acf3710362bd2658cdc9a29e8f9c757fcf9811603a8c447cd1d9151108);
        check_hash(65, 256'h4bfd2c8b6f1eec7a2afeb48b934ee4b2694182027e6d0fc075074f2fabb31781);
        check_hash(127, 256'h92ca0fa6651ee2f97b884b7246a562fa71250fedefe5ebf270d31c546bfea976);
        check_hash(128, 256'h471fb943aa23c511f6f72f8d1652d9c880cfa392ad80503120547703e56a2be5);
        $display("PASS: SHA-256 vectors on both sides of the padding and word schedule boundaries");
        $finish;
    end

    initial #250000 $fatal(1, "Timed out waiting for SHA-256");
endmodule

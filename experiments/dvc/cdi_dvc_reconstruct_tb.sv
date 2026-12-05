module cdi_dvc_reconstruct_tb;
    reg clk = 0;
    always #5 clk = !clk;

    reg reset = 1, load_destination = 0, start = 0;
    reg [31:0] command_data = 0;
    wire busy;
    wire [10:0] coefficient_address;
    reg [31:0] coefficient_data;
    ddr_if memory ();
    cdi_dvc_reconstruct dut (.*);

    reg signed [31:0] coefficients [2048];
    reg [63:0] frame [512];
    reg [63:0] expected [512];
    integer cycles = 0, read_delay = 0, reads = 0, writes = 0;
    integer destination, stride;
    reg [63:0] pending_read;
    assign memory.busy = cycles % 4 != 0;

    always @(posedge clk) begin
        cycles <= cycles + 1;
        coefficient_data <= coefficients[coefficient_address];
        memory.rdata_ready <= 0;
        if (read_delay > 0) begin
            read_delay <= read_delay - 1;
            if (read_delay == 1) begin
                memory.rdata <= pending_read;
                memory.rdata_ready <= 1;
            end
        end
        if (memory.acquire && !memory.busy) begin
            if (memory.read) begin
                assert (memory.burstcnt == 1 && int'(memory.addr[20:0]) == destination + reads * stride)
                    else $fatal(1, "Wrong prediction read address or length");
                pending_read <= frame[memory.addr[8:0]];
                read_delay <= 3;
                reads <= reads + 1;
            end
            if (memory.write) begin
                assert (memory.burstcnt == 1 && memory.byteenable == 8'hff &&
                        int'(memory.addr[20:0]) == destination + writes * stride)
                    else $fatal(1, "Wrong reconstructed row address, length or mask");
                frame[memory.addr[8:0]] <= memory.wdata;
                writes <= writes + 1;
            end
        end
    end

    task automatic check_block(input bit blend, constant_block, input int stride_words,
                               input int source, dc, seed);
        int residual, predicted, value;
        reads = 0;
        writes = 0;
        stride = stride_words;
        destination = 9 + seed;
        for (int index = 0; index < 512; ++index)
            frame[index] = (64'(index) * 64'h0bf8573a116de5a1) ^ 64'(seed);
        expected = frame;

        for (int index = 0; index < 64; ++index) begin
            case ((index + seed) % 11)
                0: coefficients[source + index] = -8388608;
                1: coefficients[source + index] = 8388607;
                2: coefficients[source + index] = -256;
                3: coefficients[source + index] = -1;
                4: coefficients[source + index] = 0;
                5: coefficients[source + index] = 255;
                6: coefficients[source + index] = 256;
                default: coefficients[source + index] = ((index * 73 + seed * 19) % 503) - 258;
            endcase
        end
        if (constant_block) coefficients[source] = dc;

        for (int row = 0; row < 8; ++row) begin
            for (int column = 0; column < 8; ++column) begin
                residual = constant_block ? (dc + 128) >>> 8 : coefficients[source + row * 8 + column];
                predicted = blend ? int'(frame[destination + row * stride][column * 8 +: 8]) : 0;
                value = residual + predicted;
                expected[destination + row * stride][column * 8 +: 8] = value < 0 ? 8'd0 :
                    value > 255 ? 8'hff : 8'(value);
            end
        end

        load_destination = 1;
        command_data = 32'(destination * 8);
        @(negedge clk);
        load_destination = 0;
        start = 1;
        command_data = {9'd0, constant_block, blend, 10'(stride), 11'(source)};
        @(negedge clk);
        start = 0;
        assert (busy) else $fatal(1, "Block was not started");
        while (busy) @(negedge clk);
        assert (reads == (blend ? 8 : 0) && writes == 8) else $fatal(1, "Wrong memory transaction count");
        for (int index = 0; index < 512; ++index)
            assert (frame[index] == expected[index]) else $fatal(1, "Wrong reconstructed data at word %0d", index);
    endtask

    initial begin
        @(negedge clk);
        reset = 0;
        for (int index = 0; index < 32; ++index)
            check_block(index[0], index[1], 1 + 15 * (index % 4), 13 + index * 59,
                        (index - 16) * 2937 + 128, index);
        $display("32 reconstruction blocks passed with prediction, saturation and memory stalls");
        $finish;
    end

    initial begin
        repeat (20000) @(posedge clk);
        $fatal(1, "Reconstruction timeout");
    end
endmodule

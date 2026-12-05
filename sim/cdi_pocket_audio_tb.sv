`timescale 1ns / 1ps

module cdi_pocket_audio_tb;
    reg host_clk = 0, source_clk = 0, run = 0;
    always #5 host_clk = !host_clk;
    always #17 source_clk = !source_clk;

    reg [15:0] left = 16'h8132;
    wire [15:0] right = ~left;
    always @(negedge source_clk)
        left <= left + 16'd1;

    wire audio_mclk, audio_lrck, audio_dac;
    cdi_pocket_audio dut (.*);

    integer host_cycles = 0, mclk_edges = 0, mclk_rises = 0;
    integer frame_count = 0;
    reg previous_mclk = 0;
    reg [15:0] received_left = 0, received_right = 0;

    always @(negedge host_clk) begin : receiver
        integer bit_number, frame_bit;
        host_cycles += 1;
        if (audio_mclk != previous_mclk)
            mclk_edges += 1;
        if (host_cycles == 12375 && mclk_edges != 4096)
            $fatal(1, "Wrong MCLK ratio, got %0d transitions", mclk_edges);

        if (audio_mclk && !previous_mclk) begin
            mclk_rises += 1;
            // The receiver derives SCLK by dividing MCLK by four.
            if (mclk_rises >= 6 && mclk_rises % 4 == 2) begin
                bit_number = (mclk_rises - 6) / 4;
                frame_bit = bit_number % 64;
                if (audio_lrck !== (frame_bit >= 32))
                    $fatal(1, "Incorrect LRCK at stereo bit %0d", frame_bit);
                if (frame_bit >= 1 && frame_bit <= 16)
                    received_left = {received_left[14:0], audio_dac};
                else if (frame_bit >= 33 && frame_bit <= 48)
                    received_right = {received_right[14:0], audio_dac};
                else if (audio_dac !== 0)
                    $fatal(1, "Nonzero padding at stereo bit %0d", frame_bit);

                if (frame_bit == 63) begin
                    if (frame_count < 4 || frame_count >= 11) begin
                        if ({received_left, received_right} !== 32'd0)
                            $fatal(1, "Expected muted stereo frame %0d", frame_count);
                    end else if (received_left[15] !== 1 || received_right !== ~received_left)
                        $fatal(1, "Unmatched stereo pair %h %h", received_left, received_right);
                    frame_count += 1;
                end
            end
        end
        previous_mclk = audio_mclk;
    end

    initial begin
        #1000000;
        $fatal(1, "Timed out");
    end

    initial begin
        wait (frame_count == 3);
        run = 1;
        wait (frame_count == 10);
        run = 0;
        wait (frame_count == 13);
        $display("PASS: 48 kHz clock ratio, I2S alignment, stereo snapshots and mute");
        $finish;
    end
endmodule

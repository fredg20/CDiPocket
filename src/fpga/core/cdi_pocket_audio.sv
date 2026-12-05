// Sample the CD-i mixer at 48 kHz and transmit signed stereo PCM to APF.
module cdi_pocket_audio (
    input  wire        host_clk,
    input  wire        source_clk,
    input  wire        run,
    input  wire [15:0] left,
    input  wire [15:0] right,
    output reg         audio_mclk = 0,
    output reg         audio_lrck = 0,
    output reg         audio_dac = 0
);
    // A toggle hands over a stable stereo pair without synchronizing its
    // individual bits. Keep the pair unchanged until the next request.
    reg request = 0, response = 0;
    reg [31:0] sample_pair = 0;
    wire request_source, response_host;
    synch_3 request_sync(.i(request), .o(request_source), .clk(source_clk));
    synch_3 response_sync(.i(response), .o(response_host), .clk(host_clk));

    always @(posedge source_clk) begin
        if (request_source != response) begin
            sample_pair <= run ? {left, right} : 32'd0;
            response <= request_source;
        end
    end

    // Fractional divider from 74.25 MHz to 12.288 MHz MCLK.
    // 24.576 MHz of transitions is 4096/12375 of the host clock.
    reg [13:0] phase = 0;
    wire toggle_mclk = phase >= 14'd8279; // 12375 - 4096
    reg [1:0] mclk_divider = 0;
    wire serial_fall = toggle_mclk && !audio_mclk && (&mclk_divider);
    always @(posedge host_clk) begin
        phase <= toggle_mclk ? phase - 14'd8279 : phase + 14'd4096;
        if (toggle_mclk) begin
            audio_mclk <= !audio_mclk;
            if (!audio_mclk)
                mclk_divider <= mclk_divider + 1'b1;
        end
    end

    reg [5:0] bit_index = 0;
    reg [15:0] shift_data = 0, right_sample = 0;
    always @(posedge host_clk) begin
        if (serial_fall) begin
            bit_index <= bit_index + 1'b1;
            case (bit_index)
                6'd0: begin
                    audio_lrck <= 0;
                    audio_dac <= 0;
                    {shift_data, right_sample} <= response_host == request ? sample_pair : 32'd0;
                end
                6'd32: begin
                    audio_lrck <= 1;
                    audio_dac <= 0;
                    shift_data <= right_sample;
                    if (response_host == request)
                        request <= !request;
                end
                default: begin
                    // The MSB follows the LRCK transition by one SCLK.
                    audio_dac <= shift_data[15];
                    shift_data <= {shift_data[14:0], 1'b0};
                end
            endcase
        end
    end
endmodule

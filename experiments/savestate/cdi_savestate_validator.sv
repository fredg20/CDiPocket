// Validate successive upload words alongside the staging store. Read the live
// identities at consume, when the caller can acquire the machine's pause lock.
module cdi_savestate_validator #(
    parameter logic [31:0] LAYOUT_ID = 32'h54455354, // TEST
    parameter int PAYLOAD_WORDS = 3
) (
    input  wire         clk,
    input  wire         reset,
    input  wire         write_word,
    input  wire [31:0]  byte_offset,
    input  wire [31:0]  write_data,
    input  wire         consume,
    input  wire         identity_ready,
    input  wire [1:0]   machine_flags,
    input  wire [31:0]  boot0_crc,
    input  wire [31:0]  boot1_crc,
    input  wire [255:0] disc_id,
    output wire         image_valid
);
    import cdi_savestate_format::*;
    localparam int IMAGE_BYTES = HEADER_BYTES + PAYLOAD_WORDS * 4;
    localparam int OFFSET_BITS = $clog2(IMAGE_BYTES + 1);

    logic [31:0] header[HEADER_WORDS];
    logic [OFFSET_BITS - 1:0] next_offset;
    logic [31:0] payload_crc;
    bit started, bad_transfer;

    always_ff @(posedge clk) begin
        if (reset || consume) begin
            started <= 0;
            bad_transfer <= 0;
            next_offset <= 0;
            payload_crc <= 32'hffffffff;
        end else if (write_word) begin
            // Offset zero always begins a new upload, even after an abandoned one.
            if (byte_offset == 0) begin
                started <= 1;
                bad_transfer <= 0;
                next_offset <= 4;
                payload_crc <= 32'hffffffff;
                header[0] <= write_data;
            end else if (!started || byte_offset != 32'(next_offset) || byte_offset >= IMAGE_BYTES) begin
                bad_transfer <= 1;
            end else begin
                next_offset <= next_offset + OFFSET_BITS'(4);
                if (byte_offset < HEADER_BYTES) header[byte_offset[5:2]] <= write_data;
                else payload_crc <= crc_word(payload_crc, write_data);
            end
        end
    end

    wire [HEADER_WORDS - 1:0] header_matches;
    genvar index;
    generate
        for (index = 0; index < HEADER_WORDS; index = index + 1) begin : check_header
            assign header_matches[index] = header[index] == header_word(index, IMAGE_BYTES, LAYOUT_ID,
                {30'd0, machine_flags}, boot0_crc, boot1_crc, ~payload_crc, disc_id);
        end
    endgenerate
    assign image_valid = !reset && !write_word && started && !bad_transfer && identity_ready &&
                         32'(next_offset) == IMAGE_BYTES && (&header_matches);
endmodule

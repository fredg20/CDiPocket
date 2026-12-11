package cdi_savestate_format;
    localparam logic [31:0] MAGIC = 32'h43444953; // CDIS
    localparam logic [31:0] FORMAT_VERSION = 1;
    localparam int HEADER_WORDS = 16;
    localparam int HEADER_BYTES = HEADER_WORDS * 4;
    localparam logic [31:0] CDI_LAYOUT = 32'h43444931; // CDI1, base CD-i
    localparam int LIVE_PAGES = 640;
    localparam int LOCAL_OFFSET = HEADER_BYTES + LIVE_PAGES * 4096;
    localparam logic [24:0] STAGING_BASE = 25'h1000000;

    typedef enum logic [4:0] {
        CDIC_RAM, NVRAM, PALETTE, SLAVE_RAM, PCM_LEFT, PCM_RIGHT, DISPLAY_RESERVED,
        DISC_CACHE, CDIC_PHASE, CPU_REGS, VIDEO_REGS, CDIC_REGS, AUDIO_PLAYER,
        AUDIO_DECODER, FIFO_LEFT, FIFO_RIGHT, DISC_REGS, SLAVE_REGS, IO_REGS,
        POINTER_REGS
    } section_id_t;

    typedef struct packed {
        logic [2:0] block_id;
        logic [13:0] first_addr;
        logic [13:0] elements;
        logic [2:0] bytes;
    } section_t;

    function automatic section_t section(input section_id_t id);
        case (id)
            CDIC_RAM:         return '{3'd2, 14'h0000, 14'd8192, 3'd2};
            NVRAM:            return '{3'd5, 14'h0000, 14'd8192, 3'd1};
            PALETTE:          return '{3'd1, 14'h0100, 14'd256,  3'd3};
            SLAVE_RAM:        return '{3'd4, 14'h0000, 14'd256,  3'd1};
            PCM_LEFT:         return '{3'd2, 14'h2120, 14'd64,   3'd2};
            PCM_RIGHT:        return '{3'd2, 14'h2180, 14'd64,   3'd2};
            DISPLAY_RESERVED: return '{3'd0, 14'h0000, 14'd4,    3'd4};
            DISC_CACHE:       return '{3'd3, 14'h0000, 14'd8192, 3'd4};
            CDIC_PHASE:       return '{3'd0, 14'h0000, 14'd2,    3'd4};
            CPU_REGS:         return '{3'd0, 14'h0000, 14'd70,   3'd4};
            VIDEO_REGS:       return '{3'd1, 14'h0000, 14'd141,  3'd4};
            CDIC_REGS:        return '{3'd2, 14'h2000, 14'd13,   3'd4};
            AUDIO_PLAYER:     return '{3'd2, 14'h2100, 14'd3,    3'd4};
            AUDIO_DECODER:    return '{3'd2, 14'h2108, 14'd7,    3'd4};
            FIFO_LEFT:        return '{3'd2, 14'h2160, 14'd2,    3'd4};
            FIFO_RIGHT:       return '{3'd2, 14'h21C0, 14'd2,    3'd4};
            DISC_REGS:        return '{3'd3, 14'h2000, 14'd6,    3'd4};
            SLAVE_REGS:       return '{3'd4, 14'h0100, 14'd12,   3'd4};
            IO_REGS:          return '{3'd4, 14'h0110, 14'd10,   3'd4};
            POINTER_REGS:     return '{3'd4, 14'h011C, 14'd4,    3'd4};
            default:          return '0;
        endcase
    endfunction

    function automatic int section_offset(input int id);
        int bytes;
        section_t descriptor;
        bytes = LOCAL_OFFSET;
        for (int index = 0; index < id; index++) begin
            descriptor = section(section_id_t'(index));
            bytes += int'(descriptor.elements) * int'(descriptor.bytes);
        end
        return bytes;
    endfunction

    localparam int PHASE_OFFSET = section_offset(int'(CDIC_PHASE));
    localparam int CDI_IMAGE_BYTES = section_offset(int'(POINTER_REGS) + 1);

    function automatic logic [31:0] header_word(
        input int index,
        input logic [31:0] image_bytes, layout_id, flags, boot0_crc, boot1_crc, payload_crc,
        input logic [255:0] disc_id
    );
        case (index)
            0: return MAGIC;
            1: return FORMAT_VERSION;
            2: return image_bytes;
            3: return layout_id;
            4: return flags;
            5: return boot0_crc;
            6: return boot1_crc;
            7: return payload_crc;
            default: return disc_id[255 - int'(index[2:0]) * 32 -: 32];
        endcase
    endfunction

    function automatic logic [31:0] crc_halfword(input logic [31:0] crc, input logic [15:0] value);
        logic [31:0] result;
        result = crc;
        for (int byte_index = 1; byte_index >= 0; byte_index--) begin
            result ^= {24'd0, value[byte_index * 8 +: 8]};
            for (int bit_index = 0; bit_index < 8; bit_index++)
                result = (result >> 1) ^ (result[0] ? 32'hedb88320 : 32'd0);
        end
        return result;
    endfunction

    // CRC-32/ISO-HDLC. Consume each bridge word most significant byte first.
    function automatic logic [31:0] crc_word(input logic [31:0] crc, value);
        return crc_halfword(crc_halfword(crc, value[31:16]), value[15:0]);
    endfunction

    function automatic bit valid_phase(input logic [63:0] phase);
        return phase[63:44] == 0 && phase[43:26] <= 18'd88199 && phase[25:17] <= 9'd174 &&
               phase[16:8] <= 9'd149 && phase[7:0] <= 8'd146;
    endfunction
endpackage

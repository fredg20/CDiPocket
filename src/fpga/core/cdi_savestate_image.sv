// Build and validate the entire base CD-i image in upper SDRAM. The caller
// holds the machine paused, and during restore_commit it must retain that
// ownership until done (or reset the machine if the operation is aborted).
module cdi_savestate_image (
    input  wire         clk,
    input  wire         reset,
    input  wire         owner,
    input  wire         grant,
    input  wire         start,
    input  wire         full_image,
    input  wire         restore,
    input  wire [31:0]  uploaded_bytes,
    input  wire [9:0]   first_page,
    input  wire [9:0]   page_count,
    output wire         active,
    output reg          done = 0,
    output reg          error = 0,
    output reg          restore_commit = 0,

    input  wire         identity_ready,
    input  wire [1:0]   machine_flags,
    input  wire [31:0]  boot0_crc,
    input  wire [31:0]  boot1_crc,
    input  wire [255:0] disc_id,

    input  wire [43:0]  phase,
    output wire         phase_write,
    output wire [43:0]  phase_data,
    output wire         native_hold,
    output wire         native_write,
    output wire [2:0]   native_block,
    output wire [13:0]  native_addr,
    output wire [31:0]  native_data_in,
    input  wire [31:0]  native_data_out,
    input  wire         native_ready,

    input  wire         memory_busy,
    input  wire         memory_valid,
    input  wire [15:0]  memory_data,
    output wire [24:0]  memory_addr,
    output wire         memory_read,
    output wire         memory_write,
    output wire [15:0]  memory_write_data
);
    import cdi_savestate_format::*;
    localparam [21:0] LAST_WORD = 22'(CDI_IMAGE_BYTES - 4);
    localparam [21:0] LAST_HEADER_WORD = 22'(HEADER_BYTES - 4);
    localparam [21:0] FIRST_PAYLOAD_WORD = 22'(HEADER_BYTES);
    localparam [21:0] FIRST_LOCAL_WORD = 22'(LOCAL_OFFSET);
    localparam [21:0] RESERVED_FIRST_WORD = 22'(section_offset(int'(DISPLAY_RESERVED)));
    localparam [21:0] RESERVED_END = 22'(section_offset(int'(DISC_CACHE)));
    localparam [21:0] PHASE_HIGH_WORD = 22'(PHASE_OFFSET);
    localparam [21:0] PHASE_LOW_WORD = PHASE_HIGH_WORD + 22'd4;

    typedef enum logic [3:0] {IDLE, START_BULK, COPY_BULK, START_LOCAL, STREAM_LOCAL,
                              SCAN_HEADER, SCAN_PAYLOAD, WRITE_HEADER, LOAD_PHASE,
                              WAIT_PHASE, COMMIT_IMAGE, ABORT_DRAIN} image_state_t;
    image_state_t state = IDLE;
    reg whole, loading;
    reg [9:0] saved_first_page, saved_page_count;
    reg [1:0] saved_flags;
    reg [31:0] saved_boot0, saved_boot1;
    reg [255:0] saved_disc;
    reg [21:0] offset;
    reg [31:0] crc, expected_crc;
    reg [63:0] file_phase;

    assign active = state != IDLE;
    wire valid_request = owner && (full_image ?
        identity_ready && (!restore || uploaded_bytes == CDI_IMAGE_BYTES) : !restore);
    wire identity_matches = identity_ready &&
        {machine_flags, boot0_crc, boot1_crc, disc_id} == {saved_flags, saved_boot0, saved_boot1, saved_disc};
    wire aborting = active && (!owner || (whole && !restore_commit && !identity_matches));
    wire access = !reset && owner && !aborting && state != ABORT_DRAIN;
    assign phase_write = state == LOAD_PHASE && access && grant;
    assign phase_data = file_phase[43:0];

    wire copy_done, copy_error, copy_read, copy_write;
    wire [24:0] copy_addr, stage_addr;
    wire [15:0] copy_data, stage_write_data;
    wire copy_selected = state == START_BULK || state == COPY_BULK;
    cdi_savestate_sdram_copy pages (
        .clk, .reset, .owner(access && copy_selected), .grant,
        .start(state == START_BULK && access), .restore(loading),
        .first_page(saved_first_page), .page_count(saved_page_count), .active(),
        .done(copy_done), .error(copy_error), .memory_busy, .memory_valid, .memory_data,
        .memory_addr(copy_addr), .memory_read(copy_read), .memory_write(copy_write), .memory_write_data(copy_data)
    );

    wire capture_valid, restore_ready, local_done;
    wire [31:0] capture_data, staged_word;
    wire stage_ack;
    wire streaming = state == STREAM_LOCAL;
    cdi_savestate_local local_state (
        .clk, .reset(reset || !access), .start(state == START_LOCAL), .restore(loading), .done(local_done),
        .native_hold, .native_write, .native_block, .native_addr, .native_data_in, .native_data_out, .native_ready,
        .phase, .capture_valid, .capture_data, .capture_ready(streaming && !loading && stage_ack),
        .restore_valid(streaming && loading && stage_ack), .restore_data(staged_word), .restore_ready
    );

    wire [31:0] wanted_header_word = header_word(int'(offset[5:2]), CDI_IMAGE_BYTES, CDI_LAYOUT,
        {30'd0, saved_flags}, saved_boot0, saved_boot1, ~crc, saved_disc);
    wire writing_stage = state == WRITE_HEADER || (streaming && !loading);
    wire request_stage = state == WRITE_HEADER || state == SCAN_HEADER || state == SCAN_PAYLOAD ||
        (streaming && (loading ? restore_ready : capture_valid));
    wire stage_read, stage_write;
    cdi_savestate_stage_port staged_image (
        .clk, .reset(reset || !access || !active), .grant,
        .request(request_stage), .write_word(writing_stage), .address(STAGING_BASE + {3'd0, offset}),
        .word_in(state == WRITE_HEADER ? wanted_header_word : capture_data), .word_out(staged_word), .ack(stage_ack),
        .memory_busy, .memory_valid, .memory_data, .memory_addr(stage_addr),
        .memory_read(stage_read), .memory_write(stage_write), .memory_write_data(stage_write_data)
    );

    assign memory_addr = copy_selected ? copy_addr : stage_addr;
    assign memory_read = copy_selected ? copy_read : stage_read;
    assign memory_write = copy_selected ? copy_write : stage_write;
    assign memory_write_data = copy_selected ? copy_data : stage_write_data;

    wire [31:0] next_crc = crc_word(crc, staged_word);
    wire invalid_reserved_word = offset >= RESERVED_FIRST_WORD && offset < RESERVED_END && staged_word != 0;
    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            done <= 0;
            error <= 0;
            restore_commit <= 0;
        end else if (aborting) begin
            state <= ABORT_DRAIN;
            if (!memory_busy) begin
                state <= IDLE;
                error <= 1;
                restore_commit <= 0;
            end
        end else case (state)
            IDLE: if (start) begin
                done <= 0;
                error <= !valid_request;
                if (valid_request) begin
                    whole <= full_image;
                    loading <= restore;
                    saved_first_page <= full_image ? 10'd0 : first_page;
                    saved_page_count <= full_image ? 10'(LIVE_PAGES) : page_count;
                    {saved_flags, saved_boot0, saved_boot1, saved_disc} <= {machine_flags, boot0_crc, boot1_crc, disc_id};
                    offset <= 0;
                    crc <= '1;
                    state <= full_image && restore ? SCAN_HEADER : START_BULK;
                end
            end
            START_BULK: state <= COPY_BULK;
            COPY_BULK: if (copy_error) begin
                error <= 1;
                restore_commit <= 0;
                state <= IDLE;
            end else if (copy_done) begin
                offset <= FIRST_LOCAL_WORD;
                if (whole) state <= START_LOCAL;
                else begin
                    done <= 1;
                    state <= IDLE;
                end
            end
            START_LOCAL: state <= STREAM_LOCAL;
            STREAM_LOCAL: begin
                if (stage_ack) offset <= offset + 22'd4;
                if (local_done) begin
                    offset <= FIRST_PAYLOAD_WORD;
                    state <= loading ? LOAD_PHASE : SCAN_PAYLOAD;
                end
            end
            SCAN_HEADER: if (stage_ack) begin
                offset <= offset + 22'd4;
                if (offset[5:2] == 7) expected_crc <= staged_word;
                else if (staged_word != wanted_header_word) begin
                    state <= IDLE;
                    error <= 1;
                end else if (offset == LAST_HEADER_WORD) state <= SCAN_PAYLOAD;
            end
            SCAN_PAYLOAD: if (stage_ack) begin
                offset <= offset + 22'd4;
                crc <= next_crc;
                if (offset == PHASE_HIGH_WORD) file_phase[63:32] <= staged_word;
                if (offset == PHASE_LOW_WORD) file_phase[31:0] <= staged_word;
                if (invalid_reserved_word) begin
                    error <= 1;
                    state <= IDLE;
                end else if (offset == LAST_WORD) begin
                    if (!valid_phase(file_phase) || (loading && expected_crc != ~next_crc)) begin
                        error <= 1;
                        state <= IDLE;
                    end else if (loading) state <= COMMIT_IMAGE;
                    else begin
                        offset <= 0;
                        state <= WRITE_HEADER;
                    end
                end
            end
            // The pause sequencer can still cancel between validation and
            // this clock edge. Once committed, it must keep ownership.
            COMMIT_IMAGE: if (grant) begin
                restore_commit <= 1;
                state <= START_BULK;
            end
            WRITE_HEADER: if (stage_ack) begin
                offset <= offset + 22'd4;
                if (offset == LAST_HEADER_WORD) begin
                    done <= 1;
                    state <= IDLE;
                end
            end
            LOAD_PHASE: if (phase_write) state <= WAIT_PHASE;
            WAIT_PHASE: if (grant) begin
                restore_commit <= 0;
                done <= 1;
                state <= IDLE;
            end
            ABORT_DRAIN: if (!memory_busy) begin
                state <= IDLE;
                error <= 1;
                restore_commit <= 0;
            end
            default: state <= IDLE;
        endcase
    end
endmodule

// Word access to the staging range. Reads retain one aligned four-beat SDRAM
// burst; writes use the existing single-halfword write mode.
module cdi_savestate_stage_port (
    input  wire        clk,
    input  wire        reset,
    input  wire        grant,
    input  wire        request,
    input  wire        write_word,
    input  wire [24:0] address,
    input  wire [31:0] word_in,
    output wire [31:0] word_out,
    output wire        ack,
    input  wire        memory_busy,
    input  wire        memory_valid,
    input  wire [15:0] memory_data,
    output wire [24:0] memory_addr,
    output wire        memory_read,
    output wire        memory_write,
    output wire [15:0] memory_write_data
);
    typedef enum logic [1:0] {IDLE, READ_BURST, WRITE_LOW, WRITE_DRAIN} port_state_t;
    port_state_t state = IDLE;
    reg [21:0] read_tag;
    reg [63:0] read_buffer;
    reg [1:0] read_half;
    reg cache_valid = 0;
    reg [24:0] low_addr;
    reg [15:0] low_data;
    wire hit = cache_valid && read_tag == address[24:3];
    wire available = grant && !memory_busy && !reset;
    assign ack = !reset && ((state == IDLE && request && !write_word && hit) ||
                            (state == WRITE_DRAIN && !memory_busy));
    assign word_out = address[2] ? read_buffer[31:0] : read_buffer[63:32];
    assign memory_read = state == IDLE && available && request && !write_word && !hit;
    assign memory_write = available && ((state == IDLE && request && write_word) || state == WRITE_LOW);
    assign memory_addr = state == WRITE_LOW ? low_addr : write_word ? address : {address[24:3], 3'b000};
    assign memory_write_data = state == WRITE_LOW ? low_data : word_in[31:16];

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            cache_valid <= 0;
        end else case (state)
            IDLE: if (memory_read) begin
                read_tag <= address[24:3];
                read_half <= 0;
                cache_valid <= 0;
                state <= READ_BURST;
            end else if (memory_write) begin
                low_addr <= address + 25'd2;
                low_data <= word_in[15:0];
                cache_valid <= 0;
                state <= WRITE_LOW;
            end
            READ_BURST: if (memory_valid) begin
                read_buffer <= {read_buffer[47:0], memory_data};
                read_half <= read_half + 1'b1;
                if (read_half == 3) begin
                    cache_valid <= 1;
                    state <= IDLE;
                end
            end
            WRITE_LOW: if (memory_write) state <= WRITE_DRAIN;
            WRITE_DRAIN: if (ack) state <= IDLE;
        endcase
    end
endmodule

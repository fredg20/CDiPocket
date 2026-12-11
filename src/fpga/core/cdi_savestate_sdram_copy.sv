// Move whole 4 KiB pages between CD-i RAM and the state file in SDRAM.
// All addresses on the memory port are byte addresses. The requester owns
// the memory port for the entire operation and grants individual accesses.
module cdi_savestate_sdram_copy (
    input  wire        clk,
    input  wire        reset,
    input  wire        owner,
    input  wire        grant,
    input  wire        start,
    input  wire        restore,
    input  wire [9:0]  first_page,
    input  wire [9:0]  page_count,
    output wire        active,
    output reg         done = 0,
    output reg         error = 0,

    input  wire        memory_busy,
    input  wire        memory_valid,
    input  wire [15:0] memory_data,
    output wire [24:0] memory_addr,
    output wire        memory_read,
    output wire        memory_write,
    output reg  [15:0] memory_write_data
);
    import cdi_savestate_format::*;
    localparam [10:0] RAM_PAGES = 11'(LIVE_PAGES);
    localparam [24:0] STAGING_RAM = STAGING_BASE + 25'(HEADER_BYTES);
    localparam [10:0] LAST_WORD = 2047;
    typedef enum logic [2:0] {IDLE, READ_REQUEST, READ_BURST, WRITE_PRIME,
                              WRITE_WORD, PAGE_DRAIN, ABORT_DRAIN} copy_state_t;
    copy_state_t state = IDLE;

    reg writing_live;
    reg [9:0] page, pages_left;
    reg [10:0] word_index;
    wire [10:0] end_page = {1'b0, first_page} + {1'b0, page_count};
    wire valid_range = page_count != 0 && end_page <= RAM_PAGES;
    wire [24:0] byte_offset = {3'd0, page, word_index, 1'b0};
    // The last 128 file pages skip the gap between the cartridge windows.
    wire [24:0] live_addr = byte_offset + (page >= 10'd512 ? 25'h080000 : 25'd0);
    wire [24:0] staged_addr = STAGING_RAM + byte_offset;
    wire reading = state == READ_REQUEST || state == READ_BURST;
    assign memory_addr = reading == writing_live ? staged_addr : live_addr;
    assign active = state != IDLE;
    wire can_issue = owner && grant && !memory_busy && !reset;
    assign memory_read = state == READ_REQUEST && can_issue;
    assign memory_write = state == WRITE_WORD && can_issue;

    reg [15:0] page_buffer [0:LAST_WORD];
    wire [10:0] next_word = word_index + 1'b1;
    always @(posedge clk) begin
        if (state == READ_BURST && memory_valid)
            page_buffer[word_index] <= memory_data;
        if (state == WRITE_PRIME || memory_write)
            memory_write_data <= page_buffer[state == WRITE_PRIME ? word_index : next_word];
    end

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            done <= 0;
            error <= 0;
        end else if (active && !owner) begin
            state <= ABORT_DRAIN;
            if (!memory_busy) begin
                state <= IDLE;
                error <= 1;
            end
        end else case (state)
            IDLE: if (start) begin
                done <= 0;
                error <= !owner || !valid_range;
                if (owner && valid_range) begin
                    writing_live <= restore;
                    page <= first_page;
                    pages_left <= page_count;
                    word_index <= 0;
                    state <= READ_REQUEST;
                end
            end
            READ_REQUEST: if (memory_read) state <= READ_BURST;
            READ_BURST: if (memory_valid) begin
                word_index <= next_word;
                if (word_index == LAST_WORD) state <= WRITE_PRIME;
                else if (word_index[1:0] == 2'b11) state <= READ_REQUEST;
            end
            WRITE_PRIME: state <= WRITE_WORD;
            WRITE_WORD: if (memory_write) begin
                word_index <= next_word;
                if (word_index == LAST_WORD) state <= PAGE_DRAIN;
            end
            PAGE_DRAIN: if (can_issue) begin
                if (pages_left == 1) begin
                    state <= IDLE;
                    done <= 1;
                end else begin
                    page <= page + 1'b1;
                    pages_left <= pages_left - 1'b1;
                    state <= READ_REQUEST;
                end
            end
            ABORT_DRAIN: if (!memory_busy) begin
                state <= IDLE;
                error <= 1;
            end
            default: state <= IDLE;
        endcase
    end
endmodule

// The diagnostic host holds the command parameters until the core responds.
// Report completion only after the result and timing counter have crossed.
module cdi_savestate_copy_command (
    input  wire        host_clk,
    input  wire        host_reset_n,
    input  wire        host_start,
    input  wire        host_full,
    input  wire        host_restore,
    input  wire [19:0] host_pages,
    output wire        host_active,
    output wire        host_done,
    output wire        host_error,
    output wire [31:0] host_cycles,

    input  wire        clk,
    input  wire        reset,
    input  wire        owner,
    output wire        copy_start,
    output wire        copy_full,
    output wire        copy_restore,
    output wire [9:0]  copy_first_page,
    output wire [9:0]  copy_page_count,
    input  wire        copy_done,
    input  wire        copy_error
);
    reg request = 0, ack = 0;
    reg [21:0] command_data = 0;
    reg issued = 0;
    wire command_core, ack_host, failed_host;
    reg failed = 0;
    reg [31:0] result_cycles = 0;
    wire [31:0] cycles_host;

    synch_3 request_sync (.clk, .i(request), .o(command_core));
    synch_3 ack_sync (.clk(host_clk), .i(ack), .o(ack_host));
    synch_3 #(33) result_sync (.clk(host_clk), .i({failed, result_cycles}), .o({failed_host, cycles_host}));

    assign host_active = request != ack_host;
    assign host_done = issued && !host_active && !failed_host;
    assign host_error = issued && !host_active && failed_host;
    assign host_cycles = host_done ? cycles_host : 32'd0;
    assign {copy_full, copy_restore, copy_page_count, copy_first_page} = command_data;
    always @(posedge host_clk) begin
        if (!host_reset_n) issued <= 0;
        else if (host_start && !host_active) begin
            command_data <= {host_full, host_restore, host_pages};
            request <= !request;
            issued <= 1;
        end
    end

    typedef enum logic [1:0] {WAIT_COMMAND, WAIT_COPY, SEND_RESULT} command_state_t;
    command_state_t state = WAIT_COMMAND;
    reg [31:0] cycles = 0;
    assign copy_start = state == WAIT_COMMAND && command_core != ack && owner && !reset;

    always @(posedge clk) begin
        case (state)
            WAIT_COMMAND: if (command_core != ack) begin
                cycles <= 1;
                if (copy_start) state <= WAIT_COPY;
                else begin
                    failed <= 1;
                    result_cycles <= 0;
                    state <= SEND_RESULT;
                end
            end
            WAIT_COPY: begin
                cycles <= cycles + 1'b1;
                if (copy_done || copy_error || reset) begin
                    failed <= copy_error || reset;
                    result_cycles <= cycles;
                    state <= SEND_RESULT;
                end
            end
            SEND_RESULT: begin
                ack <= command_core;
                state <= WAIT_COMMAND;
            end
            default: state <= WAIT_COMMAND;
        endcase
    end
endmodule

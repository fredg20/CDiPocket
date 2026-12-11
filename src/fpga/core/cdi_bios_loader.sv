// Copies an APF firmware asset into its MCD212 ROM window and verifies it
// by comparing the CRC of the uploaded words with a full SDRAM readback.
module cdi_bios_loader #(
    parameter [15:0] SLOT_ID = 0,
    parameter [31:0] BRIDGE_BASE = 32'h11000000,
    parameter [24:0] PHYSICAL_BASE = 25'h0400000,
    parameter integer ROM_BYTES = 524288,
    parameter bit PLAY_ROM = 0
) (
    input  wire        host_clk,
    input  wire        host_request,
    input  wire [15:0] host_slot,
    input  wire [31:0] host_size,
    output wire        host_ok,
    input  wire        host_complete,
    input  wire [31:0] bridge_addr,
    input  wire        bridge_wr,
    input  wire [31:0] bridge_data,
    input  wire        clk,
    input  wire        reset,
    input  wire        busy,
    input  wire        refresh_due,
    input  wire [15:0] mem_data,
    input  wire        mem_valid,
    output wire [24:0] address,
    output wire [15:0] write_word,
    output wire        wr,
    output wire        rd,
    output reg         ready = 0,
    output wire        error,
    output wire [2:0]  error_code,
    output wire [31:0] rom_crc,
    input  wire        play_direct,
    input  wire        play_selected,
    output wire        play_pending,
    output reg         play_applied = 0
);
    localparam BRIDGE_ADDR_BITS = $clog2(ROM_BYTES);
    localparam MEMORY_ADDR_BITS = $clog2(ROM_BYTES / 2);
    localparam [17:0] BRIDGE_WORDS = ROM_BYTES / 4;
    localparam [MEMORY_ADDR_BITS-1:0] LAST_MEMORY_WORD = ROM_BYTES / 2 - 1;

    reg host_request_q = 0;
    reg host_loading = 0, host_loaded = 0;
    reg [1:0] host_error = 0;
    reg [17:0] bridge_index = 0;
    wire fifo_full, fifo_empty;
    wire [31:0] fifo_data;
    wire rom_select = bridge_addr[31:BRIDGE_ADDR_BITS] == BRIDGE_BASE[31:BRIDGE_ADDR_BITS];
    wire in_order = bridge_addr[1:0] == 0 && bridge_addr[BRIDGE_ADDR_BITS-1:2] == bridge_index;
    wire push = host_loading && host_error == 0 && bridge_wr && rom_select && in_order && !fifo_full;
    assign host_ok = host_slot == SLOT_ID && host_size == ROM_BYTES;

    always @(posedge host_clk) begin
        host_request_q <= host_request;
        if (host_request && !host_request_q && host_slot == SLOT_ID) begin
            host_loading <= host_ok;
            host_loaded <= 0;
            host_error <= host_ok ? 2'd0 : 2'd1;
            bridge_index <= 0;
        end else if (host_loading) begin
            if (push) bridge_index <= bridge_index + 1'b1;
            if (host_error == 0) begin
                if (bridge_wr && rom_select && !push)
                    host_error <= fifo_full && in_order ? 2'd2 : 2'd1;
                else if (host_complete && bridge_index != BRIDGE_WORDS)
                    host_error <= 2'd1;
            end
            if (host_complete) begin
                host_loading <= 0;
                host_loaded <= host_error == 0 && bridge_index == BRIDGE_WORDS;
            end
        end
    end

    wire host_loaded_cdi;
    wire [1:0] host_error_cdi;
    synch_3 sync_loaded(.i(host_loaded), .o(host_loaded_cdi), .clk(clk));
    synch_3 #(2) sync_error(.i(host_error), .o(host_error_cdi), .clk(clk));

    typedef enum logic [2:0] {
        TAKE_WORD, WRITE_HIGH, WRITE_LOW, READ_START, READ_BURST, DONE, PLAY_WRITE, PLAY_DRAIN
    } state_t;
    state_t state = TAKE_WORD;
    wire pop = state == TAKE_WORD && !fifo_empty && !host_error_cdi && !reset;
    dcfifo #(
        .intended_device_family("Cyclone V"), .lpm_numwords(256), .lpm_width(32),
        .lpm_widthu(8), .lpm_showahead("ON"), .overflow_checking("ON"),
        .underflow_checking("ON"), .use_eab("ON")
    ) upload_fifo (
        .wrclk(host_clk), .wrreq(push), .data(bridge_data), .wrfull(fifo_full),
        .rdclk(clk), .rdreq(pop), .q(fifo_data), .rdempty(fifo_empty), .aclr(1'b0)
    );

    reg [31:0] data_word;
    reg [MEMORY_ADDR_BITS-1:0] memory_index = 0;
    reg [31:0] write_crc = 32'hFFFFFFFF, read_crc = 32'hFFFFFFFF;
    assign rom_crc = write_crc;
    reg crc_error = 0;
    reg play_install = 0;
    reg [2:0] play_word = 0;
    reg [15:0] play_original [0:4];
    localparam [24:0] PLAY_ENTRY = 25'h46611a, PLAY_CRC = 25'h47e8be;
    localparam [31:0] PLAY_PREFIX_CRC = 32'h14a731ee;
    wire [24:0] image_address = PHYSICAL_BASE + {memory_index, 1'b0};
    reg [2:0] image_play_word;
    always_comb begin
        case (image_address)
            PLAY_ENTRY:     image_play_word = 0;
            PLAY_ENTRY + 2: image_play_word = 1;
            PLAY_ENTRY + 4: image_play_word = 2;
            PLAY_CRC:       image_play_word = 3;
            PLAY_CRC + 2:   image_play_word = 4;
            default:        image_play_word = 7;
        endcase
    end

    wire [15:0] upload_word = state == WRITE_HIGH ? data_word[31:16] : data_word[15:0];
    wire mapped_play_word = PLAY_ROM && image_play_word < 5;
    wire prepare_play_word = mapped_play_word && (play_applied ||
        (image_play_word == 0 && write_crc == PLAY_PREFIX_CRC && upload_word == 16'h2d46));
    wire verify_prepared_word = mapped_play_word && play_applied;
    wire [15:0] readback_word = verify_prepared_word ? play_original[image_play_word] : mem_data;
    wire bad_play_word = verify_prepared_word && mem_data != prepared_word(image_play_word);
    wire take_memory = !busy && !refresh_due && !host_error_cdi && !reset;
    assign play_pending = PLAY_ROM && ((play_selected && play_direct != play_applied) ||
                                      state == PLAY_WRITE || state == PLAY_DRAIN);
    assign wr = take_memory && (state == WRITE_HIGH || state == WRITE_LOW || state == PLAY_WRITE);
    assign rd = take_memory && state == READ_START;
    assign address = state == PLAY_WRITE ? play_word_address(play_word) : image_address;
    assign write_word = state == PLAY_WRITE ? (play_install ? prepared_word(play_word) : play_original[play_word]) :
                        prepare_play_word ? prepared_word(image_play_word) : upload_word;

    function automatic [24:0] play_word_address(input [2:0] word_index);
        case (word_index)
            0: play_word_address = PLAY_ENTRY;
            1: play_word_address = PLAY_ENTRY + 2;
            2: play_word_address = PLAY_ENTRY + 4;
            3: play_word_address = PLAY_CRC;
            default: play_word_address = PLAY_CRC + 2;
        endcase
    endfunction

    // START_CDI / F$Exit in the OS-9 play module and its updated CRC.
    function automatic [15:0] prepared_word(input [2:0] word_index);
        case (word_index)
            0: prepared_word = 16'h7201;
            1: prepared_word = 16'h4e40;
            2: prepared_word = 16'h0006;
            3: prepared_word = 16'h00ad;
            default: prepared_word = 16'h8ac6;
        endcase
    endfunction

    function automatic [31:0] crc_step(input [31:0] crc, input [15:0] value);
        reg [31:0] result;
        begin
            result = crc;
            for (int bit_index = 15; bit_index >= 0; bit_index--) begin
                if (result[31] ^ value[bit_index]) result = (result << 1) ^ 32'h04C11DB7;
                else result = result << 1;
            end
            crc_step = result;
        end
    endfunction

    assign error = host_error_cdi || crc_error;
    // 1: missing or unordered transfer; 2: upload FIFO full; 3: SDRAM CRC.
    assign error_code = host_error_cdi != 0 ? {1'b0, host_error_cdi}
                       : (crc_error ? 3'd3 : 3'd0);
    always @(posedge clk) begin
        if (reset) begin
            state <= TAKE_WORD;
            ready <= 0;
            crc_error <= 0;
            write_crc <= 32'hFFFFFFFF;
            read_crc <= 32'hFFFFFFFF;
            memory_index <= 0;
            play_applied <= 0;
        end else case (state)
            TAKE_WORD: if (pop) begin
                data_word <= fifo_data;
                state <= WRITE_HIGH;
            end
            WRITE_HIGH, WRITE_LOW: if (wr) begin
                // Stage the prepared image during upload. Keep the original
                // words and CRC for full identification and safe restoration.
                if (mapped_play_word)
                    play_original[image_play_word] <= upload_word;
                if (prepare_play_word)
                    play_applied <= 1;
                write_crc <= crc_step(write_crc, upload_word);
                memory_index <= memory_index + 1'b1;
                if (state == WRITE_HIGH)
                    state <= WRITE_LOW;
                else
                    state <= memory_index == LAST_MEMORY_WORD ? READ_START : TAKE_WORD;
            end
            READ_START: if (rd) state <= READ_BURST;
            READ_BURST: if (mem_valid) begin
                read_crc <= crc_step(read_crc, readback_word);
                if (bad_play_word)
                    crc_error <= 1;
                memory_index <= memory_index + 1'b1;
                if (memory_index == LAST_MEMORY_WORD) begin
                    crc_error <= crc_error || bad_play_word || crc_step(read_crc, readback_word) != write_crc;
                    state <= DONE;
                end else if (memory_index[1:0] == 2'b11) begin
                    state <= READ_START;
                end
            end
            DONE: begin
                ready <= host_loaded_cdi && !error;
                if (PLAY_ROM && ready && play_selected && play_direct != play_applied) begin
                    play_install <= play_direct;
                    play_word <= 0;
                    state <= PLAY_WRITE;
                end
            end
            PLAY_WRITE: if (wr) begin
                if (play_word == 4)
                    state <= PLAY_DRAIN;
                else
                    play_word <= play_word + 1'b1;
            end
            PLAY_DRAIN: if (!busy) begin
                play_applied <= play_install;
                state <= DONE;
            end
            default: state <= TAKE_WORD;
        endcase
    end
endmodule

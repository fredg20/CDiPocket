// APF presents a load as query, bridge upload, then execute. A save executes
// first and is read out once the prefetched words are visible at the bridge.
module cdi_savestate_apf #(
    parameter int TIMEOUT_CYCLES = 148500000
) (
    input  wire        host_clk,
    input  wire        host_reset_n,
    input  wire        available,
    input  wire        pause_busy,
    input  wire        paused,
    output wire        pause_request,
    output wire        protect_restore_media,

    input  wire        save_request,
    input  wire        load_query,
    input  wire        load_request,
    output wire        supported,
    output wire [31:0] blob_addr,
    output wire [31:0] blob_bytes,
    output wire        save_ack,
    output wire        save_busy,
    output bit         save_ok,
    output bit         save_error,
    output wire        load_ack,
    output wire        load_busy,
    output bit         load_ok,
    output bit         load_error,

    input  wire [31:0] bridge_addr,
    input  wire        bridge_wr,
    input  wire        bridge_rd,
    input  wire [31:0] bridge_data,
    output wire        bridge_selected,
    output wire [31:0] bridge_read_data,

    output wire        image_start,
    output wire        image_restore,
    input  wire        image_done,
    input  wire        image_error,

    input  wire        clk,
    input  wire        reset,
    input  wire        grant,
    input  wire        memory_busy,
    input  wire        memory_valid,
    input  wire [15:0] memory_data,
    output wire [24:0] memory_addr,
    output wire        memory_read,
    output wire        memory_write,
    output wire [15:0] memory_write_data
);
    import cdi_savestate_format::*;
    localparam [31:0] APF_BASE = 32'h18000000;
    localparam [19:0] FILE_WORDS = 20'(CDI_IMAGE_BYTES / 4);
    localparam int COUNTER_BITS = $clog2(TIMEOUT_CYCLES + 1);
    localparam int FIFO_BITS = 10;
    localparam int PREFILL_WORDS = 256;

    typedef enum logic [3:0] {IDLE, SAVE_PAUSE, SAVE_START, SAVE_CAPTURE, SAVE_PREFILL, SAVE_READ,
                              RECEIVE, LOAD_PAUSE, LOAD_START, LOAD_APPLY} host_state_t;
    host_state_t state = IDLE, previous_state = IDLE;
    bit save_seen, load_seen;
    bit [19:0] host_index;
    bit [COUNTER_BITS-1:0] counter;
    bit receive_error;
    wire expired = counter == COUNTER_BITS'(TIMEOUT_CYCLES);

    wire receiving = state == RECEIVE;
    wire uploading = receiving || state == LOAD_PAUSE;
    wire prefetching = state == SAVE_PREFILL || state == SAVE_READ;
    assign pause_request = state != IDLE && !receiving;
    assign protect_restore_media = state == LOAD_START || state == LOAD_APPLY;
    assign supported = host_reset_n && (available || pause_request) && (!pause_busy || pause_request);
    assign blob_addr = APF_BASE;
    assign blob_bytes = CDI_IMAGE_BYTES;
    assign save_ack = save_request && save_seen;
    assign load_ack = load_request && load_seen;
    assign save_busy = state == SAVE_PAUSE || state == SAVE_START || state == SAVE_CAPTURE || state == SAVE_PREFILL;
    assign load_busy = state == LOAD_PAUSE || state == LOAD_START || state == LOAD_APPLY;
    assign image_start = state == SAVE_START || state == LOAD_START;
    assign image_restore = state == LOAD_START || state == LOAD_APPLY;
    assign bridge_selected = bridge_addr[31:22] == APF_BASE[31:22];
    wire ordered_word = bridge_addr[21:0] == {host_index, 2'b00} && host_index < FILE_WORDS;
    wire new_save = save_request && !save_seen;
    wire can_start_save = supported && (state == IDLE || receiving);

    wire up_full, up_empty, down_full, down_empty;
    wire [31:0] up_word, down_word;
    wire receive_push = receiving && bridge_selected && bridge_wr && ordered_word && !up_full && !receive_error;
    wire send_pop = state == SAVE_READ && bridge_selected && bridge_rd && ordered_word && !down_empty;
    wire repeat_read = host_index != 0 && bridge_addr[21:0] == {host_index - 20'd1, 2'b00};
    reg [31:0] response_word = 0;
    // The PHY ships the preceding response, then strobes the next address.
    // Keep the final response available for the read that flushes the pipe.
    assign bridge_read_data = response_word;
    always @(posedge host_clk) begin
        if (!host_reset_n || state == SAVE_START) response_word <= 0;
        else if (send_pop) response_word <= down_word;
    end

    wire uploading_core, prefetch_core;
    wire staged_ack;
    bit [19:0] core_index;
    bit upload_complete;
    wire upload_done, prefilled;
    wire up_pop = uploading_core && staged_ack;
    wire down_push = prefetch_core && staged_ack;
    wire [31:0] staged_word;
    synch_3 #(2) direction_sync (.clk, .i({uploading, prefetching}), .o({uploading_core, prefetch_core}));
    synch_3 #(2) progress_sync (.clk(host_clk),
        .i({upload_complete, prefetch_core && core_index >= 20'(PREFILL_WORDS)}),
        .o({upload_done, prefilled}));

    dcfifo #(
        .intended_device_family("Cyclone V"), .lpm_numwords(1 << FIFO_BITS), .lpm_width(32),
        .lpm_widthu(FIFO_BITS), .lpm_showahead("ON"), .overflow_checking("ON"),
        .underflow_checking("ON"), .use_eab("ON"), .read_aclr_synch("ON"), .write_aclr_synch("ON")
    ) upload_fifo (
        .aclr(!host_reset_n || !uploading),
        .wrclk(host_clk), .wrreq(receive_push), .data(bridge_data), .wrfull(up_full),
        .rdclk(clk), .rdreq(up_pop), .q(up_word), .rdempty(up_empty)
    );
    dcfifo #(
        .intended_device_family("Cyclone V"), .lpm_numwords(1 << FIFO_BITS), .lpm_width(32),
        .lpm_widthu(FIFO_BITS), .lpm_showahead("ON"), .overflow_checking("ON"),
        .underflow_checking("ON"), .use_eab("ON"), .read_aclr_synch("ON"), .write_aclr_synch("ON")
    ) download_fifo (
        .aclr(!host_reset_n || !prefetching),
        .wrclk(clk), .wrreq(down_push), .data(staged_word), .wrfull(down_full),
        .rdclk(host_clk), .rdreq(send_pop), .q(down_word), .rdempty(down_empty)
    );

    wire memory_request = core_index < FILE_WORDS &&
        ((uploading_core && !up_empty) || (prefetch_core && !down_full));
    cdi_savestate_stage_port stage (
        .clk, .reset(reset || (!uploading_core && !prefetch_core)), .grant,
        .request(memory_request), .write_word(uploading_core),
        .address(STAGING_BASE + {3'd0, core_index, 2'b00}),
        .word_in(up_word), .word_out(staged_word), .ack(staged_ack),
        .memory_busy, .memory_valid, .memory_data, .memory_addr,
        .memory_read, .memory_write, .memory_write_data
    );
    always @(posedge clk) begin
        if (reset || (!uploading_core && !prefetch_core)) begin
            core_index <= 0;
            upload_complete <= 0;
        end else if (staged_ack) begin
            core_index <= core_index + 1'b1;
            if (uploading_core && core_index == FILE_WORDS - 1'b1) upload_complete <= 1;
        end
    end

    always @(posedge host_clk) begin
        previous_state <= state;
        save_seen <= save_request;
        load_seen <= load_request;
        if (state == IDLE || previous_state != state || receive_push || send_pop) counter <= 0;
        else if (!expired) counter <= counter + 1'b1;

        if (!host_reset_n) begin
            state <= IDLE;
            save_ok <= 0;
            save_error <= 0;
            load_ok <= 0;
            load_error <= 0;
        end else begin
            if (new_save) begin
                save_ok <= 0;
                save_error <= !can_start_save;
                if (can_start_save) state <= SAVE_PAUSE;
            end
            if (load_request && !load_seen) begin
                load_ok <= 0;
                load_error <= !receiving || receive_error || host_index != FILE_WORDS || !available;
                if (receiving) begin
                    if (!receive_error && host_index == FILE_WORDS && available) state <= LOAD_PAUSE;
                    else state <= IDLE;
                end
            end

            case (state)
                IDLE: if (load_query && supported && !save_request && !load_request) begin
                    host_index <= 0;
                    receive_error <= 0;
                    state <= RECEIVE;
                end
                RECEIVE: if (!(new_save && can_start_save)) begin
                    if (receive_push) begin
                        host_index <= host_index + 1'b1;
                        if (host_index == 0) begin
                            load_ok <= 0;
                            load_error <= 0;
                        end
                    end
                    else if (bridge_selected && bridge_wr) receive_error <= 1;
                    if (expired) begin
                        if (host_index != 0 || receive_error) load_error <= 1;
                        state <= IDLE;
                    end
                end
                LOAD_PAUSE: if (paused && upload_done) state <= LOAD_START;
                            else if (expired) begin load_error <= 1; state <= IDLE; end
                LOAD_START: state <= LOAD_APPLY;
                LOAD_APPLY: if (image_done || image_error) begin
                    state <= IDLE;
                    load_ok <= image_done;
                    load_error <= image_error;
                end
                SAVE_PAUSE: if (paused) state <= SAVE_START;
                            else if (expired) begin save_error <= 1; state <= IDLE; end
                SAVE_START: state <= SAVE_CAPTURE;
                SAVE_CAPTURE: if (image_error || !paused) begin
                    save_error <= 1;
                    state <= IDLE;
                end else if (image_done) begin
                    host_index <= 0;
                    state <= SAVE_PREFILL;
                end
                SAVE_PREFILL: if (!paused || expired) begin
                    save_error <= 1;
                    state <= IDLE;
                end else if (prefilled && !down_empty) begin
                    save_ok <= 1;
                    state <= SAVE_READ;
                end
                SAVE_READ: if (!paused || expired || (bridge_selected && bridge_rd && !send_pop && !repeat_read)) begin
                    save_ok <= 0;
                    save_error <= 1;
                    state <= IDLE;
                end else if (send_pop) begin
                    host_index <= host_index + 1'b1;
                    if (host_index == FILE_WORDS - 1'b1) state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

// Record each event's first occurrence relative to the VMPEG playback start.
module cdi_dvc_trace #(parameter BUFFER_TRACE = 0) (
    input  wire        clk,
    input  wire        reset,
    input  wire        play,
    input  wire [9:0]  events,
    input  wire [159:0] cdic_context,
    input  wire [31:0] driver_pc,
    input  wire        driver_read,
    input  wire [15:0] driver_data,
    input  wire        driver_byte_read,
    input  wire [7:0]  driver_byte,
    input  wire        driver_write,
    input  wire [23:0] driver_address,
    input  wire [15:0] driver_write_data,
    input  wire        driver_control_write,
    input  wire        video_ready,
    input  wire [31:0] driver_d0, driver_d4,
    output reg         armed = 0,
    output reg  [9:0]  seen = 0,
    output reg [159:0] times = 0,
    output reg [159:0] stop_context = 0,
    output wire [9:0]  driver_seen,
    output wire [159:0] driver_values,
    output wire [5:0]  resume_valid,
    output wire [95:0] resume_values,
    output wire [1:0]  timestamp_valid,
    output wire [159:0] timestamp_values
);
    reg [14:0] divider = 0;
    reg [15:0] milliseconds = 0;
    wire first_close = (armed || play) && events[8] && !seen[8] &&
                       cdic_context[159:128] == 32'hace8_0042;

    generate if (BUFFER_TRACE) begin : buffer_trace
        cdi_dvc_buffer_trace buffers (
            .clk, .reset, .pc(driver_pc), .byte_read(driver_byte_read), .byte_data(driver_byte),
            .word_read(driver_read), .read_data(driver_data),
            .control_write(driver_control_write), .word_write(driver_write),
            .address(driver_address), .write_data(driver_write_data),
            .video_ready, .d0(driver_d0), .d4(driver_d4), .resume_valid, .resume_values,
            .timestamp_valid, .timestamp_values,
            .seen(driver_seen), .values(driver_values)
        );
    end else begin : driver_trace
        assign resume_valid = 0;
        assign resume_values = 0;
        assign timestamp_valid = 0;
        assign timestamp_values = 0;
        cdi_dvc_driver_trace driver (
            .clk, .reset, .capture(first_close), .pc(driver_pc),
            .read(driver_read), .data(driver_data), .byte_read(driver_byte_read), .byte_data(driver_byte),
            .write(driver_write), .address(driver_address), .write_data(driver_write_data),
            .seen(driver_seen), .values(driver_values)
        );
    end endgenerate

    always @(posedge clk) begin
        if (reset) begin
            armed <= 0;
            seen <= 0;
            times <= 0;
            stop_context <= 0;
            divider <= 0;
            milliseconds <= 0;
        end else if (armed || play) begin
            armed <= 1;
            if (divider == 15'd29999) begin
                divider <= 0;
                if (milliseconds != 16'hffff)
                    milliseconds <= milliseconds + 1'b1;
            end else begin
                divider <= divider + 1'b1;
            end
            for (integer n = 0; n < 10; n = n + 1) begin
                if (events[n] && !seen[n]) begin
                    seen[n] <= 1;
                    times[n*16 +: 16] <= milliseconds;
                end
            end
            if (events[8] && !seen[8])
                stop_context <= cdic_context;
        end
    end
endmodule

// Instruction addresses in the CD-i 200 ROM (MD5 2969341396aa61e0143dc2351aaa6ef6).
module cdi_dvc_driver_trace (
    input  wire        clk,
    input  wire        reset,
    input  wire        capture,
    input  wire [31:0] pc,
    input  wire        read,
    input  wire [15:0] data,
    input  wire        byte_read,
    input  wire [7:0]  byte_data,
    input  wire        write,
    input  wire [23:0] address,
    input  wire [15:0] write_data,
    output reg  [9:0]  seen = 0,
    output reg  [159:0] values = 0
);
    localparam [31:0] CLOSE_ENTRY = 32'h0042aca8;
    localparam [31:0] CLOSE_STATUS_READ = 32'h0042acfa;
    localparam [31:0] CLOSE_STATUS_END = 32'h0042ad10;
    localparam [31:0] TEST_ENTRY = 32'h0042a4e6;
    localparam [31:0] TEST_STATE_READ = 32'h0042a4ea;
    localparam [31:0] TEST_COUNT_READ = 32'h0042a4f6;
    localparam [31:0] TEST_FINISHED = 32'h0042a528;

    reg [31:0] previous_pc = 0, caller = 0;
    reg [15:0] branch_pc, request_state, request_count;
    reg branch_seen = 0, state_seen = 0, count_seen = 0;
    reg capture_status = 0;
    wire tested_completion = caller == 32'h0042a492 || caller == 32'h0042bf2c;

    // Track the last store to $96(a2), including clears. Match the bus address
    // and value at closure before reporting the store as this request's status.
    reg status_store;
    always @* begin
        case (pc[15:0])
            16'h98be, 16'h9b06, 16'h9c48, 16'h9c64, 16'ha04e, 16'ha0e0,
            16'ha570, 16'ha60c, 16'ha64a, 16'haa46, 16'hac6e, 16'hac9e,
            16'had0c, 16'hb118, 16'hb2ec, 16'hb352, 16'hb3ba, 16'hbe06,
            16'hbe68, 16'hbf52, 16'hc044, 16'hc0f4, 16'hc49e, 16'hc4e4,
            16'hce82, 16'hcf2e, 16'hcfe4, 16'hd140, 16'hd244, 16'hd268,
            16'hd2d0: status_store = pc[31:16] == 16'h0042;
            default: status_store = 0;
        endcase
    end

    reg store_seen = 0, store_has_context = 0;
    reg [23:0] store_address;
    reg [15:0] store_pc, store_value, store_argument, store_detail;
    reg [15:0] buffer_flags_address, dbuf_status, error_branch;
    reg [7:0] buffer_flags, dma_csr, dma_cer;

    always @(posedge clk) begin
        if (reset) begin
            previous_pc <= 0;
            caller <= 0;
            branch_seen <= 0;
            state_seen <= 0;
            count_seen <= 0;
            capture_status <= 0;
            store_seen <= 0;
            store_has_context <= 0;
            seen <= 0;
            values <= 0;
        end else begin
            previous_pc <= pc;
            if (byte_read && pc == 32'h0042a5f4) begin
                buffer_flags <= byte_data;
                buffer_flags_address <= address[15:0];
            end
            if (read && pc == 32'h0042a61c)
                dbuf_status <= data;
            if (byte_read && pc == 32'h0042aa16)
                dma_csr <= byte_data;
            if (byte_read && pc == 32'h0042aa26)
                dma_cer <= byte_data;
            if ((pc == 32'h0042a644 || pc == 32'h0042aa40) && pc != previous_pc)
                error_branch <= previous_pc[15:0];
            if (write && status_store) begin
                store_seen <= 1;
                store_address <= address;
                store_pc <= pc[15:0];
                store_value <= write_data;
                store_has_context <= 1;
                case (pc[15:0])
                    16'ha60c: begin
                        store_argument <= {8'd0, buffer_flags};
                        store_detail <= buffer_flags_address;
                    end
                    16'ha64a: begin
                        store_argument <= dbuf_status;
                        store_detail <= error_branch;
                    end
                    16'haa46: begin
                        store_argument <= {dma_csr, dma_cer};
                        store_detail <= error_branch;
                    end
                    default: store_has_context <= 0;
                endcase
            end
            if (pc == CLOSE_ENTRY && pc != previous_pc)
                caller <= previous_pc;
            if (pc == TEST_ENTRY && pc != previous_pc) begin
                branch_seen <= 0;
                state_seen <= 0;
                count_seen <= 0;
            end
            if (pc == TEST_FINISHED && pc != previous_pc) begin
                branch_pc <= previous_pc[15:0];
                branch_seen <= 1;
            end
            if (read && pc == TEST_STATE_READ) begin
                request_state <= data;
                state_seen <= 1;
            end
            if (read && pc == TEST_COUNT_READ) begin
                // Long-word reads put the low word on the bus second.
                request_count <= data;
                count_seen <= 1;
            end
            if (capture) begin
                values <= {64'd0, request_count, request_state, branch_pc, 16'd0, caller[15:0], caller[31:16]};
                seen <= {4'd0, tested_completion && count_seen, tested_completion && state_seen,
                         tested_completion && branch_seen, 1'b0, {2{caller != 0}}};
                capture_status <= 1;
            end else if (capture_status) begin
                if (read && pc == CLOSE_STATUS_READ) begin
                    values[47:32] <= data;
                    seen[2] <= 1;
                    if (store_seen && store_address == address && store_value == data) begin
                        values[159:96] <= {store_detail, store_argument, store_value, store_pc};
                        seen[9:6] <= {{2{store_has_context}}, 2'b11};
                    end
                    capture_status <= 0;
                end else if (pc == CLOSE_STATUS_END) begin
                    capture_status <= 0;
                end
            end
        end
    end
endmodule

module cdi_dvc_buffer_trace (
    input  wire        clk,
    input  wire        reset,
    input  wire [31:0] pc,
    input  wire        byte_read,
    input  wire [7:0]  byte_data,
    input  wire        word_read,
    input  wire [15:0] read_data,
    input  wire        control_write,
    input  wire        word_write,
    input  wire [23:0] address,
    input  wire [15:0] write_data,
    input  wire        video_ready,
    input  wire [31:0] d0, d4,
    output reg  [9:0]  seen = 0,
    output reg  [159:0] values = 0,
    output wire [5:0]  resume_valid,
    output wire [95:0] resume_values,
    output wire [1:0]  timestamp_valid,
    output wire [159:0] timestamp_values
);
    // Each PCL starts at an even address. Keep the full address tag so two
    // descriptors in different memory regions can never share a history.
    typedef struct packed {
        logic        valid;
        logic [12:0] tag;
        logic        full;
        logic [15:0] filled_at;
        logic [15:0] visits;
    } descriptor_history;

    descriptor_history history [0:1023];
    descriptor_history stored, forwarded, next_history, record, write_record;
    assign record = forward_valid ? forwarded : stored;
    reg [9:0] clear_index = 0;
    reg ready = 0, forward_valid = 0;
    reg [14:0] divider = 0;
    reg [15:0] milliseconds = 0;
    reg selected_valid = 0, fifo_sampled = 0, fifo_blocked = 0;
    reg [23:0] selected_address;
    reg [15:0] fifo_status, ready_reads = 0, busy_reads = 0;
    reg [15:0] busy_start, max_busy = 0;
    reg captured = 0;

    wire fill = control_write && write_data[8] && pc == 32'h0042a56a;
    wire release_buffer = control_write && !write_data[8];
    wire blocked = byte_read && byte_data[0] && pc == 32'h0042a5f4;
    wire status_write = word_write && write_data == 16'h00f4 && pc == 32'h0042a60c;
    wire video_visit = byte_read && pc == 32'h00e53bec;
    wire fifo_read = word_read && pc == 32'h00e5329a && address == 24'he0405e;
    wire [15:0] busy_elapsed = milliseconds - busy_start;
    cdi_dvc_resume_trace resume (
        .clk, .reset, .pc, .address, .word_read, .read_data, .word_write, .write_data,
        .milliseconds, .fifo_read, .fifo_blocked, .video_ready, .d0, .d4,
        .freeze(status_write && seen[0] && !captured),
        .valid(resume_valid), .values(resume_values), .timestamp_valid, .timestamp_values
    );
    wire [9:0] index = address[10:1];
    reg request_fill = 0, request_release = 0, request_blocked = 0, request_visit = 0;
    reg [23:1] request_address;
    reg [15:0] request_time;
    wire tag_matches = record.valid && record.tag == request_address[23:11];
    wire release_tracked = request_release && tag_matches && record.full;
    wire visit_tracked = request_visit && tag_matches && record.full;
    wire write_history = request_fill || release_tracked || visit_tracked;

    always @* begin
        next_history = tag_matches ? record : '0;
        if (request_fill) begin
            next_history.valid = 1;
            next_history.tag = request_address[23:11];
            next_history.full = 1;
            next_history.filled_at = request_time;
            next_history.visits = 0;
        end else if (release_tracked) begin
            next_history.full = 0;
        end else if (visit_tracked && record.visits != 16'hffff) begin
            next_history.visits = record.visits + 1'b1;
        end
    end

    // One synchronous RAM read and a write on the following cycle. Forward
    // the updated descriptor if the next event addresses the same RAM entry.
    wire [9:0] write_index = ready ? request_address[10:1] : clear_index;
    assign write_record = ready ? next_history : '0;
    always @(posedge clk) begin
        if (!ready || write_history)
            history[write_index] <= write_record;
        if (ready && (fill || release_buffer || blocked || video_visit))
            stored <= history[index];
    end

    always @(posedge clk) begin
        if (reset) begin
            ready <= 0;
            clear_index <= 0;
            forward_valid <= 0;
            request_fill <= 0;
            request_release <= 0;
            request_blocked <= 0;
            request_visit <= 0;
            divider <= 0;
            milliseconds <= 0;
            ready_reads <= 0;
            busy_reads <= 0;
            selected_valid <= 0;
            fifo_sampled <= 0;
            fifo_blocked <= 0;
            max_busy <= 0;
            captured <= 0;
            values <= 0;
            seen <= 0;
        end else if (!ready) begin
            clear_index <= clear_index + 1'b1;
            if (&clear_index) ready <= 1;
        end else if (!captured) begin
            if (divider == 15'd29999) begin
                divider <= 0;
                milliseconds <= milliseconds + 1'b1;
            end else begin
                divider <= divider + 1'b1;
            end

            request_fill <= fill;
            request_release <= release_buffer;
            request_blocked <= blocked;
            request_visit <= video_visit;
            if (fill || release_buffer || blocked || video_visit) begin
                request_address <= address[23:1];
                request_time <= milliseconds;
                forward_valid <= write_history && request_address[10:1] == index;
                forwarded <= next_history;
            end

            if (video_visit) begin
                selected_address <= address;
                selected_valid <= 1;
            end
            if (fifo_read) begin
                fifo_status <= read_data;
                fifo_sampled <= 1;
                fifo_blocked <= !read_data[13];
                if (read_data[13]) begin
                    if (ready_reads != 16'hffff) ready_reads <= ready_reads + 1'b1;
                    if (fifo_blocked && busy_elapsed > max_busy) max_busy <= busy_elapsed;
                end else begin
                    if (busy_reads != 16'hffff) busy_reads <= busy_reads + 1'b1;
                    if (!fifo_blocked) busy_start <= milliseconds;
                end
            end

            if (request_blocked) begin
                values[31:0] <= {8'd0, request_address[23:16], request_address[15:1], 1'b0};
                values[47:32] <= request_time - record.filled_at;
                values[95:80] <= record.visits;
                seen[5] <= tag_matches && record.full;
                seen[2:0] <= {tag_matches && record.full, 2'b11};
            end
            if (status_write && seen[0]) begin
                values[79:48] <= {8'd0, selected_address};
                values[143:96] <= {busy_reads, ready_reads, fifo_status};
                values[159:144] <= fifo_blocked && busy_elapsed > max_busy ? busy_elapsed : max_busy;
                seen[9:6] <= {3'b111, fifo_sampled};
                seen[4:3] <= {2{selected_valid}};
                captured <= 1;
            end
        end
    end
endmodule

// Watch the BIOS CD-i 200 video driver after a declined transfer, starting
// when the hardware can accept data again and ending at the next ready read.
module cdi_dvc_resume_trace (
    input wire clk, reset,
    input wire [31:0] pc,
    input wire [23:0] address,
    input wire word_read,
    input wire [15:0] read_data,
    input wire word_write,
    input wire [15:0] write_data,
    input wire [15:0] milliseconds,
    input wire fifo_read, fifo_blocked, video_ready, freeze,
    input wire [31:0] d0, d4,
    output reg [5:0] valid = 0,
    output reg [95:0] values = 0,
    output wire [1:0] timestamp_valid,
    output wire [159:0] timestamp_values
);
    reg active = 0;
    reg [15:0] previous_pc, started, mask, irq, timer_reads, returns, last_return;
    reg mask_seen = 0, irq_seen = 0, return_seen = 0;
    wire status_read = word_read && pc == 32'h00e52e42 && address == 24'he04062;
    reg frozen = 0;
    reg first_seen = 0, last_seen = 0, rejection_seen = 0;
    reg [63:0] first_sample, last_sample, rejection_sample;
    reg [15:0] first_time, last_time;
    wire [15:0] elapsed = milliseconds - started;
    assign timestamp_valid = {2{frozen}} & {last_seen, first_seen};
    assign timestamp_values = {last_time, first_time, last_sample, first_sample};

    always @(posedge clk) begin
        if (reset) begin
            active <= 0;
            previous_pc <= 0;
            mask_seen <= 0;
            irq_seen <= 0;
            return_seen <= 0;
            timer_reads <= 0;
            returns <= 0;
            valid <= 0;
            values <= 0;
            frozen <= 0;
            first_seen <= 0;
            last_seen <= 0;
            rejection_seen <= 0;
        end else if (!frozen) begin
            previous_pc <= pc[15:0];
            if (word_write && address == 24'he04060) begin
                mask <= write_data;
                mask_seen <= 1;
            end
            if (fifo_read && read_data[13]) begin
                active <= 0;
            end else if (!active && fifo_blocked && video_ready) begin
                active <= 1;
                started <= milliseconds;
                irq_seen <= 0;
                return_seen <= 0;
                timer_reads <= 0;
                returns <= 0;
                first_seen <= 0;
                last_seen <= 0;
                rejection_seen <= 0;
            end else if (active) begin
                // D0 already includes the driver's 300-tick adjustment.
                // The subtract into D4 has retired before this branch.
                if (!first_seen && pc == 32'h00e53238) begin
                    first_sample <= {d0, d4};
                    first_time <= elapsed;
                    first_seen <= 1;
                end
                if (pc == 32'h00e53224) rejection_seen <= 0;
                if (pc == 32'h00e53266 && (previous_pc == 16'h3238 || previous_pc == 16'h3242)) begin
                    rejection_sample <= {d0, d4};
                    rejection_seen <= 1;
                end
                if (status_read) begin
                    irq <= read_data;
                    irq_seen <= 1;
                    if (read_data[8] && timer_reads != 16'hffff) timer_reads <= timer_reads + 1'b1;
                end
                if (pc == 32'h00e53312 && previous_pc != 16'h3312) begin
                    last_return <= previous_pc;
                    return_seen <= 1;
                    if (returns != 16'hffff) returns <= returns + 1'b1;
                    if (previous_pc == 16'h327c && rejection_seen) begin
                        last_sample <= rejection_sample;
                        last_time <= elapsed;
                        last_seen <= 1;
                    end
                end
            end
            if (freeze) begin
                valid <= {active, active && return_seen, active, active, active && irq_seen, mask_seen};
                values <= {elapsed, last_return, returns, timer_reads, irq, mask};
                frozen <= 1;
                first_seen <= active && first_seen;
                last_seen <= active && last_seen;
            end
        end
    end
endmodule

module cdi_dvc_worker_profile (
    input wire clk, reset, play, fifo_full, capture,
    input wire [7:0] worker_state,
    input wire worker_read, worker_write,
    input wire bridge_busy, psram_busy,
    input wire [1:0] psram_read, psram_write,
    input wire frame_committed,
    output reg captured = 0,
    output reg [159:0] result = 0
);
    reg play_previous = 0, fifo_full_previous = 0;
    reg [27:0] elapsed, worker_active, worker_read_cycles, worker_write_cycles, bridge_cycles, psram_cycles;
    reg [23:0] psram_reads, psram_writes;
    wire [24:0] next_reads = {1'b0, psram_reads} + {23'b0, psram_read};
    wire [24:0] next_writes = {1'b0, psram_writes} + {23'b0, psram_write};
    reg [15:0] frames;
    reg profile_seen = 0;
    reg [143:0] at_fifo_ready;

    // Time fields are reported in blocks of 4096 MPEG clocks. A single
    // 28-bit limit keeps all percentages on the same measurement interval.
    always @(posedge clk) begin
        play_previous <= play;
        fifo_full_previous <= fifo_full;
        if (reset || (play && !play_previous)) begin
            elapsed <= 0;
            worker_active <= 0;
            worker_read_cycles <= 0;
            worker_write_cycles <= 0;
            bridge_cycles <= 0;
            psram_cycles <= 0;
            psram_reads <= 0;
            psram_writes <= 0;
            frames <= 0;
            profile_seen <= 0;
            captured <= 0;
        end else if (!captured) begin
            if (play && elapsed != 28'hfffffff) begin
                elapsed <= elapsed + 1'b1;
                if (worker_state == 8'd33 || worker_state == 8'd34)
                    worker_active <= worker_active + 1'b1;
                if (worker_read) worker_read_cycles <= worker_read_cycles + 1'b1;
                if (worker_write) worker_write_cycles <= worker_write_cycles + 1'b1;
                if (bridge_busy) bridge_cycles <= bridge_cycles + 1'b1;
                if (psram_busy) psram_cycles <= psram_cycles + 1'b1;
                psram_reads <= next_reads[24] ? 24'hffffff : next_reads[23:0];
                psram_writes <= next_writes[24] ? 24'hffffff : next_writes[23:0];
                if (frame_committed) frames <= frames + 1'b1;
            end
            if (play && fifo_full_previous && !fifo_full) begin
                at_fifo_ready <= {frames, psram_writes[23:8], psram_reads[23:8],
                                  psram_cycles[27:12], bridge_cycles[27:12],
                                  worker_write_cycles[27:12], worker_read_cycles[27:12],
                                  worker_active[27:12], elapsed[27:12]};
                profile_seen <= 1;
            end
            if (capture && profile_seen) begin
                result <= {8'd0, worker_state, at_fifo_ready};
                captured <= 1;
            end
        end
    end
endmodule

module cdi_dvc_read_failure_trace (
    input wire clk, reset, seek, sector_accepted,
    input wire [31:0] seek_lba,
    input wire [15:0] read_command,
    input wire [31:0] sector_time,
    input wire [31:0] pc,
    input wire status_read, status_write,
    input wire [23:0] status_address,
    input wire [15:0] status_in, status_out,
    output reg [9:0] seen = 0,
    output reg [159:0] values = 0
);
    reg pending = 0, sector_seen = 0, writer_seen = 0;
    reg [31:0] start_lba;
    reg [15:0] failure_count = 0, elapsed;
    reg [14:0] divider;
    reg [23:0] writer_address;
    reg [15:0] writer_pc, writer_status;

    wire close = status_read && pc == 32'h0042acfa;
    wire known_writer = pc == 32'h0042a60c || pc == 32'h0042a64a || pc == 32'h0042aa46;
    wire matching_writer = writer_seen && writer_address == status_address && writer_status == status_in;

    always @(posedge clk) begin
        if (reset) begin
            pending <= 0;
            seen <= 0;
            failure_count <= 0;
        end else if (seek) begin
            pending <= read_command == 16'h002a;
            start_lba <= seek_lba;
            sector_seen <= 0;
            writer_seen <= 0;
            divider <= 0;
            elapsed <= 0;
        end else if (pending) begin
            if (divider == 15'd29999) begin
                divider <= 0;
                if (elapsed != 16'hffff) elapsed <= elapsed + 1'b1;
            end else divider <= divider + 1'b1;

            if (sector_accepted) sector_seen <= 1;
            if (status_write && known_writer) begin
                writer_seen <= 1;
                writer_address <= status_address;
                writer_pc <= pc[15:0];
                writer_status <= status_out;
            end
            if (close) begin
                pending <= 0;
                if (status_in != 0) begin
                    // Keep the latest failed request visible across successful reads.
                    failure_count <= failure_count + 1'b1;
                    values <= {32'd0, failure_count + 16'd1, elapsed, sector_time, start_lba, writer_pc, status_in};
                    seen <= {2'b00, 2'b11, {2{sector_seen || sector_accepted}}, 2'b11, matching_writer, 1'b1};
                end
            end
        end
    end
endmodule

module cdi_dvc_trace_screen #(
    parameter BUFFER_TRACE = 0, parameter DECODER_TRACE = 0, parameter RESUME_TRACE = 0,
    parameter TIMESTAMP_TRACE = 0, parameter PROFILE_TRACE = 0, parameter EVENTS_ONLY = 0,
    parameter READ_FAILURE_TRACE = 0, parameter CORRECT_SECTOR_LABELS = 0
) (
    input  wire         clk,
    input  wire         de,
    input  wire         vs,
    input  wire         armed,
    input  wire [9:0]   seen,
    input  wire [159:0] times,
    input  wire [159:0] stop_context,
    input  wire [9:0]   driver_seen,
    input  wire [159:0] driver_values,
    input  wire         decoder_valid,
    input  wire [95:0]  decoder_sample,
    input  wire [5:0]   resume_valid,
    input  wire [95:0]  resume_values,
    input  wire [1:0]   timestamp_valid,
    input  wire [159:0] timestamp_values,
    input  wire         profile_valid,
    input  wire [159:0] profile_values,
    output wire         overlay,
    output wire [23:0]  overlay_rgb
);
    reg [10:0] x_tick = 0;
    reg [8:0] y = 0;
    reg previous_de = 0;
    always @(posedge clk) begin
        previous_de <= de;
        if (de) x_tick <= x_tick + 1'b1;
        else x_tick <= 0;
        if (vs) y <= 0;
        else if (!de && previous_de) y <= y + 1'b1;
    end

    // Four 30 MHz clocks make one output pixel.
    wire [8:0] x = x_tick[10:2];
    wire [3:0] column = x[6:3];
    wire [3:0] row = y[7:4];
    wire [1:0] dot_x = x[2:1];
    wire [2:0] dot_y = y[3:1];
    wire [4:0] field = {EVENTS_ONLY ? 4'd0 : row, column[3]};
    wire [2:0] position = column[2:0];
    assign overlay = de && x < 128 && y < (READ_FAILURE_TRACE ? 64 : EVENTS_ONLY ? 16 : 240);

    function automatic [14:0] glyph(input [7:0] ch);
        case (ch)
            "0": glyph = 15'b111_101_101_101_111;
            "1": glyph = 15'b010_110_010_010_111;
            "2": glyph = 15'b111_001_111_100_111;
            "3": glyph = 15'b111_001_111_001_111;
            "4": glyph = 15'b101_101_111_001_001;
            "5": glyph = 15'b111_100_111_001_111;
            "6": glyph = 15'b111_100_111_101_111;
            "7": glyph = 15'b111_001_010_010_010;
            "8": glyph = 15'b111_101_111_101_111;
            "9": glyph = 15'b111_101_111_001_111;
            "A": glyph = 15'b010_101_111_101_101;
            "B": glyph = 15'b110_101_110_101_110;
            "C": glyph = 15'b111_100_100_100_111;
            "D": glyph = 15'b110_101_101_101_110;
            "E": glyph = 15'b111_100_110_100_111;
            "F": glyph = 15'b111_100_110_100_100;
            "I": glyph = 15'b111_010_010_010_111;
            "H": glyph = 15'b101_101_111_101_101;
            "L": glyph = 15'b100_100_100_100_111;
            "K": glyph = 15'b101_101_110_101_101;
            "M": glyph = 15'b101_111_111_101_101;
            "N": glyph = 15'b101_111_111_111_101;
            "O": glyph = 15'b010_101_101_101_010;
            "P": glyph = 15'b110_101_110_100_100;
            "Q": glyph = 15'b111_101_101_111_001;
            "R": glyph = 15'b110_101_110_101_101;
            "S": glyph = 15'b111_100_111_001_111;
            "T": glyph = 15'b111_010_010_010_010;
            "U": glyph = 15'b101_101_101_101_111;
            "V": glyph = 15'b101_101_101_101_010;
            "W": glyph = 15'b101_101_111_111_101;
            "Y": glyph = 15'b101_101_010_010_010;
            "-": glyph = 15'b000_000_111_000_000;
            "G": glyph = 15'b111_100_101_101_111;
            "X": glyph = 15'b101_101_010_101_101;
            default: glyph = 0;
        endcase
    endfunction

    reg [23:0] label_text;
    reg [15:0] value;
    reg [3:0] nibble;
    reg [7:0] character;
    reg [14:0] pixels;
    wire [159:0] cdic_values = TIMESTAMP_TRACE ? {timestamp_values[95:0], stop_context[63:0]} :
                              RESUME_TRACE ? {resume_values, stop_context[63:0]} :
                              DECODER_TRACE ? {decoder_sample, stop_context[63:0]} : stop_context;
    wire cdic_detail_valid = seen[8] && (!DECODER_TRACE || decoder_valid);
    wire [159:0] visible_driver = PROFILE_TRACE ? profile_values : TIMESTAMP_TRACE ?
        {driver_values[159:96], resume_values[95:64], timestamp_values[159:96]} : driver_values;
    wire [9:0] visible_driver_valid = PROFILE_TRACE ? {10{profile_valid}} : TIMESTAMP_TRACE ?
        {driver_seen[9:6], resume_valid[5:4], timestamp_valid, {2{timestamp_valid[1]}}} : driver_seen;
    wire [5:0] detail_valid = TIMESTAMP_TRACE ? {{2{timestamp_valid[1]}}, {4{timestamp_valid[0]}}} :
                              RESUME_TRACE ? resume_valid : {6{cdic_detail_valid}};
    wire [479:0] values = READ_FAILURE_TRACE ? {320'b0, driver_values} :
                          EVENTS_ONLY ? {448'b0, times[8*16 +: 16], times[4*16 +: 16]} :
                                        {visible_driver, cdic_values, times};
    wire [29:0] valid = READ_FAILURE_TRACE ? {20'b0, driver_seen} :
                         EVENTS_ONLY ? {28'b0, seen[8], seen[4]} :
                                     {visible_driver_valid, detail_valid, {4{seen[8]}}, seen};
    always @* begin
        if (READ_FAILURE_TRACE) begin
            case (field)
                0: label_text = "STA";
                1: label_text = "WRP";
                2: label_text = "LBL";
                3: label_text = "LBH";
                4: label_text = CORRECT_SECTOR_LABELS ? "SMS" : "SFM";
                5: label_text = CORRECT_SECTOR_LABELS ? "SFM" : "SMS";
                6: label_text = "ELP";
                7: label_text = "CNT";
                default: label_text = "   ";
            endcase
        end else case (field)
            0: label_text = EVENTS_ONLY ? "VID" : "PIC";
            1: label_text = EVENTS_ONLY ? "STP" : "MIS";
            2: label_text = "ERR";
            3: label_text = "AUD";
            4: label_text = "VID";
            5: label_text = "ISO";
            6: label_text = "SEQ";
            7: label_text = "EOD";
            8: label_text = "STP";
            9: label_text = "OFF";
            10: label_text = "WHY";
            11: label_text = "CMD";
            12: label_text = "DBF";
            13: label_text = "RUN";
            14: label_text = TIMESTAMP_TRACE ? "FDL" : RESUME_TRACE ? "MSK" : DECODER_TRACE ? "RDL" : "TMS";
            15: label_text = TIMESTAMP_TRACE ? "FDH" : RESUME_TRACE ? "IRQ" : DECODER_TRACE ? "RDH" : "TFR";
            16: label_text = TIMESTAMP_TRACE ? "FSL" : RESUME_TRACE ? "TIM" : DECODER_TRACE ? "WRL" : "SMS";
            17: label_text = TIMESTAMP_TRACE ? "FSH" : RESUME_TRACE ? "RTN" : DECODER_TRACE ? "WRH" : "SFM";
            18: label_text = TIMESTAMP_TRACE ? "LDL" : RESUME_TRACE ? "LST" : DECODER_TRACE ? "DPC" : "PCH";
            19: label_text = TIMESTAMP_TRACE ? "LDH" : RESUME_TRACE ? "GAP" : DECODER_TRACE ? "DST" : "PCL";
            20: label_text = PROFILE_TRACE ? "ELP" : TIMESTAMP_TRACE ? "LSL" : BUFFER_TRACE ? "ADR" : "CLH";
            21: label_text = PROFILE_TRACE ? "WAC" : TIMESTAMP_TRACE ? "LSH" : BUFFER_TRACE ? "BN " : "CLL";
            22: label_text = PROFILE_TRACE ? "WMR" : TIMESTAMP_TRACE ? "FTM" : BUFFER_TRACE ? "FUL" : "STA";
            23: label_text = PROFILE_TRACE ? "WMW" : TIMESTAMP_TRACE ? "LTM" : BUFFER_TRACE ? "SEL" : "END";
            24: label_text = PROFILE_TRACE ? "MBY" : TIMESTAMP_TRACE ? "LST" : BUFFER_TRACE ? "SB " : "INI";
            25: label_text = PROFILE_TRACE ? "PBY" : TIMESTAMP_TRACE ? "GAP" : BUFFER_TRACE ? "VIS" : "CNT";
            26: label_text = PROFILE_TRACE ? "PRD" : BUFFER_TRACE ? "REG" : "WRP";
            27: label_text = PROFILE_TRACE ? "PWR" : BUFFER_TRACE ? "RDY" : "WRV";
            28: label_text = PROFILE_TRACE ? "FRM" : BUFFER_TRACE ? "BSY" : "ARG";
            29: label_text = PROFILE_TRACE ? "WST" : BUFFER_TRACE ? "BMS" : "AUX";
            default: label_text = "   ";
        endcase
        value = values[field*16 +: 16];
        nibble = 0;
        character = " ";
        if (position < 3) begin
            character = label_text[23 - 8*position -: 8];
        end else if (position >= 4) begin
            nibble = value[15 - 4*(position-4) -: 4];
            character = !valid[field] ? "-" :
                        (nibble < 10 ? 8'h30 + {4'b0, nibble} : 8'h37 + {4'b0, nibble});
        end
        pixels = glyph(character);
    end

    wire lit = dot_x < 3 && dot_y < 5 && pixels[14 - (3*dot_y + dot_x)];
    assign overlay_rgb = lit ? (armed ? 24'hf0f4ff : 24'hffbf60) : 24'h152035;
endmodule

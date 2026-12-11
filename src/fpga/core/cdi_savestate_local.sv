// Pack the native ports into the local part of the state file. Each native
// port returns its data on clk and is allowed a cycle after a ready address.
module cdi_savestate_local (
    input  wire        clk,
    input  wire        reset,
    input  wire        start,
    input  wire        restore,
    output reg         done = 0,

    output wire        native_hold,
    output wire        native_write,
    output wire [2:0]  native_block,
    output wire [13:0] native_addr,
    output reg  [31:0] native_data_in,
    input  wire [31:0] native_data_out,
    input  wire        native_ready,
    input  wire [43:0] phase,

    output wire        capture_valid,
    output wire [31:0] capture_data,
    input  wire        capture_ready,
    input  wire        restore_valid,
    input  wire [31:0] restore_data,
    output wire        restore_ready
);
    import cdi_savestate_format::*;

    typedef enum logic [2:0] {IDLE, CAPTURE_WAIT, CAPTURE_NATIVE, CAPTURE_BYTES,
                              RESTORE_BYTES, RESTORE_NATIVE, DRAIN} local_state_t;
    local_state_t state = IDLE;
    section_id_t id;
    section_t descriptor;
    assign descriptor = section(id);
    reg restoring;
    reg [13:0] element;
    reg [1:0] element_byte, file_byte;
    reg [31:0] file_word;
    reg file_full;

    wire reserved_section = id == DISPLAY_RESERVED;
    wire phase_section = id == CDIC_PHASE;
    wire encoded_section = reserved_section || phase_section;
    wire last_element_byte = {1'b0, element_byte} == descriptor.bytes - 1'b1;
    wire [31:0] capture_element = reserved_section ? 32'd0 :
        phase_section ? (element[0] ? phase[31:0] : {20'd0, phase[43:32]}) : native_data_out;
    assign native_block = descriptor.block_id;
    assign native_addr = descriptor.first_addr + element;
    assign native_hold = state != IDLE && state != DRAIN && !encoded_section && !reset;
    assign native_write = state == RESTORE_NATIVE && native_hold && native_ready;
    assign capture_valid = !restoring && file_full && state != IDLE && !reset;
    assign capture_data = file_word;
    assign restore_ready = state == RESTORE_BYTES && !file_full && !reset;

    task automatic advance_element(input local_state_t next_state);
        element_byte <= 0;
        state <= next_state;
        if (element == descriptor.elements - 1'b1) begin
            element <= 0;
            if (id == POINTER_REGS) state <= DRAIN;
            else id <= section_id_t'(id + 5'd1);
        end else element <= element + 1'b1;
    endtask

    always @(posedge clk) begin
        done <= 0;
        if (reset) begin
            state <= IDLE;
            file_full <= 0;
        end else begin
            if (capture_valid && capture_ready) file_full <= 0;
            if (restore_valid && restore_ready) begin
                file_word <= restore_data;
                file_full <= 1;
            end

            case (state)
                IDLE: if (start) begin
                    id <= CDIC_RAM;
                    element <= 0;
                    element_byte <= 0;
                    file_byte <= 0;
                    file_full <= 0;
                    restoring <= restore;
                    native_data_in <= 0;
                    state <= restore ? RESTORE_BYTES : CAPTURE_WAIT;
                end
                CAPTURE_WAIT: if (encoded_section || native_ready) state <= CAPTURE_NATIVE;
                CAPTURE_NATIVE: if (encoded_section || native_ready) begin
                    case (descriptor.bytes)
                        1: native_data_in <= {capture_element[7:0], 24'd0};
                        2: native_data_in <= {capture_element[15:0], 16'd0};
                        3: native_data_in <= {capture_element[23:0], 8'd0};
                        default: native_data_in <= capture_element;
                    endcase
                    state <= CAPTURE_BYTES;
                end else state <= CAPTURE_WAIT;
                CAPTURE_BYTES: if (!file_full) begin
                    file_word <= {file_word[23:0], native_data_in[31:24]};
                    file_byte <= file_byte + 1'b1;
                    if (file_byte == 3) file_full <= 1;
                    native_data_in <= {native_data_in[23:0], 8'd0};
                    if (last_element_byte) advance_element(CAPTURE_WAIT);
                    else element_byte <= element_byte + 1'b1;
                end
                RESTORE_BYTES: if (file_full) begin
                    native_data_in <= {native_data_in[23:0], file_word[31:24]};
                    file_word <= {file_word[23:0], 8'd0};
                    file_byte <= file_byte + 1'b1;
                    if (file_byte == 3) file_full <= 0;
                    if (last_element_byte) state <= RESTORE_NATIVE;
                    else element_byte <= element_byte + 1'b1;
                end
                RESTORE_NATIVE: if (encoded_section || native_ready) begin
                    native_data_in <= 0;
                    advance_element(RESTORE_BYTES);
                end
                DRAIN: if (!file_full) begin
                    state <= IDLE;
                    done <= 1;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

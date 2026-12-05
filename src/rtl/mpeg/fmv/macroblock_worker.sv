module macroblock_worker (
    input clk_mpeg,
    input reset_dsp_enabled_clk_mpeg,

    input dmem_cmd_valid_1,
    input dmem_cmd_ready_1,
    input [31:0] dmem_cmd_payload_address_1,
    input [31:0] dmem_cmd_payload_data_1,
    input [3:0] dmem_cmd_payload_mask_1,
    input dmem_cmd_payload_write_1,

    output [31:0] shared12_out_1,
    output wire [7:0] trace_worker_state,
    output wire trace_worker_read, trace_worker_write,

    ddr_if.to_host ddrif,
    ddr_if.to_host motion_ddr
);
    parameter bit [3:0] unit_index = 0;

    wire [31:0] memory_out_i2;
    wire [31:0] memory_out_d2;

    wire [31:0] shared12_out_2;
    bit  [31:0] soft_state2  /*verilator public_flat_rd*/ = 0;
    wire idct_busy, idct_write;
    wire [10:0] idct_address;
    wire [31:0] idct_data;
    wire motion_busy, reconstruct_busy;
    wire [10:0] coefficient_address;
    wire command_write = !reset_dsp_enabled_clk_mpeg && dmem_cmd_valid_2 &&
                         dmem_cmd_ready_2 && dmem_cmd_payload_write_2;

    cdi_dvc_reconstruct reconstruct (
        .clk(clk_mpeg), .reset(reset_dsp_enabled_clk_mpeg),
        .load_destination(command_write && dmem_cmd_payload_address_2 == 32'h10001160),
        .start(command_write && dmem_cmd_payload_address_2 == 32'h10001164),
        .command_data(dmem_cmd_payload_data_2), .busy(reconstruct_busy),
        .coefficient_address, .coefficient_data(shared12_out_2), .memory(ddrif)
    );

    cdi_dvc_motion motion (
        .clk(clk_mpeg), .reset(reset_dsp_enabled_clk_mpeg),
        .load_source(command_write && dmem_cmd_payload_address_2 == 32'h10001150),
        .load_destination(command_write && dmem_cmd_payload_address_2 == 32'h10001154),
        .start(command_write && dmem_cmd_payload_address_2 == 32'h10001158), .command_data(dmem_cmd_payload_data_2),
        .busy(motion_busy), .memory(motion_ddr)
    );

    cdi_dvc_idct idct (
        .clk(clk_mpeg), .reset(reset_dsp_enabled_clk_mpeg),
        .start(command_write && dmem_cmd_payload_address_2 == 32'h10001140),
        .base_address(dmem_cmd_payload_data_2[12:2]),
        .busy(idct_busy), .address(idct_address),
        .read_data(shared12_out_2), .write(idct_write), .write_data(idct_data)
    );

    worker_firmware_memory core2mem (
        .clk(clk_mpeg),
        .addr2(imem_cmd_payload_address_2[11:2]),
        .data_out2(memory_out_i2),
        .be2(0),
        .we2(0),
        .data_in2(0),
        .addr1(dmem_cmd_payload_address_2[11:2]),
        .data_in1(dmem_cmd_payload_data_2),
        .we1(dmem_cmd_payload_address_2[31:28] == 0 && dmem_cmd_valid_2 && dmem_cmd_ready_2 && 
                dmem_cmd_payload_write_2 && !reset_dsp_enabled_clk_mpeg),
        .be1(dmem_cmd_payload_mask_2),
        .data_out1(memory_out_d2)
    );

    dualport_shared_ram shared12 (
        .clk(clk_mpeg),
        .addr2(idct_busy ? idct_address : reconstruct_busy ? coefficient_address : dmem_cmd_payload_address_2[12:2]),
        .data_out2(shared12_out_2),
        .be2(idct_busy ? 4'hf : dmem_cmd_payload_mask_2),
        .we2(idct_busy ? idct_write && !reset_dsp_enabled_clk_mpeg :
             dmem_cmd_payload_address_2[31:28]==4 && dmem_cmd_valid_2 && dmem_cmd_ready_2 && dmem_cmd_payload_write_2),
        .data_in2(idct_busy ? idct_data : dmem_cmd_payload_data_2),
        .addr1(dmem_cmd_payload_address_1[12:2]),
        .data_in1(dmem_cmd_payload_data_1),
        .we1(dmem_cmd_payload_address_1[31:28]==4 && dmem_cmd_payload_address_1[27:24] == unit_index && dmem_cmd_valid_1 && dmem_cmd_ready_1 && dmem_cmd_payload_write_1),
        .be1(dmem_cmd_payload_mask_1),
        .data_out1(shared12_out_1)
    );

    // Core 2 signals
    wire        imem_cmd_valid_2;
    bit         imem_cmd_ready_2;
    wire [ 0:0] imem_cmd_payload_id_2;
    wire [31:0] imem_cmd_payload_address_2;
    bit         imem_rsp_valid_2;
    bit  [ 0:0] imem_rsp_payload_id_2;
    bit         imem_rsp_payload_error_2;
    bit  [31:0] imem_rsp_payload_word_2;
    wire        dmem_cmd_valid_2;
    bit         dmem_cmd_ready_2;
    wire [ 0:0] dmem_cmd_payload_id_2;
    wire        dmem_cmd_payload_write_2;
    wire [31:0] dmem_cmd_payload_address_2;
    wire [31:0] dmem_cmd_payload_data_2;
    wire [ 1:0] dmem_cmd_payload_size_2;
    wire [ 3:0] dmem_cmd_payload_mask_2;
    wire        dmem_cmd_payload_io_2;
    wire        dmem_cmd_payload_fromHart_2;
    wire [15:0] dmem_cmd_payload_uopId_2;
    bit         dmem_rsp_valid_2;
    bit  [ 0:0] dmem_rsp_payload_id_2;
    bit         dmem_rsp_payload_error_2;
    bit  [31:0] dmem_rsp_payload_data_2;

    /*verilator tracing_off*/
    VexiiRiscv #(.ENABLE_DIVIDE(0)) vexii2 (
        .PrivilegedPlugin_logic_rdtime(0),
        .PrivilegedPlugin_logic_harts_0_int_m_timer(0),
        .PrivilegedPlugin_logic_harts_0_int_m_software(0),
        .PrivilegedPlugin_logic_harts_0_int_m_external(0),
        .FetchCachelessPlugin_logic_bus_cmd_valid(imem_cmd_valid_2),
        .FetchCachelessPlugin_logic_bus_cmd_ready(imem_cmd_ready_2),
        .FetchCachelessPlugin_logic_bus_cmd_payload_id(imem_cmd_payload_id_2),
        .FetchCachelessPlugin_logic_bus_cmd_payload_address(imem_cmd_payload_address_2),
        .FetchCachelessPlugin_logic_bus_rsp_valid(imem_rsp_valid_2),
        .FetchCachelessPlugin_logic_bus_rsp_payload_id(imem_rsp_payload_id_2),
        .FetchCachelessPlugin_logic_bus_rsp_payload_error(imem_rsp_payload_error_2),
        .FetchCachelessPlugin_logic_bus_rsp_payload_word(imem_rsp_payload_word_2),
        .LsuCachelessPlugin_logic_bus_cmd_valid(dmem_cmd_valid_2),
        .LsuCachelessPlugin_logic_bus_cmd_ready(dmem_cmd_ready_2),
        .LsuCachelessPlugin_logic_bus_cmd_payload_id(dmem_cmd_payload_id_2),
        .LsuCachelessPlugin_logic_bus_cmd_payload_write(dmem_cmd_payload_write_2),
        .LsuCachelessPlugin_logic_bus_cmd_payload_address(dmem_cmd_payload_address_2),
        .LsuCachelessPlugin_logic_bus_cmd_payload_data(dmem_cmd_payload_data_2),
        .LsuCachelessPlugin_logic_bus_cmd_payload_size(dmem_cmd_payload_size_2),
        .LsuCachelessPlugin_logic_bus_cmd_payload_mask(dmem_cmd_payload_mask_2),
        .LsuCachelessPlugin_logic_bus_cmd_payload_io(dmem_cmd_payload_io_2),
        .LsuCachelessPlugin_logic_bus_cmd_payload_fromHart(dmem_cmd_payload_fromHart_2),
        .LsuCachelessPlugin_logic_bus_cmd_payload_uopId(dmem_cmd_payload_uopId_2),
        .LsuCachelessPlugin_logic_bus_rsp_valid(dmem_rsp_valid_2),
        .LsuCachelessPlugin_logic_bus_rsp_payload_id(dmem_rsp_payload_id_2),
        .LsuCachelessPlugin_logic_bus_rsp_payload_error(dmem_rsp_payload_error_2),
        .LsuCachelessPlugin_logic_bus_rsp_payload_data(dmem_rsp_payload_data_2),
        .clk(clk_mpeg),
        .reset(reset_dsp_enabled_clk_mpeg)
    );
    /*verilator tracing_on*/

    assign trace_worker_state = soft_state2[7:0];
    assign trace_worker_read = (ddrif.acquire && !ddrif.write) ||
                               (motion_ddr.acquire && !motion_ddr.write);
    assign trace_worker_write = ddrif.write || motion_ddr.write;

    // Hold the worker's MMIO wait read until the hardware operation finishes.
    assign dmem_cmd_ready_2 = !idct_busy && !motion_busy && !reconstruct_busy;
    assign imem_cmd_ready_2 = 1;
    assign imem_rsp_payload_word_2 = memory_out_i2;
    assign imem_rsp_payload_error_2 = 0;

    reg [3:0] response_region;
    always_comb begin
        case (response_region)
            4'd4: dmem_rsp_payload_data_2 = shared12_out_2;
            4'd1: dmem_rsp_payload_data_2 = 32'h00004218;
            default: dmem_rsp_payload_data_2 = memory_out_d2;
        endcase
    end

    always_ff @(posedge clk_mpeg) begin
        imem_rsp_valid_2 <= imem_cmd_valid_2 && imem_cmd_ready_2;
        if (imem_cmd_valid_2 && imem_cmd_ready_2)
            imem_rsp_payload_id_2 <= imem_cmd_payload_id_2;

        dmem_rsp_valid_2 <= dmem_cmd_valid_2 && dmem_cmd_ready_2;
        if (dmem_cmd_valid_2 && dmem_cmd_ready_2) begin
            response_region <= dmem_cmd_payload_address_2[31:28];
            dmem_rsp_payload_id_2 <= dmem_cmd_payload_id_2;
            dmem_rsp_payload_error_2 <= dmem_cmd_payload_address_2[31:28] == 4'd5;
        end

        if (command_write && dmem_cmd_payload_address_2 == 32'h1000000c) begin
            $display("Worker Core %d stopped at %x with code %x", unit_index,
                     imem_cmd_payload_address_2, dmem_cmd_payload_data_2);
            $finish();
        end
        if (command_write && dmem_cmd_payload_address_2 == 32'h10000030)
            soft_state2 <= dmem_cmd_payload_data_2;
    end
endmodule

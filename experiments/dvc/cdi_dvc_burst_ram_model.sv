`timescale 1ns/1ps

// Behavioral model of one PSRAM die for the burst-controller benches.
module cdi_dvc_burst_ram_model #(
    parameter ADDRESS_BITS = 22,
    parameter WAIT_CLOCKS = 3
) (
    input wire clk,
    input wire ram_clk, adv_n, ce_n, cre, oe_n, we_n,
    input wire [1:0] byte_n,
    input wire [21:16] ram_a,
    inout wire [15:0] dq,
    output wire ram_wait
);
    reg [15:0] memory [1 << ADDRESS_BITS];
    reg configured = 0;
    reg write_pending = 0, config_write = 0;
    reg [21:0] write_addr;
    reg [15:0] write_data;
    reg [1:0] write_mask;

    always @(posedge clk) begin
        if (!ce_n && !we_n) begin
            if (!adv_n) begin
                write_addr <= {ram_a, dq};
                config_write <= cre;
                write_mask <= ~byte_n;
            end
            write_data <= dq;
            write_pending <= 1;
        end else if (write_pending) begin
            write_pending <= 0;
            if (config_write) begin
                if (write_addr[19:18] != 2'b10 || write_data != 16'h1c1f)
                    $fatal(1, "unexpected PSRAM configuration %h %h", write_addr, write_data);
                configured <= 1;
            end else begin
                if (write_mask[0]) memory[write_addr[ADDRESS_BITS-1:0]][7:0] <= write_data[7:0];
                if (write_mask[1]) memory[write_addr[ADDRESS_BITS-1:0]][15:8] <= write_data[15:8];
            end
        end
    end

    reg [21:0] read_addr;
    reg [15:0] read_value;
    reg valid = 0, row_wait_seen = 0;
    integer latency_left = 0;
    always @(posedge ram_clk) begin
        if (!ce_n) begin
            if (!adv_n) begin
                if (!configured || !we_n || cre) $fatal(1, "invalid burst start");
                read_addr <= {ram_a, dq};
                latency_left <= WAIT_CLOCKS - 1;
                valid <= 0;
                row_wait_seen <= 0;
            end else if (latency_left != 0) begin
                latency_left <= latency_left - 1;
                valid <= 0;
            end else if (!row_wait_seen && read_addr[8:0] == 0) begin
                row_wait_seen <= 1;
                valid <= 0;
            end else begin
                valid <= 1;
                read_value <= memory[read_addr[ADDRESS_BITS-1:0]];
                read_addr <= read_addr + 1'b1;
                row_wait_seen <= 0;
            end
        end
    end

    assign ram_wait = ce_n || oe_n || !valid;
    assign dq = ram_wait || !we_n ? 16'hzzzz : read_value;
endmodule

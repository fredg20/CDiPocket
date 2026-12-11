`timescale 1 ns / 1 ns

module audiofifo (
    input clk,
    input enable,
    input reset,
    input snapshot_access,
    input snapshot_write,
    input [6:0] snapshot_addr,
    input [31:0] snapshot_data_in,
    output logic [31:0] snapshot_data_out,
    audiostream.sink in,
    audiostream.source out,
    output nearly_full,
    output nearly_empty
);

    bit signed [15:0] mem[64];
    bit [5:0] read_index_d;
    bit [5:0] read_index_q;
    bit [5:0] write_index;
    bit [6:0] count;

    // The memory introduces one cycle delay. This is an issue
    // when the FIFO is empty. We want to avoid using the memory readout
    // when reading from a value that is just written
    bit indizes_equal_during_write_d;
    bit indizes_equal_during_write_q;

    wire snapshot_ram = snapshot_access && !snapshot_addr[6];
    wire [5:0] ram_write_addr = snapshot_ram ? snapshot_addr[5:0] : write_index;
    wire [5:0] ram_read_addr = snapshot_ram ? snapshot_addr[5:0] : read_index_d;
    wire [15:0] ram_write_data = snapshot_ram ? snapshot_data_in[15:0] : in.sample;
    wire ram_write = snapshot_ram ? snapshot_write : enable && !reset && in.write && in.strobe;
    bit signed [15:0] ram_sample, parked_sample;
    bit sample_parked;

    // The existing RAM read port also reads the snapshot. Preserve the sample
    // already presented to the player until the first resumed read completes.
    assign out.sample = sample_parked ? parked_sample : ram_sample;
    always_ff @(posedge clk) begin
        if (ram_write) mem[ram_write_addr] <= ram_write_data;
        if (snapshot_ram || (enable && !reset)) ram_sample <= mem[ram_read_addr];
    end
    always_ff @(posedge clk) begin
        if (enable) sample_parked <= 0;
        else if (snapshot_access) begin
            if (!sample_parked) parked_sample <= ram_sample;
            if (snapshot_write && snapshot_addr == 7'd65) parked_sample <= snapshot_data_in[15:0];
            sample_parked <= 1;
        end
    end

    always_comb begin
        snapshot_data_out = 0;
        if (snapshot_ram) snapshot_data_out = {16'd0, ram_sample};
        else case (snapshot_addr)
            64: snapshot_data_out = {12'd0, indizes_equal_during_write_q, count, read_index_q, write_index};
            65: snapshot_data_out = {16'd0, out.sample};
            default: ;
        endcase
    end

    assign out.write = count != 0 && !reset && !indizes_equal_during_write_q;
    assign in.strobe = count < 60 && !reset && in.write;

    // Always a minimum of 28 XA samples per block
    // We go for 48 just to be safe
    assign nearly_full = count >= 48;
    assign nearly_empty = count <= 3;

    always_comb begin
        read_index_d = read_index_q;
        if (out.strobe && out.write) begin
            read_index_d = read_index_q + 1;
        end

        indizes_equal_during_write_d = write_index == read_index_d && in.write;
    end

    always_ff @(posedge clk) if (enable) begin
        if (in.strobe && !out.strobe) count <= count + 1;
        if (!in.strobe && out.strobe && count != 0) count <= count - 1;

        if (reset) begin
            write_index <= 0;
            read_index_q <= 0;
            count <= 0;
        end else begin
            if (in.write && in.strobe) begin
                write_index <= write_index + 1;
            end

            read_index_q <= read_index_d;
            indizes_equal_during_write_q <= indizes_equal_during_write_d;
        end
    end else if (snapshot_access && snapshot_write && snapshot_addr == 7'd64) begin
        {indizes_equal_during_write_q, count, read_index_q, write_index} <= snapshot_data_in[19:0];
    end
endmodule

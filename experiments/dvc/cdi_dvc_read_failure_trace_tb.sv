module cdi_dvc_read_failure_trace_tb;
    reg clk = 0;
    always #5 clk = !clk;

    reg reset = 1, seek = 0, sector_accepted = 0, status_read = 0, status_write = 0;
    reg [31:0] seek_lba = 0, sector_time = 0, pc = 0;
    reg [15:0] read_command = 0, status_in = 0, status_out = 0;
    reg [23:0] status_address = 0;
    wire [9:0] seen;
    wire [159:0] values;

    cdi_dvc_read_failure_trace dut (.*);

    task automatic start_read(input [31:0] lba, input [15:0] command = 16'h002a);
        seek = 1;
        seek_lba = lba;
        read_command = command;
        @(negedge clk);
        seek = 0;
    endtask

    task automatic sector(input [31:0] header);
        sector_time = header;
        sector_accepted = 1;
        @(negedge clk);
        sector_accepted = 0;
    endtask

    task automatic write_status(input [31:0] writer, input [23:0] address, input [15:0] status);
        pc = writer;
        status_address = address;
        status_out = status;
        status_write = 1;
        @(negedge clk);
        status_write = 0;
    endtask

    task automatic close_read(input [23:0] address, input [15:0] status);
        pc = 32'h0042acfa;
        status_address = address;
        status_in = status;
        status_read = 1;
        @(negedge clk);
        status_read = 0;
    endtask

    initial begin
        @(negedge clk);
        reset = 0;
        start_read(32'h00001b00);
        sector(32'h01356864);
        close_read(24'h000100, 0);
        assert (seen == 0) else $fatal(1, "Normal intro close appeared as an error");

        start_read(32'h00023456);
        sector(32'h32405264);
        sector(32'h32405364);
        repeat (30000) @(negedge clk);
        write_status(32'h0042a60c, 24'h000100, 16'h00f4);
        close_read(24'h000100, 16'h00f4);
        assert (seen == 10'h0ff && values[127:0] == 128'h000100013240536400023456a60c00f4)
            else $fatal(1, "First failure snapshot is wrong");

        start_read(32'h00034567);
        sector(32'h44561364);
        close_read(24'h000100, 0);
        start_read(32'h00045678, 16'h0029);
        close_read(24'h000100, 16'h00f4);
        assert (values[127:0] == 128'h000100013240536400023456a60c00f4)
            else $fatal(1, "An unrelated read replaced the failure");

        start_read(32'h00056789);
        write_status(32'h0042aa46, 24'h000102, 16'h00f4);
        close_read(24'h000100, 16'h00f4);
        assert (seen == 10'h0cd && values[127:96] == 32'h00020000 &&
                values[63:32] == 32'h00056789 && values[15:0] == 16'h00f4)
            else $fatal(1, "Later failure reused a stale sector or writer");

        reset = 1;
        @(negedge clk);
        assert (seen == 0) else $fatal(1, "Reset left a failure visible");
        $display("Mode 2 read failure trace passed");
        $finish;
    end
endmodule

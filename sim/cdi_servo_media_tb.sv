`timescale 1ns/1ps
`include "bus.svh"

module cdi_servo_media_tb;
    bit clk = 0;
    always #5 clk = !clk;

    bit reset = 1, audio_cd_in_tray = 0;
    wire enable = 1'b1;
    bit cd_img_mounted = 0, cd_img_mount = 0;
    wire quirk_force_mode_fault, tray_is_closed;
    parallel_spi spi();
    servo_hle servo (.snapshot_write(1'b0), .snapshot_data_in(32'd0), .snapshot_data_out(), .*);

    task automatic transfer(input [7:0] out_byte, input [7:0] expected);
        @(negedge clk);
        spi.mosi = out_byte;
        spi.write = 1;
        @(posedge clk);
        if (spi.miso !== expected)
            $fatal(1, "SPI %02h returned %02h, expected %02h", out_byte, spi.miso, expected);
        @(negedge clk);
        spi.write = 0;
    endtask

    task automatic status(input [7:0] disc, input [7:0] tray);
        transfer(8'haa, 8'h03);
        transfer(8'haa, 8'hb0);
        transfer(8'haa, 8'h00);
        transfer(8'haa, disc);
        transfer(8'haa, tray);
    endtask

    task automatic request_status;
        transfer(8'hb0, 8'h55);
        transfer(8'h00, 8'h61);
        transfer(8'h00, 8'h01);
        transfer(8'h00, 8'h01);
        repeat (84) @(negedge clk);
    endtask

    task automatic insert_disc(input bit is_audio);
        @(negedge clk);
        audio_cd_in_tray = is_audio;
        cd_img_mounted = 1;
        cd_img_mount = 1;
        @(negedge clk);
        cd_img_mount = 0;
    endtask

    initial begin
        #100000;
        $fatal(1, "Timed out waiting for servo media status");
    end

    initial begin
        // A CUE selected at boot is already present when the SLAVE powers on.
        cd_img_mounted = 1;
        repeat (3) @(negedge clk);
        reset = 0;
        request_status();
        status(8'h04, 8'h25);

        reset = 1;
        cd_img_mounted = 0;
        repeat (3) @(negedge clk);
        reset = 0;
        insert_disc(0);
        wait (quirk_force_mode_fault);
        status(8'h04, 8'h25);
        if (!tray_is_closed)
            $fatal(1, "CD-i mount did not close the tray");

        // The slave is still finishing the insertion transaction when the
        // old disc disappears. The removal must be delivered afterward.
        cd_img_mounted = 0;
        repeat (84) @(negedge clk);
        if (tray_is_closed)
            $fatal(1, "Disc removal left the tray closed");
        status(8'h03, 8'h21);
        insert_disc(1);
        repeat (84) @(negedge clk);
        status(8'h01, 8'h25);

        // The eject action resets the player and leaves the tray empty even
        // if the preceding disc was still reported as mounted when reset hit.
        reset = 1;
        cd_img_mounted = 0;
        repeat (3) @(negedge clk);
        reset = 0;
        request_status();
        status(8'h03, 8'h25);
        $display("PASS: preinserted startup disc, servo removal and insertion, and empty tray after eject and reset");
        $finish;
    end
endmodule

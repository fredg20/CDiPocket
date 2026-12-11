`timescale 1ns / 1ps

`include "bus.svh"
`include "mpeg/util.svh"

module cdi_pocket_savestate_slave_tb;
    localparam TRACE_LENGTH = 1100;
    // Synthetic 68HC05 ROM. Enable IRQ, request B0 status over SPI, then copy
    // the SCI byte and the timer high byte to RAM and increment a loop counter.
    localparam logic [7:0] PROGRAM [0:24] = '{
        8'h9a, 8'ha6, 8'hb0, 8'hb7, 8'h0c, 8'ha6, 8'h00, 8'hb7, 8'h0c,
        8'hb7, 8'h0c, 8'hb7, 8'h0c, 8'hb6, 8'h11, 8'hb7, 8'h81, 8'hb6,
        8'h1a, 8'hb7, 8'h80, 8'h3c, 8'h82, 8'h20, 8'hf4
    };
    bit clk, reset = 1, step = 1, reset_restore, restore_test;
    always #5 clk = !clk;

    bit worm_wr, irq_glitch;
    bit [12:0] worm_adr;
    bit [7:0] worm_data;
    int cycles[2], transfers[2];
    wire [255:0] state_at_cycle[2];
    logic [255:0] baseline[TRACE_LENGTH];
    wire [1:0] pending_spi;
    bit snapshot_hold, snapshot_write;
    bit [8:0] snapshot_addr;
    bit [31:0] snapshot_data_in;
    wire [31:0] snapshot_data_out;
    bit uart_step = 1, uart_send, uart_checked;
    wire uart_ready, uart_valid, uart_wire;
    wire [7:0] uart_data;

    uart_tx #(.CLK_FRE(1), .BAUD_RATE(100000)) tx (
        .clk, .rst_n(!reset), .enable(uart_step), .tx_data(8'ha6), .tx_data_valid(uart_send),
        .tx_data_ready(uart_ready), .tx_pin(uart_wire),
        .snapshot_write(1'b0), .snapshot_data_in(32'd0), .snapshot_data_out()
    );
    uart_rx #(.CLK_FRE(1), .BAUD_RATE(100000)) rx (
        .clk, .rst_n(!reset), .enable(uart_step), .rx_data(uart_data), .rx_data_valid(uart_valid),
        .rx_data_ready(1'b1), .rx_pin(uart_wire),
        .snapshot_write_low(1'b0), .snapshot_write_high(1'b0), .snapshot_data_in(32'd0),
        .snapshot_data_low(), .snapshot_data_high()
    );

    for (genvar unit_index = 0; unit_index < 2; unit_index++) begin : units
        wire enable = unit_index == 0 || step;
        wire unit_reset = reset || (unit_index == 1 && reset_restore);
        wire access = unit_index == 1 && snapshot_hold;
        wire store = access && snapshot_write;
        wire fault, tray_closed;
        wire synthetic_byte = cycles[unit_index] == 320;
        wire [15:0] analog = restore_test && cycles[unit_index] inside {[365:483]} ? 16'h91af : 16'd0;
        wire [31:0] slave_data, servo_data, display_data, dac_data, pointer_data;
        wire signed [15:0] dac_left, dac_right;
        parallel_spi spi();
        bytestream serial_in(), serial_out(), pad_out();
        assign serial_in.data = synthetic_byte ? 8'h5a : pad_out.data;
        assign serial_in.write = synthetic_byte || pad_out.write;
        assign pending_spi[unit_index] = spi.write;

        pointing_device #(.BYTE_TICKS(19'd23)) pad (
            .clk, .enable(enable && !unit_reset), .mister_joystick(16'd0), .mister_joystick_analog(analog),
            .snapshot_write(store && snapshot_addr[8:2] == 7'h47), .snapshot_addr(snapshot_addr[1:0]),
            .snapshot_data_in, .snapshot_data_out(pointer_data),
            .mister_mouse(25'd0), .rts(1'b0), .overclock(1'b0), .speed_setting(3'd1), .serial_out(pad_out)
        );
        uc68hc05 slave (
            .clk30(clk), .reset(unit_reset), .enable, .porta_in(8'd0), .porta_out(), .portb_in(8'hff), .portb_out(),
            .portc_in(8'hff), .portc_out(), .portd_in(8'hff), .irq(!(unit_index == 1 && irq_glitch)),
            .snapshot_hold(access && snapshot_addr < 9'h10c), .snapshot_write,
            .snapshot_addr, .snapshot_data_in, .snapshot_data_out(slave_data),
            .ddra(), .ddrb(), .ddrc(), .worm_adr, .worm_data, .worm_wr,
            .serial_out, .serial_in, .tcap(1'b1), .spi, .quirk_force_mode_fault(fault)
        );
        servo_hle servo (
            .clk, .reset(unit_reset), .enable, .spi, .quirk_force_mode_fault(fault), .audio_cd_in_tray(1'b0),
            .snapshot_write(store && snapshot_addr == 9'h110), .snapshot_data_in, .snapshot_data_out(servo_data),
            .cd_img_mount(1'b0), .cd_img_mounted(1'b1), .tray_is_closed(tray_closed)
        );

        // Repeat a START and the address 0x70. The following data pins are
        // driven by logical cycles so both instances see the same bus edges.
        wire [5:0] i2c_phase = 6'(cycles[unit_index]);
        wire [7:0] display_address = 8'h70;
        wire i2c_clock = i2c_phase < 2 || i2c_phase >= 22 || i2c_phase[0];
        wire [2:0] i2c_bit = 3'd0 - i2c_phase[3:1];
        wire i2c_data = i2c_phase == 0 || (i2c_phase >= 18 && i2c_phase != 22) ||
                        (i2c_phase inside {[2:17]} && display_address[i2c_bit]);
        u3090mg display (
            .clk, .enable(enable && !unit_reset), .scl(i2c_clock), .sda_in(i2c_data), .sda_out(),
            .snapshot_write(store && snapshot_addr == 9'h111), .snapshot_data_in, .snapshot_data_out(display_data)
        );
        dual_ad7528_attenuation attenuation (
            .clk, .enable(enable && !unit_reset),
            .datadac(cycles[unit_index][2]), .clkdac(cycles[unit_index][0]),
            .csdac1n(cycles[unit_index][4]), .csdac2n(cycles[unit_index][5]),
            .mpeg_volume(32'd0), .mpeg_left_in(16'sd0), .mpeg_right_in(16'sd0),
            .audio_left_in(16'(cycles[unit_index] * 8)), .audio_right_in(-16'(cycles[unit_index] * 4)),
            .audio_left_out(dac_left), .audio_right_out(dac_right),
            .snapshot_write(store && snapshot_addr[8:2] == 7'h45), .snapshot_addr(snapshot_addr[1:0]),
            .snapshot_data_in, .snapshot_data_out(dac_data)
        );
        if (unit_index == 1) begin
            assign snapshot_data_out = snapshot_addr < 9'h10c ? slave_data :
                                       snapshot_addr == 9'h110 ? servo_data :
                                       snapshot_addr == 9'h111 ? display_data :
                                       snapshot_addr[8:2] == 7'h45 ? dac_data : pointer_data;
        end

        assign state_at_cycle[unit_index] = 256'({
            slave.addr, slave.state, slave.wr, slave.dataout, slave.memory_readout,
            slave.memory['h80], slave.memory['h81], slave.memory['h82], slave.clken,
            slave.free_running_counter, slave.free_running_counter_shadowcnt, slave.timerirq,
            slave.serial_communications_status_register, slave.serial_com_receive_data,
            spi.write, spi.mosi, spi.miso, servo.com_state, servo.mode_fault_cnt, fault,
            pad.state, pad.cnt, pad_out.data, pad_out.write, tray_closed,
            display_data, dac_left, dac_right
        });

        always @(posedge clk) begin
            if (reset) begin
                cycles[unit_index] <= 0;
                transfers[unit_index] <= 0;
            end else if (enable && !unit_reset && cycles[unit_index] < TRACE_LENGTH) begin
                if (spi.write) transfers[unit_index] <= transfers[unit_index] + 1;
                if (unit_index == 0) baseline[cycles[unit_index]] <= state_at_cycle[unit_index];
                else if (cycles[unit_index] < cycles[0] &&
                         state_at_cycle[unit_index] !== baseline[cycles[unit_index]])
                    $fatal(1, "SLAVE, servo or pointer diverged at logical cycle %0d", cycles[unit_index]);
                cycles[unit_index] <= cycles[unit_index] + 1;
            end
        end
    end

    task automatic rom_byte(input [12:0] address, input [7:0] value);
        worm_wr = 1;
        worm_adr = address;
        worm_data = value;
        @(negedge clk);
    endtask

    task automatic pause_with_irq_pulse;
        logic [255:0] parked_state;
        parked_state = state_at_cycle[1];
        step = 0;
        for (int cycle = 0; cycle < 300; cycle++) begin
            // A short external edge entirely within the pause must not set an IRQ.
            irq_glitch = cycle inside {[3:12]};
            @(negedge clk);
            if (state_at_cycle[1] !== parked_state)
                $fatal(1, "SLAVE peripheral or servo state advanced during the pause");
        end
        step = 1;
    endtask

    function automatic bit has_snapshot_word(input int word_addr);
        return word_addr < 'h10c || word_addr inside {'h110, 'h111, ['h114:'h117], ['h11c:'h11f]};
    endfunction

    task automatic replay_peripherals;
        logic [31:0] image['h120];
        step = 0;
        snapshot_hold = 1;
        for (int word_addr = 0; word_addr < $size(image); word_addr++) begin
            if (has_snapshot_word(word_addr)) begin
                snapshot_addr = 9'(word_addr);
                @(negedge clk);
                image[word_addr] = snapshot_data_out;
            end
        end

        reset_restore = 1;
        repeat (3) @(negedge clk);
        reset_restore = 0;
        snapshot_write = 1;
        for (int word_addr = 0; word_addr < $size(image); word_addr++) begin
            if (has_snapshot_word(word_addr)) begin
                snapshot_addr = 9'(word_addr);
                snapshot_data_in = ~image[word_addr];
                @(negedge clk);
            end
        end
        for (int word_addr = 0; word_addr < $size(image); word_addr++) begin
            if (has_snapshot_word(word_addr)) begin
                snapshot_addr = 9'(word_addr);
                snapshot_data_in = image[word_addr];
                @(negedge clk);
            end
        end
        snapshot_write = 0;
        for (int word_addr = 0; word_addr < $size(image); word_addr++) begin
            if (has_snapshot_word(word_addr)) begin
                snapshot_addr = 9'(word_addr);
                @(negedge clk);
                if (snapshot_data_out !== image[word_addr])
                    $fatal(1, "Peripheral word %h read %h, expected %h", word_addr, snapshot_data_out, image[word_addr]);
            end
        end
        snapshot_hold = 0;
        step = 1;
    endtask

    initial begin
        logic held_bit;
        wait (!reset && uart_ready);
        @(negedge clk);
        uart_send = 1;
        @(negedge clk);
        uart_send = 0;
        repeat (28) @(negedge clk);
        held_bit = uart_wire;
        uart_step = 0;
        repeat (80) begin
            @(negedge clk);
            if (uart_wire != held_bit || uart_valid || uart_ready)
                $fatal(1, "UART framing progressed during the pause");
        end
        uart_step = 1;
        wait (uart_valid);
        if (uart_data != 8'ha6) $fatal(1, "UART resumed with a corrupted byte");
        @(negedge clk);
        repeat (105) begin
            @(negedge clk);
            if (uart_valid) $fatal(1, "UART repeated a received byte after the pause");
        end
        uart_checked = 1;
    end

    initial begin
        restore_test = $test$plusargs("RESTORE");
        repeat (4) @(negedge clk);
        for (int index = 0; index < $size(PROGRAM); index++)
            rom_byte(13'h0100 + 13'(index), PROGRAM[index]);
        rom_byte(13'h1ffe, 8'h01);
        rom_byte(13'h1fff, 8'h00);
        worm_wr = 0;
        reset = 0;

        wait (pending_spi[1]);
        @(negedge clk);
        if (!pending_spi[1] || units[1].spi.mosi != 8'hb0)
            $fatal(1, "Fixture did not issue a pending SPI status command");
        pause_with_irq_pulse();
        if (restore_test) begin
            wait (transfers[1] == 1);
            @(negedge clk);
            wait (pending_spi[1]);
            @(negedge clk);
            if (units[1].servo.com_state == 0 || units[1].servo.mode_fault_cnt == 0)
                $fatal(1, "Fixture missed a pending SPI response");
            replay_peripherals();
            wait (cycles[1] >= 450 && units[1].pad.state == 3 && units[1].display.state != 0);
            @(negedge clk);
            replay_peripherals();
        end
        wait (cycles[1] >= 500);
        @(negedge clk);
        pause_with_irq_pulse();
        wait (cycles[1] == TRACE_LENGTH);
        @(negedge clk);
        if (transfers[1] != 4 || transfers[0] != transfers[1] ||
            (!restore_test && units[1].slave.memory['h81] != 8'h5a) || units[1].slave.memory['h82] == 0 ||
            units[1].slave.free_running_counter < 8)
            $fatal(1, "Fixture missed an SPI command, a serial byte, or timer activity");
        if (!uart_checked) $fatal(1, "UART test did not complete");
        $display("PASS: 68HC05, SPI, timer, pointer, I2C and attenuation match %0d continuous cycles (restore=%0d)",
                 TRACE_LENGTH, restore_test);
        $finish;
    end

    initial begin
        #90000;
        $fatal(1, "Timed out waiting for 68HC05 firmware");
    end
endmodule

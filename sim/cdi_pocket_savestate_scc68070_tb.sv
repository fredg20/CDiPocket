`timescale 1ns / 1ps

`include "bus.svh"

module cdi_pocket_savestate_scc68070_tb;
    localparam [23:1] DATA_ADDRESS = 23'h001000;
    localparam [23:1] CDIC_CONTROL = 23'h181ffc;
    localparam TRACE_LENGTH = 90;
    bit clk, reset = 1, pause_request, av_quiet;
    always #5 clk = !clk;

    localparam SNAPSHOT_WORDS = 70;
    bit snapshot_hold, snapshot_write, snapshot_fixture;
    bit [6:0] snapshot_addr;
    bit [31:0] snapshot_data_in;
    wire [31:0] snapshot_data_out;
    wire serial_tx;

    wire pause_clients, pause_media, pause_av, snapshot_ready;
    wire cpu_quiet, dma_quiet, command_quiet, sector_quiet;
    wire cdic_ack, req, ack, rdy, dtc, done;
    wire as, lds, uds, write_strobe;
    wire [23:1] addr;
    wire [15:0] cpu_data, cdic_data;
    wire cdic_selected = as && addr[23:16] == 8'h30;
    bit [2:0] memory_wait;
    bit [23:1] memory_address;
    bit [15:0] ram_word;
    bit restore_memory;
    bit [23:1] saved_memory_address;
    bit [15:0] saved_ram_word;
    int saved_writes, saved_dma_words;
    wire bus_ack = cdic_selected ? cdic_ack : memory_wait == 1;
    wire [15:0] memory_data = read_memory(memory_address);

    cdi_savestate_pause pause_control (
        .clk, .reset, .pause_request, .pause_clients, .cpu_quiet,
        .cdic_quiet(dma_quiet && command_quiet), .pause_media,
        .media_quiet(pause_media), .cdic_sector_quiet(sector_quiet),
        .pause_phase(), .phase_ready(1'b1), .phase_running(1'b1),
        .pause_av, .av_quiet, .memory_busy(memory_wait != 0), .live_memory_request(as),
        .refresh_due(1'b0), .snapshot_owner(), .snapshot_ready, .snapshot_refresh()
    );

    bytestream serial_rx();
    assign serial_rx.write = 0;
    assign serial_rx.data = 0;
    scc68070 processor (
        .clk, .reset, .pause_request(pause_clients), .pause_quiet(cpu_quiet), .peripheral_step(!av_quiet),
        .snapshot_hold, .snapshot_write, .snapshot_addr, .snapshot_data_in, .snapshot_data_out,
        .audio_prefetch_reset(1'b1), .audio_prefetch_room(1'b0),
        .audio_dma_request(1'b0), .audio_dma_done(1'b0),
        .write_strobe, .as, .lds, .uds, .bus_ack, .bus_err(1'b0),
        .data_in(cdic_selected ? cdic_data : memory_data), .data_out(cpu_data), .addr,
        .int1(1'b0), .int2(1'b0), .in2(1'b0), .in4(1'b0), .in5(1'b0),
        .iack2(), .iack4(), .iack5(), .av(1'b0),
        .req1(req), .req2(1'b0), .ack1(ack), .ack2(), .rdy, .dtc,
        .done_in(1'b0), .done_out(done), .uart_tx(serial_tx), .uart_rx(snapshot_fixture ? serial_tx : 1'b1),
        .bypass_uart_rx(serial_rx), .bypass_uart_rts(), .debug_uart_fake_space(1'b0)
    );
    cdic controller (
        .clk, .reset, .av_step(1'b1), .address(addr), .din(ack ? memory_data : cpu_data), .dout(cdic_data),
        .snapshot_hold(1'b0), .snapshot_write(1'b0), .snapshot_addr(14'd0),
        .snapshot_data_in(32'd0), .snapshot_data_out(),
        .uds, .lds, .write_strobe, .cs(cdic_selected), .bus_ack(cdic_ack),
        .intreq(), .intack(1'b0), .req, .ack, .rdy, .dtc, .done_in(done), .done_out(),
        .dma_quiet, .command_quiet, .sector_quiet,
        .cd_seek_lba(), .cd_seek_lba_valid(), .cd_data(16'd0), .cd_data_valid(1'b0),
        .cd_sector_tick(1'b0), .cd_sector_delivered(1'b0), .cd_stop_sector_delivery(),
        .audio_left(), .audio_right(), .sample_tick37(1'b0), .sample_tick44(1'b0),
        .fail_not_enough_words(), .fail_too_much_data()
    );

    function automatic [15:0] read_memory(input [23:1] location);
        case ({location, 1'b0})
            24'h000000: return 16'h0000;
            24'h000002: return 16'h4000;
            24'h000004: return 16'h0000;
            24'h000006: return 16'h0100;
            // MOVE.W #value,absolute.l sets the DMA count, source address and start bit.
            24'h000100, 24'h000108, 24'h000110, 24'h000118, 24'h000120: return 16'h33fc;
            24'h000102: return 16'h0002;
            24'h000104, 24'h00010c, 24'h000114, 24'h00011c: return 16'h8000;
            24'h000106: return 16'h400a;
            24'h00010a: return 16'h0000;
            24'h00010e: return 16'h400c;
            24'h000112: return 16'h2002;
            24'h000116: return 16'h400e;
            24'h00011a: return 16'h0080;
            24'h00011e: return 16'h4006;
            // Arm the CDIC, then loop on a delayed RAM read and write.
            24'h000122: return 16'h8040;
            24'h000124: return 16'h0030;
            24'h000126: return 16'h3ff8;
            24'h000128: return snapshot_fixture ? 16'h4ef8 : 16'h7003;
            24'h00012a: return snapshot_fixture ? 16'h0180 : 16'h3238;
            24'h00012c: return 16'h2000;
            24'h00012e: return 16'h5241;
            24'h000130: return 16'h31c1;
            24'h000132: return 16'h2000;
            24'h000134: return 16'h5280;
            24'h000136: return 16'h60f2;
            // Configure loopback UART, raise a timer interrupt, and prepare the
            // next SCC68070 DMA. The CDIC request waits for the first received byte.
            24'h000180, 24'h000188, 24'h000190, 24'h000198, 24'h0001a0,
            24'h0001a8, 24'h0001b0, 24'h0001b8, 24'h0001c0, 24'h0001c8, 24'h0001dc: return 16'h33fc;
            24'h000182: return 16'h0013;
            24'h00018a: return 16'h0005;
            24'h000192: return 16'h00a5;
            24'h00019a: return 16'h003c;
            24'h0001a2: return 16'hffc0;
            24'h0001aa: return 16'hfffe;
            24'h0001b2: return 16'h0003;
            24'h0001ba: return 16'h0002;
            24'h0001c2: return 16'h2002;
            24'h0001ca: return 16'h0080;
            24'h000184, 24'h00018c, 24'h000194, 24'h00019c, 24'h0001a4,
            24'h0001ac, 24'h0001b4, 24'h0001bc, 24'h0001c4, 24'h0001cc, 24'h0001d2: return 16'h8000;
            24'h000186: return 16'h2010;
            24'h00018e: return 16'h2016;
            24'h000196, 24'h00019e: return 16'h2018;
            24'h0001a6: return 16'h2022;
            24'h0001ae: return 16'h2024;
            24'h0001b6: return 16'h2044;
            24'h0001be: return 16'h400a;
            24'h0001c6: return 16'h400e;
            24'h0001ce: return 16'h4006;
            24'h0001d0: return 16'h3639;
            24'h0001d4: return 16'h2012;
            24'h0001d6: return 16'h0803;
            24'h0001d8: return 16'h0000;
            24'h0001da: return 16'h67f4;
            24'h0001de: return 16'h8044;
            24'h0001e0: return 16'h0030;
            24'h0001e2: return 16'h3ff8;
            24'h0001e4: return 16'h7003;
            24'h0001e6: return 16'h3238;
            24'h0001e8: return 16'h2000;
            24'h0001ea: return 16'h5241;
            24'h0001ec: return 16'h31c1;
            24'h0001ee: return 16'h2000;
            24'h0001f0: return 16'h5280;
            24'h0001f2: return 16'h60f2;
            24'h002000: return ram_word;
            24'h002002: return 16'h1357;
            24'h002004: return 16'h2468;
            default: return 16'h4e71;
        endcase
    endfunction

    typedef struct packed {
        bit [23:1] address;
        bit write_cycle;
        bit [15:0] value;
    } transaction;
    transaction trace[TRACE_LENGTH], reference_trace[TRACE_LENGTH];
    int completed, writes, dma_words;
    always @(posedge clk) begin
        if (reset) begin
            memory_wait <= 0;
            ram_word <= 16'h0120;
            completed <= 0;
            writes <= 0;
            dma_words <= 0;
        end else if (restore_memory) begin
            memory_address <= saved_memory_address;
            ram_word <= saved_ram_word;
            writes <= saved_writes;
            dma_words <= saved_dma_words;
        end else begin
            if (memory_wait != 0) begin
                if (!as || addr != memory_address)
                    $fatal(1, "Bus master abandoned a pending memory access");
                memory_wait <= memory_wait - 1'b1;
            end else if (as && !cdic_selected) begin
                memory_address <= addr;
                memory_wait <= 5;
            end
            if (dtc) dma_words <= dma_words + 1;
            if (as && bus_ack) begin
                if (write_strobe && addr == DATA_ADDRESS) begin
                    ram_word <= cpu_data;
                    writes <= writes + 1;
                end
                if (completed < TRACE_LENGTH) begin
                    trace[completed] <= {addr, write_strobe,
                                        write_strobe ? cpu_data : cdic_selected ? cdic_data : memory_data};
                    completed <= completed + 1;
                end
            end
        end
    end

    task automatic restart;
        reset = 1;
        pause_request = 0;
        av_quiet = 0;
        repeat (8) @(negedge clk);
        reset = 0;
        @(negedge clk);
    endtask

    typedef struct packed {
        logic [31:0] pc;
        logic [23:0] timer;
        logic [2:0] ipl;
        logic uart_tx;
        logic uart_valid;
        logic [7:0] uart_byte;
        logic [1:0] dma_events;
        logic [2:0] bus_flags;
        logic [23:1] bus_address;
        logic [15:0] bus_data;
        logic [15:0] ram;
    } resume_sample;
    wire resume_sample sample = {
        processor.exec_pc, processor.timer0, processor.timer0_internal_cnt, processor.ipl_q,
        serial_tx, processor.uart_rx_data_valid, processor.uart_rx_data, dtc, done,
        as, as && bus_ack, as && write_strobe, as ? addr : 23'd0,
        as && bus_ack ? (write_strobe ? cpu_data : cdic_selected ? cdic_data : memory_data) : 16'd0, ram_word
    };

    task automatic release_snapshot;
        snapshot_hold = 0;
        pause_request = 0;
        wait (!pause_av);
        @(negedge clk);
        av_quiet = 0;
    endtask

    task automatic check_restore;
        localparam REPLAY_CYCLES = 5200;
        logic [31:0] image[SNAPSHOT_WORDS];
        resume_sample reference[REPLAY_CYCLES];
        int received = 0;
        snapshot_fixture = 1;
        restart();
        // Pause with the timer IRQ pending, a byte in flight in each UART,
        // and a second byte queued in the emulated UART's holding register.
        wait (processor.uart_tx_inst.bit_cnt == 3'd2 && processor.uart_rx_inst.bit_cnt == 3'd2 &&
              processor.ipl_q == 3'd3 && processor.uart_transmit_holding_valid);
        @(negedge clk);
        pause_request = 1;
        wait (pause_av);
        @(negedge clk);
        av_quiet = 1;
        wait (snapshot_ready);
        @(negedge clk);
        snapshot_hold = 1;
        saved_memory_address = memory_address;
        saved_ram_word = ram_word;
        saved_writes = writes;
        saved_dma_words = dma_words;
        for (int i = 0; i < SNAPSHOT_WORDS; i++) begin
            snapshot_addr = 7'(i);
            @(negedge clk);
            image[i] = snapshot_data_out;
        end
        if (image[56][2:0] != 3 || !image[58][8] || !image[59][26] || image[57][31:16] != 16'hffc0 ||
            image[61][2:0] != 3 || image[63][2:0] != 3 || image[64] != 32'h2002 ||
            image[65][31:16] != 2 || saved_dma_words != 2)
            $fatal(1, "Fixture missed pending IRQ, active UART or prepared DMA");
        release_snapshot();
        for (int i = 0; i < REPLAY_CYCLES; i++) begin
            @(negedge clk);
            reference[i] = sample;
            if (processor.uart_rx_data_valid) begin
                if (processor.uart_rx_data != (received == 0 ? 8'ha5 : 8'h3c))
                    $fatal(1, "Unexpected loopback data");
                received++;
            end
        end
        if (received != 2 || dma_words != 4 || controller.mem.ram['h22] != 16'h1357 ||
            controller.mem.ram['h23] != 16'h2468 || writes <= saved_writes)
            $fatal(1, "Reference missed two UART bytes, the resumed DMA or the RAM loop");

        // Cold start the SCC68070 and reestablish the bus interlock before restoring.
        reset = 1;
        pause_request = 1;
        av_quiet = 1;
        repeat (8) @(negedge clk);
        reset = 0;
        wait (snapshot_ready);
        @(negedge clk);
        snapshot_hold = 1;
        snapshot_addr = 7'd57;
        @(negedge clk);
        if (snapshot_data_out == image[57]) $fatal(1, "Reset did not clear the captured timer");
        snapshot_write = 1;
        for (int i = 0; i < SNAPSHOT_WORDS; i++) begin
            snapshot_addr = 7'(i);
            snapshot_data_in = image[i];
            @(negedge clk);
        end
        snapshot_write = 0;
        restore_memory = 1;
        @(negedge clk);
        restore_memory = 0;
        for (int i = 0; i < SNAPSHOT_WORDS; i++) begin
            snapshot_addr = 7'(i);
            @(negedge clk);
            if (snapshot_data_out !== image[i]) $fatal(1, "Word %0d did not restore (%h != %h)", i, snapshot_data_out, image[i]);
        end
        release_snapshot();
        for (int i = 0; i < REPLAY_CYCLES; i++) begin
            @(negedge clk);
            if (sample !== reference[i])
                $fatal(1, "SCC68070 replay diverged at cycle %0d (%h != %h)", i, sample, reference[i]);
        end
        $display("PASS: restored SCC68070 and TG68K match %0d cycles through UART, timer IRQ and CDIC DMA", REPLAY_CYCLES);
    endtask

    initial begin
        int before_pause, held_count;
        logic [31:0] held_pc, held_d0;
        logic [23:0] held_timer, next_timer;
        logic [31:0] held_uart_phases;
        restart();
        wait (completed == TRACE_LENGTH);
        @(negedge clk);
        reference_trace = trace;
        if (writes < 6 || ram_word != 16'h0120 + 16'(writes) || dma_words != 2)
            $fatal(1, "Test program did not complete the DMA and RAM update loop (%0d DMA words, %0d writes)", dma_words, writes);

        for (int scenario = 0; scenario < 3; scenario++) begin
            restart();
            if (scenario == 2) begin
                // The final CPU bus cycle arms the DMA, which must now finish independently.
                do @(negedge clk); while (!as || addr != CDIC_CONTROL || !write_strobe || !cdic_ack);
            end else begin
                do @(negedge clk); while (writes < 2 || memory_wait < 2 || memory_address != DATA_ADDRESS ||
                                           write_strobe != (scenario == 1));
            end
            before_pause = completed;
            pause_request = 1;
            #1;
            if (cpu_quiet) $fatal(1, "CPU acknowledged before its pending transaction was committed");
            wait (cpu_quiet);
            @(negedge clk);
            if (completed != before_pause + 1)
                $fatal(1, "The CPU did not complete exactly one pending access");
            held_pc = processor.exec_pc;
            held_d0 = processor.compare_d0;
            if (scenario == 2) begin
                if (dma_quiet || pause_media) $fatal(1, "Media drain started before the CDIC finished DMA");
                wait (dma_quiet);
                @(negedge clk);
                if (dma_words != 2 || controller.mem.ram['h20] != 16'h1357 || controller.mem.ram['h21] != 16'h2468)
                    $fatal(1, "CDIC DMA did not transfer both words while the CPU was held");
            end
            held_count = completed;
            // DMA release precedes the media and A/V phases by a few core clocks.
            wait (pause_av);
            repeat (12) begin
                @(negedge clk);
                if (!cpu_quiet || as || uds || lds || completed != held_count ||
                    processor.exec_pc != held_pc || processor.compare_d0 != held_d0)
                    $fatal(1, "CPU made progress after acknowledging pause");
                if (!pause_av || snapshot_ready)
                    $fatal(1, "Capture did not wait for the A/V acknowledgement");
            end
            av_quiet = 1;
            wait (snapshot_ready);
            @(negedge clk);
            held_timer = {processor.timer0, processor.timer0_internal_cnt};
            held_uart_phases = {processor.uart_rx_inst.cycle_cnt, processor.uart_tx_inst.cycle_cnt};
            repeat (210) begin
                @(negedge clk);
                if ({processor.timer0, processor.timer0_internal_cnt} != held_timer ||
                    {processor.uart_rx_inst.cycle_cnt, processor.uart_tx_inst.cycle_cnt} != held_uart_phases)
                    $fatal(1, "The SCC68070 timer or UART counter advanced while parked");
            end
            pause_request = 0;
            wait (!pause_av);
            @(negedge clk);
            av_quiet = 0;
            next_timer = held_timer[7:0] == 8'd191 ? {held_timer[23:8] + 16'd1, 8'd0} : held_timer + 1'b1;
            @(negedge clk);
            if ({processor.timer0, processor.timer0_internal_cnt} != next_timer)
                $fatal(1, "Timer did not resume from its previous prescaler phase");
            wait (completed == TRACE_LENGTH);
            @(negedge clk);
            for (int index = 0; index < TRACE_LENGTH; index++) begin
                if (trace[index] !== reference_trace[index])
                    $fatal(1, "Scenario %0d diverged at access %0d", scenario, index);
            end
        end
        $display("PASS: SCC68070 pauses timer and UART, drains DMA and reproduces %0d bus accesses", TRACE_LENGTH);
        check_restore();
        $finish;
    end

    initial begin
        #300000;
        $fatal(1, "Timed out in the SCC68070 pause test");
    end
endmodule

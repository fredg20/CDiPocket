// Alliance AS4C32M16MSA, clocked at 30 MHz. Addresses on the core side are bytes.
module cdi_pocket_sdram (
    input  wire        clk,
    input  wire        reset,
    input  wire [24:0] addr,
    input  wire        rd,
    input  wire        wr,
    input  wire        word_access,
    input  wire        burst,
    input  wire        refresh,
    input  wire [15:0] din,
    output reg  [15:0] dout = 0,
    output reg         burstdata_valid = 0,
    output wire        busy,
    output wire        initialized,
    output reg  [12:0] dram_a = 0,
    output reg  [1:0]  dram_ba = 0,
    inout  wire [15:0] dram_dq,
    output reg  [1:0]  dram_dqm = 2'b11,
    output wire        dram_clk,
    output reg         dram_cke = 0,
    output wire        dram_ras_n,
    output wire        dram_cas_n,
    output wire        dram_we_n
);
    localparam [2:0] NOP = 3'b111, ACTIVE = 3'b011, READ = 3'b101,
                     WRITE = 3'b100, PRECHARGE = 3'b010, REFRESH = 3'b001, MODE = 3'b000;
    typedef enum logic [2:0] {INIT, IDLE, COLUMN, READ_WAIT, READ_DATA, RECOVER} state_t;
    state_t state = INIT;
    reg [12:0] init_count = 0;
    reg [2:0] cycles_left = 0;
    reg [1:0] read_index = 0;
    reg [2:0] cmd = NOP;
    reg       drive_dq = 0;
    reg [15:0] write_data;
    reg [1:0] write_mask;
    reg [9:0] column;
    reg       doing_write, deliver_burst;

    assign busy = state != IDLE;
    assign initialized = state != INIT;
    assign dram_dq = drive_dq ? write_data : 16'bz;
    assign {dram_ras_n, dram_cas_n, dram_we_n} = cmd;

    // SDRAM sees the command on the falling edge of the fabric clock.
    altddio_out #(.intended_device_family("Cyclone V"), .width(1)) dram_clock_out (
        .outclock(clk), .datain_h(1'b0), .datain_l(1'b1), .dataout(dram_clk),
        .outclocken(1'b1), .oe(1'b1), .aclr(1'b0), .aset(1'b0), .sclr(1'b0), .sset(1'b0)
    );

    always @(posedge clk) begin
        cmd <= NOP;
        drive_dq <= 0;
        burstdata_valid <= 0;
        dram_dqm <= 0;

        if (reset) begin
            state <= INIT;
            init_count <= 0;
            dram_dqm <= 2'b11;
            dram_cke <= 0;
        end else case (state)
            INIT: begin
                dram_cke <= 1;
                dram_dqm <= 2'b11;
                init_count <= init_count + 1'b1;
                // More than 200 us at 30 MHz, then precharge, two refreshes, MR and EMR.
                case (init_count)
                    6200: begin cmd <= PRECHARGE; dram_a <= 13'h400; end
                    6203, 6207: cmd <= REFRESH;
                    6211: begin cmd <= MODE; dram_ba <= 0; dram_a <= 13'h222; end
                    6214: begin cmd <= MODE; dram_ba <= 2'b10; dram_a <= 0; end
                    6217: state <= IDLE;
                    default: ;
                endcase
            end
            IDLE: begin
                if (rd && refresh) begin
                    cmd <= REFRESH;
                    cycles_left <= 2;
                    state <= RECOVER;
                end else if (rd || wr) begin
                    cmd <= ACTIVE;
                    // 4 banks, 8192 rows, 1024 columns. The CD-i uses the lower 32 MiB.
                    dram_ba <= {1'b0, addr[24]};
                    dram_a <= addr[23:11];
                    column <= addr[10:1];
                    doing_write <= wr;
                    deliver_burst <= burst;
                    write_data <= word_access ? din : {din[7:0], din[7:0]};
                    // Match the MiSTer MCD212's byte-lane convention.
                    write_mask <= word_access ? 2'b00 : {~addr[0], addr[0]};
                    state <= COLUMN;
                end
            end
            COLUMN: begin
                dram_a <= {2'b00, 1'b1, column}; // Auto-precharge.
                if (doing_write) begin
                    cmd <= WRITE;
                    drive_dq <= 1;
                    dram_dqm <= write_mask;
                    cycles_left <= 3; // Next ACT >= 5 clocks from WRITE (tDAL).
                    state <= RECOVER;
                end else begin
                    cmd <= READ;
                    read_index <= 0;
                    state <= READ_WAIT;
                end
            end
            // With CL=2, DQ starts driving after the first SDRAM clock after
            // READ. Its next fabric rising edge is inside that first word's
            // valid window (confirmed by the Pocket SDRAM test).
            READ_WAIT: state <= READ_DATA;
            READ_DATA: begin
                // Drain all four words even for a CPU read, since MR fixes the
                // burst length. Keep the original command turnaround time.
                if (deliver_burst || read_index == 0)
                    dout <= dram_dq;
                burstdata_valid <= deliver_burst;
                read_index <= read_index + 1'b1;
                if (read_index == 3) begin
                    cycles_left <= 1;
                    state <= RECOVER;
                end
            end
            RECOVER: begin
                cycles_left <= cycles_left - 1'b1;
                if (cycles_left == 0) state <= IDLE;
            end
            default: state <= INIT;
        endcase
    end
endmodule

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.TG68K_Pack.all;

-- Runs the actual TG68K wrapper with a delayed memory model. The pause and
-- memory arbiter are experimental and are only present in this testbench.
entity cdi_pocket_savestate_cpu_pause_tb is
    generic (TEST_RESTORE : boolean := false);
end entity;

architecture test of cdi_pocket_savestate_cpu_pause_tb is
    constant DATA_ADDRESS : std_logic_vector(31 downto 0) := x"00002000";
    function trace_length_for_restore return natural is
    begin
        if TEST_RESTORE then return 160; end if;
        return 90;
    end function;
    constant TRACE_LENGTH : natural := trace_length_for_restore;
    type transaction is record
        address : std_logic_vector(31 downto 0);
        read_cycle : std_logic;
        value : std_logic_vector(15 downto 0);
    end record;
    type trace_array is array (0 to TRACE_LENGTH - 1) of transaction;

    signal clk : std_logic := '0';
    signal reset_n : std_logic := '0';
    signal address, pc, d0 : std_logic_vector(31 downto 0);
    signal write_data, read_data : std_logic_vector(15 downto 0);
    signal n_wr, n_uds, n_lds, skip_fetch : std_logic;
    signal bus_state : std_logic_vector(1 downto 0);
    signal cpu_bus_cycle, cpu_enable, issue, ack : std_logic;
    signal pause_request, paused : std_logic := '0';

    signal latched_address : std_logic_vector(31 downto 0);
    signal latched_read : std_logic;
    signal latched_data, ram_word : std_logic_vector(15 downto 0);
    signal memory_wait : natural range 0 to 5 := 0;
    signal trace : trace_array;
    signal trace_count : natural range 0 to TRACE_LENGTH := 0;
    signal data_writes : natural := 0;
    signal snapshot_hold, snapshot_write, restore_ram : std_logic := '0';
    signal snapshot_addr : std_logic_vector(5 downto 0) := (others => '0');
    signal snapshot_data_in, snapshot_data_out : tg68k_word := (others => '0');
    signal saved_ram : std_logic_vector(15 downto 0);
    signal saved_count, saved_writes : natural;

    function memory_word(addr : std_logic_vector(31 downto 0);
                         ram : std_logic_vector(15 downto 0)) return std_logic_vector is
    begin
        case addr is
            when x"00000000" => return x"0000"; -- Initial stack pointer, high word.
            when x"00000002" => return x"4000";
            when x"00000004" => return x"0000"; -- Initial program counter, high word.
            when x"00000006" => return x"0100";
            when x"00000100" => return x"7003"; -- MOVEQ #3,D0
            when x"00000102" => return x"3238"; -- MOVE.W $2000.W,D1
            when x"00000104" => return x"2000";
            when x"00000106" => return x"5241"; -- ADDQ.W #1,D1
            when x"00000108" => return x"31C1"; -- MOVE.W D1,$2000.W
            when x"0000010A" => return x"2000";
            when x"0000010C" => return x"5280"; -- ADDQ.L #1,D0
            when x"0000010E" =>
                if TEST_RESTORE then return x"7407"; end if; -- MOVEQ #7,D2
                return x"60F2"; -- BRA.S $0102
            when x"00000110" => return x"C4FC"; -- MULU.W #29,D2
            when x"00000112" => return x"001D";
            when x"00000114" => return x"84FC"; -- DIVU.W #3,D2
            when x"00000116" => return x"0003";
            when x"00000118" => return x"0C82"; -- CMPI.L #$00020043,D2
            when x"0000011A" => return x"0002";
            when x"0000011C" => return x"0043";
            when x"0000011E" => return x"6602"; -- BNE.S $0122
            when x"00000120" => return x"60E0"; -- BRA.S $0102
            when x"00000122" => return x"60FE"; -- Wrong arithmetic result
            when DATA_ADDRESS => return ram;
            when others => return x"4E71";
        end case;
    end function;
begin
    clk <= not clk after 16 ns;
    cpu : entity work.tg68kdotc_verilog_wrapper
        port map (
            clk => clk, nReset => reset_n, clkena_in => cpu_enable, data_in => read_data,
            addr_out => address, FC => open, data_write => write_data, busstate => bus_state,
            nWr => n_wr, nUDS => n_uds, nLDS => n_lds, nResetOut => open,
            exec_pc_out => pc, debug_d0_out => d0, skipFetch => skip_fetch,
            snapshot_hold => snapshot_hold, snapshot_write => snapshot_write, snapshot_addr => snapshot_addr,
            snapshot_data_in => snapshot_data_in, snapshot_data_out => snapshot_data_out
        );

    cpu_bus_cycle <= (not n_uds or not n_lds) and not skip_fetch;
    ack <= '1' when memory_wait = 1 else '0';
    issue <= '1' when cpu_bus_cycle = '1' and memory_wait = 0
                  and pause_request = '0' and paused = '0' else '0';
    cpu_enable <= '0' when paused = '1' or (pause_request = '1' and memory_wait = 0)
                  else ack or not cpu_bus_cycle;
    read_data <= memory_word(latched_address, ram_word);

    process (clk)
    begin
        if rising_edge(clk) then
            if reset_n = '0' or pause_request = '0' then
                paused <= '0';
            elsif memory_wait = 0 or ack = '1' then
                paused <= '1';
            end if;
        end if;
    end process;

    process (clk)
        variable bus_value : std_logic_vector(15 downto 0);
    begin
        if rising_edge(clk) then
            if reset_n = '0' then
                memory_wait <= 0;
                ram_word <= x"0120";
                trace_count <= 0;
                data_writes <= 0;
            elsif restore_ram = '1' then
                assert paused = '1' and memory_wait = 0 severity failure;
                ram_word <= saved_ram;
                trace_count <= saved_count;
                data_writes <= saved_writes;
            elsif memory_wait /= 0 then
                memory_wait <= memory_wait - 1;
                if ack = '1' then
                    assert cpu_enable = '1' report "CPU did not consume a memory acknowledgement" severity failure;
                    bus_value := read_data;
                    if latched_read = '0' then
                        assert latched_address = DATA_ADDRESS report "Unexpected memory write" severity failure;
                        ram_word <= latched_data;
                        data_writes <= data_writes + 1;
                        bus_value := latched_data;
                    end if;
                    assert not is_x(latched_address & latched_read & bus_value)
                        report "Undefined data reached a completed bus transaction" severity failure;
                    if trace_count < TRACE_LENGTH then
                        trace(trace_count) <= (latched_address, latched_read, bus_value);
                        trace_count <= trace_count + 1;
                    end if;
                end if;
            elsif issue = '1' then
                latched_address <= address;
                latched_data <= write_data;
                latched_read <= n_wr;
                memory_wait <= 5;
            end if;
        end if;
    end process;

    process
        variable reference : trace_array;
        variable reference_writes : natural;
        variable reference_ram : std_logic_vector(15 downto 0);
        variable frozen_pc, frozen_d0 : std_logic_vector(31 downto 0);
        variable frozen_ram : std_logic_vector(15 downto 0);
        variable completed_before : natural;
        variable completed_at_pause : natural;
        variable cases : natural := 2;
        variable saved_state : tg68k_words(0 to TG68K_SNAPSHOT_WORDS - 1);

        procedure restart_cpu is
        begin
            reset_n <= '0';
            pause_request <= '0';
            for cycle in 1 to 8 loop
                wait until falling_edge(clk);
            end loop;
            reset_n <= '1';
        end procedure;
    begin
        restart_cpu;
        wait until falling_edge(clk) and trace_count = TRACE_LENGTH;
        reference := trace;
        reference_writes := data_writes;
        reference_ram := ram_word;
        assert reference_writes >= 6 report "The program did not reach the RAM update loop" severity failure;
        assert unsigned(reference_ram) = 16#0120# + reference_writes severity failure;

        if TEST_RESTORE then cases := 3; end if;
        for scenario in 0 to cases loop
            restart_cpu;
            if scenario = 3 then
                wait until falling_edge(clk) and data_writes >= 2 and pc = x"00000114" and
                           bus_state = "01" and memory_wait = 0;
                for cycle in 1 to 10 loop
                    wait until falling_edge(clk);
                    assert cpu_enable = '1' and pc = x"00000114" and bus_state = "01"
                        report "Pause fixture ran past the internal division steps" severity failure;
                end loop;
            elsif scenario = 2 then
                wait until falling_edge(clk) and data_writes >= 2 and memory_wait = 0;
            else
                wait until falling_edge(clk) and data_writes >= 2 and memory_wait > 1 and
                    latched_address = DATA_ADDRESS and
                    ((scenario = 0 and latched_read = '1') or (scenario = 1 and latched_read = '0'));
            end if;

            completed_before := trace_count;
            pause_request <= '1';
            wait until falling_edge(clk) and paused = '1';
            if scenario >= 2 then
                assert trace_count = completed_before report "An extra transaction started during the pause" severity failure;
            else
                assert trace_count = completed_before + 1 report "In-flight memory transaction was not drained exactly once" severity failure;
            end if;

            completed_at_pause := trace_count;
            frozen_pc := pc;
            frozen_d0 := d0;
            frozen_ram := ram_word;
            assert not is_x(frozen_pc & frozen_d0 & frozen_ram)
                report "Paused CPU or RAM data is undefined" severity failure;
            for cycle in 1 to 40 loop
                wait until falling_edge(clk);
                assert cpu_enable = '0' and issue = '0' and memory_wait = 0 severity failure;
                assert pc = frozen_pc and d0 = frozen_d0 and ram_word = frozen_ram severity failure;
                assert trace_count = completed_at_pause severity failure;
            end loop;

            if TEST_RESTORE then
                snapshot_hold <= '1';
                saved_ram <= ram_word;
                saved_count <= trace_count;
                saved_writes <= data_writes;
                for index in saved_state'range loop
                    snapshot_addr <= std_logic_vector(to_unsigned(index, snapshot_addr'length));
                    wait for 1 ns;
                    saved_state(index) := snapshot_data_out;
                end loop;
                assert saved_state(0) = frozen_d0 and saved_state(19) = frozen_pc severity failure;

                -- Evolve both processor and RAM so that a pause alone cannot pass the restore test.
                wait until falling_edge(clk);
                snapshot_hold <= '0';
                pause_request <= '0';
                wait until falling_edge(clk) and data_writes = saved_writes + 2;
                assert ram_word /= frozen_ram and d0 /= frozen_d0 severity failure;

                -- Reset the machine and keep the CPU stopped while importing the saved words.
                pause_request <= '1';
                snapshot_hold <= '1';
                reset_n <= '0';
                for cycle in 1 to 8 loop
                    wait until falling_edge(clk);
                end loop;
                reset_n <= '1';
                wait until falling_edge(clk) and paused = '1';
                snapshot_write <= '1';
                for index in saved_state'range loop
                    snapshot_addr <= std_logic_vector(to_unsigned(index, snapshot_addr'length));
                    snapshot_data_in <= saved_state(index);
                    wait until falling_edge(clk);
                end loop;
                snapshot_write <= '0';
                restore_ram <= '1';
                wait until falling_edge(clk);
                restore_ram <= '0';
                assert pc = frozen_pc and d0 = frozen_d0 and ram_word = frozen_ram severity failure;
                for index in saved_state'range loop
                    snapshot_addr <= std_logic_vector(to_unsigned(index, snapshot_addr'length));
                    wait for 1 ns;
                    assert snapshot_data_out = saved_state(index)
                        report "Snapshot word " & integer'image(index) & " differs after restore" severity failure;
                end loop;
                wait until falling_edge(clk);
                snapshot_hold <= '0';
            end if;
            pause_request <= '0';
            wait until falling_edge(clk) and trace_count = TRACE_LENGTH;
            for index in reference'range loop
                assert trace(index) = reference(index)
                    report "Transaction " & integer'image(index) & " changed for pause scenario " & integer'image(scenario)
                    severity failure;
            end loop;
            assert data_writes = reference_writes and ram_word = reference_ram severity failure;
        end loop;

        if TEST_RESTORE then
            report "PASS: TG68K restore after reset during read, write, between accesses and during division";
        else
            report "PASS: TG68K pause/resume during a read, during a write and between transactions";
            report "90 transactions match the uninterrupted run in all three cases";
        end if;
        finish;
    end process;

    process
    begin
        wait for 500 us;
        assert false report "TG68K pause test timed out" severity failure;
    end process;
end architecture;

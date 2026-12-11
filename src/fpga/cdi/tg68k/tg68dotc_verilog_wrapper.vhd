library ieee;
use ieee.std_logic_1164.all;

entity tg68kdotc_verilog_wrapper is
  port (
      clk            : in std_logic;
      nReset         : in std_logic:='1';
      clkena_in      : in std_logic:='1';
      data_in        : in std_logic_vector(15 downto 0);
      IPL            : in std_logic_vector(2 downto 0):="111";
      IPL_autovector : in std_logic:='0';
      addr_out       : out std_logic_vector(31 downto 0);
      berr           : in std_logic:='0';
      FC             : out std_logic_vector(2 downto 0);
      data_write     : out std_logic_vector(15 downto 0);
      busstate       : out std_logic_vector(1 downto 0);
      nWr            : out std_logic;
      nUDS, nLDS     : out std_logic;
      nResetOut      : out std_logic;
      audio_scr_prefetch : in std_logic := '0';
      exec_pc_out    : out std_logic_vector(31 downto 0);
      debug_d0_out   : out std_logic_vector(31 downto 0);
      skipFetch      : out std_logic;
      snapshot_hold     : in std_logic := '0';
      snapshot_write    : in std_logic := '0';
      snapshot_addr     : in std_logic_vector(5 downto 0) := (others => '0');
      snapshot_data_in  : in std_logic_vector(31 downto 0) := (others => '0');
      snapshot_data_out : out std_logic_vector(31 downto 0)
  );
end entity;

architecture themagic of tg68kdotc_verilog_wrapper is
begin

  tg68kdotcinst: entity work.TG68KdotC_Kernel
    port map (
      CPU => "01",
      clk => clk,
      clkena_in => clkena_in,
      nReset => nReset,
      data_in => data_in,
      IPL => IPL,
      IPL_autovector => IPL_autovector,
      addr_out => addr_out,
      berr => berr,
      FC => FC,
      data_write => data_write,
      busstate => busstate,
      nWr => nWr,
      nUDS => nUDS,
      nLDS => nLDS,
      nResetOut => nResetOut,
      audio_scr_prefetch => audio_scr_prefetch,
      exec_pc_out => exec_pc_out,
      debug_d0_out => debug_d0_out,
      skipFetch => skipFetch,
      snapshot_hold => snapshot_hold,
      snapshot_write => snapshot_write,
      snapshot_addr => snapshot_addr,
      snapshot_data_in => snapshot_data_in,
      snapshot_data_out => snapshot_data_out
    );

end architecture;

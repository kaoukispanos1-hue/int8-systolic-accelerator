-------------------------------------------------------------------------------
-- accel_top.vhd : UART <-> command FSM <-> matrix engine (board independent)
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity accel_top is
  generic (
    N         : positive := 4;
    KMAX_LOG2 : positive := 8;
    CLK_HZ    : positive := 50_000_000;
    BAUD      : positive := 115_200
  );
  port (
    clk, rst : in  std_logic;
    uart_rx  : in  std_logic;
    uart_tx  : out std_logic;
    busy     : out std_logic;
    activity : out std_logic;
    cycles   : out unsigned(15 downto 0)
  );
end entity;

architecture rtl of accel_top is
  signal rx_data, tx_data, ld_data, c8 : std_logic_vector(7 downto 0);
  signal rx_valid, rx_ferr, tx_valid, tx_ready : std_logic;
  signal a_we, b_we, relu, start, done : std_logic;
  signal a_row, b_col, rd_i, rd_j : integer range 0 to N-1;
  signal ld_addr : unsigned(KMAX_LOG2-1 downto 0);
  signal k_len : unsigned(KMAX_LOG2 downto 0);
  signal shift : unsigned(4 downto 0);
  signal cyc : unsigned(15 downto 0);
  signal c32 : std_logic_vector(31 downto 0);
begin
  urx : entity work.uart_rx generic map (CLK_HZ, BAUD)
    port map (clk, rst, uart_rx, rx_data, rx_valid, rx_ferr);
  utx : entity work.uart_tx generic map (CLK_HZ, BAUD)
    port map (clk, rst, tx_valid, tx_ready, tx_data, uart_tx);

  cmd : entity work.uart_cmd generic map (N, KMAX_LOG2)
    port map (clk, rst, rx_data, rx_valid, tx_data, tx_valid, tx_ready,
              a_we, b_we, a_row, b_col, ld_addr, ld_data, k_len, shift, relu,
              start, done, cyc, rd_i, rd_j, c32, c8, activity);

  core : entity work.accel_core generic map (N, KMAX_LOG2)
    port map (clk, rst, a_we, a_row, b_we, b_col, ld_addr, ld_data, k_len, shift, relu,
              start, busy, done, cyc, rd_i, rd_j, c32, c8);

  cycles <= cyc;
end architecture;

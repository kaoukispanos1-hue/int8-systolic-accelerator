-------------------------------------------------------------------------------
-- de10lite_accel_top.vhd : the accelerator on the Terasic DE10-Lite
--   UART 115200 8N1: ARDUINO_IO(0) = RX (from USB-UART TX), ARDUINO_IO(1) = TX
--   KEY0 = reset, LEDR0 = busy, LEDR1 = command in progress
--   HEX3..HEX0 = clock cycles used by the last RUN (hex)
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity de10lite_accel_top is
  port (
    MAX10_CLK1_50 : in    std_logic;
    KEY           : in    std_logic_vector(1 downto 0);
    LEDR          : out   std_logic_vector(9 downto 0);
    HEX0, HEX1, HEX2, HEX3, HEX4, HEX5 : out std_logic_vector(7 downto 0);
    ARDUINO_IO    : inout std_logic_vector(15 downto 0)
  );
end entity;

architecture rtl of de10lite_accel_top is
  signal rst_s : std_logic_vector(1 downto 0) := "11";
  signal busy, act : std_logic;
  signal cyc : unsigned(15 downto 0);
  signal tx : std_logic;
begin
  process(MAX10_CLK1_50)
  begin
    if rising_edge(MAX10_CLK1_50) then rst_s <= rst_s(0) & (not KEY(0)); end if;
  end process;

  acc : entity work.accel_top generic map (N => 4, KMAX_LOG2 => 8)
    port map (MAX10_CLK1_50, rst_s(1), ARDUINO_IO(0), tx, busy, act, cyc);

  ARDUINO_IO(0) <= 'Z';
  ARDUINO_IO(1) <= tx;
  ARDUINO_IO(15 downto 2) <= (others => 'Z');
  LEDR <= (0 => busy, 1 => act, others => '0');
  h0 : entity work.hex7seg port map (std_logic_vector(cyc(3 downto 0)),   '0', HEX0);
  h1 : entity work.hex7seg port map (std_logic_vector(cyc(7 downto 4)),   '0', HEX1);
  h2 : entity work.hex7seg port map (std_logic_vector(cyc(11 downto 8)),  '0', HEX2);
  h3 : entity work.hex7seg port map (std_logic_vector(cyc(15 downto 12)), '0', HEX3);
  HEX4 <= (others => '1'); HEX5 <= (others => '1');
end architecture;

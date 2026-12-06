-------------------------------------------------------------------------------
-- uart_tx.vhd : 8N1 UART transmitter
--
--   idle ‾‾‾‾\_____/‾‾‾‾\____ ... ____/‾‾‾‾‾‾‾‾
--            start  d0   d1        d7  stop
--
-- LSB first. Bit time = CLK_HZ / BAUD clocks (rounded to nearest).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_tx is
  generic (
    CLK_HZ : positive := 50_000_000;
    BAUD   : positive := 115_200
  );
  port (
    clk   : in  std_logic;
    rst   : in  std_logic;
    valid : in  std_logic;                        -- byte offered
    ready : out std_logic;                        -- '1' = byte accepted this cycle
    data  : in  std_logic_vector(7 downto 0);
    tx    : out std_logic
  );
end entity;

architecture rtl of uart_tx is
  constant CPB : positive := (CLK_HZ + BAUD/2) / BAUD;
  type state_t is (IDLE, SHIFT);
  signal state : state_t := IDLE;
  signal frame : std_logic_vector(9 downto 0) := (others => '1');   -- stop & data & start
  signal bitn  : integer range 0 to 9 := 0;
  signal cnt   : integer range 0 to CPB-1 := 0;
  signal tx_r  : std_logic := '1';
begin
  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        state <= IDLE; tx_r <= '1';
      else
        case state is
          when IDLE =>
            tx_r <= '1';
            if valid = '1' then
              frame <= '1' & data & '0';
              bitn  <= 0;
              cnt   <= 0;
              state <= SHIFT;
            end if;
          when SHIFT =>
            tx_r <= frame(bitn);
            if cnt = CPB-1 then
              cnt <= 0;
              if bitn = 9 then state <= IDLE; else bitn <= bitn + 1; end if;
            else
              cnt <= cnt + 1;
            end if;
        end case;
      end if;
    end if;
  end process;
  tx    <= tx_r;
  ready <= '1' when state = IDLE and rst = '0' else '0';
end architecture;

-------------------------------------------------------------------------------
-- uart_rx.vhd : 8N1 UART receiver
--
-- 2-flop synchroniser, start bit confirmed at its middle (glitch filter),
-- every data bit sampled at its middle. A 0 stop bit gives frame_err.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity uart_rx is
  generic (
    CLK_HZ : positive := 50_000_000;
    BAUD   : positive := 115_200
  );
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;
    rx        : in  std_logic;                    -- asynchronous pin
    data      : out std_logic_vector(7 downto 0);
    valid     : out std_logic;                    -- 1-cycle pulse per good byte
    frame_err : out std_logic                     -- 1-cycle pulse: stop bit was 0
  );
end entity;

architecture rtl of uart_rx is
  constant CPB : positive := (CLK_HZ + BAUD/2) / BAUD;
  type state_t is (IDLE, START, DATA_BITS, STOP);
  signal state  : state_t := IDLE;
  signal r0, r1 : std_logic := '1';
  signal cnt    : integer range 0 to CPB-1 := 0;
  signal bitn   : integer range 0 to 7 := 0;
  signal sr     : std_logic_vector(7 downto 0) := (others => '0');
  signal valid_r, ferr_r : std_logic := '0';
begin
  process(clk)
  begin
    if rising_edge(clk) then
      r0 <= rx; r1 <= r0;
      valid_r <= '0'; ferr_r <= '0';
      if rst = '1' then
        state <= IDLE;
      else
        case state is
          when IDLE =>
            cnt <= 0;
            if r1 = '0' then state <= START; end if;
          when START =>
            if cnt = CPB/2 - 1 then
              cnt <= 0;
              if r1 = '0' then state <= DATA_BITS; bitn <= 0;
              else state <= IDLE; end if;
            else cnt <= cnt + 1; end if;
          when DATA_BITS =>
            if cnt = CPB-1 then
              cnt <= 0;
              sr  <= r1 & sr(7 downto 1);
              if bitn = 7 then state <= STOP; else bitn <= bitn + 1; end if;
            else cnt <= cnt + 1; end if;
          when STOP =>
            if cnt = CPB-1 then
              cnt <= 0;
              if r1 = '1' then valid_r <= '1'; else ferr_r <= '1'; end if;
              state <= IDLE;
            else cnt <= cnt + 1; end if;
        end case;
      end if;
    end if;
  end process;
  data      <= sr;
  valid     <= valid_r;
  frame_err <= ferr_r;
end architecture;

-------------------------------------------------------------------------------
-- uart_cmd.vhd : byte-level command protocol between a host and accel_core
--
--  cmd  name      payload (host -> FPGA)        reply (FPGA -> host)
--  0x10 SET_K     1 byte: K-1                    ACK
--  0x11 SET_Q     1 byte: shift[4:0], relu[7]    ACK
--  0x20 LOAD_A    N*K bytes, A row-major         ACK
--  0x21 LOAD_B    K*N bytes, B row-major         ACK
--  0x30 RUN       -                              ACK when finished
--  0x40 READ_C32  -                              N*N*4 bytes, C row-major, little-endian
--  0x41 READ_C8   -                              N*N bytes, requantised int8
--  0x50 INFO      -                              N, KMAX_LOG2, VERSION, cycles lo, cycles hi
--  other                                         NAK
--  ACK = 0x06, NAK = 0x15. host/protocol.py implements the host side.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.accel_pkg.all;

entity uart_cmd is
  generic ( N : positive := 4; KMAX_LOG2 : positive := 8 );
  port (
    clk, rst  : in  std_logic;
    rx_data   : in  std_logic_vector(7 downto 0);
    rx_valid  : in  std_logic;
    tx_data   : out std_logic_vector(7 downto 0);
    tx_valid  : out std_logic;
    tx_ready  : in  std_logic;
    -- to accel_core
    a_we, b_we : out std_logic;
    a_row     : out integer range 0 to N-1;
    b_col     : out integer range 0 to N-1;
    ld_addr   : out unsigned(KMAX_LOG2-1 downto 0);
    ld_data   : out std_logic_vector(7 downto 0);
    k_len     : out unsigned(KMAX_LOG2 downto 0);
    shift     : out unsigned(4 downto 0);
    relu      : out std_logic;
    start     : out std_logic;
    done      : in  std_logic;
    cycles    : in  unsigned(15 downto 0);
    rd_i      : out integer range 0 to N-1;
    rd_j      : out integer range 0 to N-1;
    c32       : in  std_logic_vector(31 downto 0);
    c8        : in  std_logic_vector(7 downto 0);
    activity  : out std_logic                        -- for an LED
  );
end entity;

architecture rtl of uart_cmd is
  constant ACK : std_logic_vector(7 downto 0) := x"06";
  constant NAK : std_logic_vector(7 downto 0) := x"15";
  type state_t is (IDLE, GET_K, GET_Q, LOAD, RUN_WAIT, SEND1, SEND_C32, SEND_C8, SEND_INFO);
  signal state : state_t := IDLE;
  signal is_b  : std_logic := '0';
  signal kreg  : unsigned(KMAX_LOG2 downto 0) := to_unsigned(N, KMAX_LOG2 + 1);
  signal sh_r  : unsigned(4 downto 0) := (others => '0');
  signal relu_r : std_logic := '0';
  -- load counters: outer = row (A) or k (B), inner = k (A) or column (B)
  signal li, lj : integer range 0 to 2**KMAX_LOG2 := 0;
  -- send counters
  signal si, sj : integer range 0 to N-1 := 0;
  signal sb     : integer range 0 to 4 := 0;
  signal one    : std_logic_vector(7 downto 0) := ACK;
  signal txv    : std_logic := '0';
  signal txd    : std_logic_vector(7 downto 0) := (others => '0');
  signal start_r, a_we_r, b_we_r : std_logic := '0';
  signal ld_row : integer range 0 to N-1 := 0;
  signal ld_a   : unsigned(KMAX_LOG2-1 downto 0) := (others => '0');
  signal ld_d   : std_logic_vector(7 downto 0) := (others => '0');
begin
  -- the byte currently offered to the transmitter
  tx_mux : process(state, one, c32, c8, sb, cycles)
  begin
    case state is
      when SEND_C32 => txd <= c32(8*sb+7 downto 8*sb);
      when SEND_C8  => txd <= c8;
      when SEND_INFO =>
        case sb is
          when 0 => txd <= std_logic_vector(to_unsigned(N, 8));
          when 1 => txd <= std_logic_vector(to_unsigned(KMAX_LOG2, 8));
          when 2 => txd <= std_logic_vector(to_unsigned(VERSION, 8));
          when 3 => txd <= std_logic_vector(cycles(7 downto 0));
          when others => txd <= std_logic_vector(cycles(15 downto 8));
        end case;
      when others => txd <= one;
    end case;
  end process;
  txv <= '1' when state = SEND1 or state = SEND_C32 or state = SEND_C8 or state = SEND_INFO else '0';

  process(clk)
  begin
    if rising_edge(clk) then
      start_r <= '0'; a_we_r <= '0'; b_we_r <= '0';
      if rst = '1' then
        state <= IDLE;
      else
        case state is
          when IDLE =>
            if rx_valid = '1' then
              li <= 0; lj <= 0; si <= 0; sj <= 0; sb <= 0;
              case rx_data is
                when x"10" => state <= GET_K;
                when x"11" => state <= GET_Q;
                when x"20" => is_b <= '0'; state <= LOAD;
                when x"21" => is_b <= '1'; state <= LOAD;
                when x"30" => start_r <= '1'; state <= RUN_WAIT;
                when x"40" => state <= SEND_C32;
                when x"41" => state <= SEND_C8;
                when x"50" => state <= SEND_INFO;
                when others => one <= NAK; state <= SEND1;
              end case;
            end if;

          when GET_K =>
            if rx_valid = '1' then
              kreg <= resize(unsigned(rx_data), KMAX_LOG2 + 1) + 1;
              one <= ACK; state <= SEND1;
            end if;

          when GET_Q =>
            if rx_valid = '1' then
              sh_r <= unsigned(rx_data(4 downto 0)); relu_r <= rx_data(7);
              one <= ACK; state <= SEND1;
            end if;

          when LOAD =>
            if rx_valid = '1' then
              ld_d <= rx_data;
              if is_b = '0' then                     -- A: li = row, lj = k
                ld_row <= li; ld_a <= to_unsigned(lj, KMAX_LOG2); a_we_r <= '1';
                if lj = to_integer(kreg) - 1 then
                  lj <= 0;
                  if li = N-1 then one <= ACK; state <= SEND1; else li <= li + 1; end if;
                else lj <= lj + 1; end if;
              else                                   -- B: li = k, lj = column
                ld_row <= lj; ld_a <= to_unsigned(li, KMAX_LOG2); b_we_r <= '1';
                if lj = N-1 then
                  lj <= 0;
                  if li = to_integer(kreg) - 1 then one <= ACK; state <= SEND1; else li <= li + 1; end if;
                else lj <= lj + 1; end if;
              end if;
            end if;

          when RUN_WAIT =>
            if done = '1' then one <= ACK; state <= SEND1; end if;

          when SEND1 =>
            if tx_ready = '1' then state <= IDLE; end if;

          when SEND_C32 =>
            if tx_ready = '1' then
              if sb = 3 then
                sb <= 0;
                if sj = N-1 then
                  sj <= 0;
                  if si = N-1 then state <= IDLE; else si <= si + 1; end if;
                else sj <= sj + 1; end if;
              else sb <= sb + 1; end if;
            end if;

          when SEND_C8 =>
            if tx_ready = '1' then
              if sj = N-1 then
                sj <= 0;
                if si = N-1 then state <= IDLE; else si <= si + 1; end if;
              else sj <= sj + 1; end if;
            end if;

          when SEND_INFO =>
            if tx_ready = '1' then
              if sb = 4 then state <= IDLE; else sb <= sb + 1; end if;
            end if;
        end case;
      end if;
    end if;
  end process;

  tx_data  <= txd;
  tx_valid <= txv;
  a_we <= a_we_r; b_we <= b_we_r;
  a_row <= ld_row; b_col <= ld_row;
  ld_addr <= ld_a; ld_data <= ld_d;
  k_len <= kreg; shift <= sh_r; relu <= relu_r;
  start <= start_r;
  rd_i <= si; rd_j <= sj;
  activity <= '0' when state = IDLE else '1';
end architecture;

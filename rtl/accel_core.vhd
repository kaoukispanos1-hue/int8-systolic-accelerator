-------------------------------------------------------------------------------
-- accel_core.vhd : int8 matrix-multiply engine, C(NxN) = A(NxK) x B(KxN)
--
--   A is stored as N row banks    (bank i, address k = A(i,k))
--   B is stored as N column banks (bank j, address k = B(k,j))
--
-- The skew the systolic array needs is produced by ADDRESSING, not by shift
-- registers: at run step c, row bank i is read at address c - i and column
-- bank j at c - j. Out-of-range addresses feed zeros (they add nothing).
-- One run takes K + 2N - 2 array steps plus a few cycles of overhead.
--
-- Results: 32-bit accumulators (exact for any K <= 2^16), readable one at a
-- time through rd_i / rd_j, either raw (c32) or requantised to int8 (c8):
--   c8 = saturate_int8( relu?( round_half_up(acc / 2^shift) ) )
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.accel_pkg.all;

entity accel_core is
  generic (
    N         : positive := 8;
    KMAX_LOG2 : positive := 8                       -- K up to 256
  );
  port (
    clk, rst  : in  std_logic;
    -- operand loading (one byte per cycle)
    a_we      : in  std_logic;
    a_row     : in  integer range 0 to N-1;
    b_we      : in  std_logic;
    b_col     : in  integer range 0 to N-1;
    ld_addr   : in  unsigned(KMAX_LOG2-1 downto 0);  -- k
    ld_data   : in  std_logic_vector(7 downto 0);
    -- configuration
    k_len     : in  unsigned(KMAX_LOG2 downto 0);    -- 1 .. 2^KMAX_LOG2
    shift     : in  unsigned(4 downto 0);
    relu      : in  std_logic;
    -- control
    start     : in  std_logic;
    busy      : out std_logic;
    done      : out std_logic;
    cycles    : out unsigned(15 downto 0);           -- clocks of the last run
    -- result readout
    rd_i      : in  integer range 0 to N-1;
    rd_j      : in  integer range 0 to N-1;
    c32       : out std_logic_vector(31 downto 0);
    c8        : out std_logic_vector(7 downto 0)
  );
end entity;

architecture rtl of accel_core is
  type state_t is (IDLE, CLEAR, RUN, FLUSH, FIN);
  signal state : state_t := IDLE;
  signal c     : integer range 0 to 2**KMAX_LOG2 + 2*N := 0;
  signal steps : integer range 0 to 2**KMAX_LOG2 + 2*N := 0;
  signal klen_i : integer range 0 to 2**KMAX_LOG2 := 1;
  signal cyc   : unsigned(15 downto 0) := (others => '0');

  type addr_vec is array (0 to N-1) of unsigned(KMAX_LOG2-1 downto 0);
  type data_vec is array (0 to N-1) of std_logic_vector(7 downto 0);
  signal raddr  : addr_vec;
  signal a_q, b_q : data_vec;
  signal valid_d : std_logic_vector(0 to N-1) := (others => '0');  -- row i / col i in range
  signal run_d  : std_logic := '0';

  signal clr, en : std_logic := '0';
  signal a_left, b_top : s8_vec_t(0 to N-1);
  signal acc : acc_mat_t(0 to N-1, 0 to N-1);
  signal done_r : std_logic := '0';
begin
  klen_i <= to_integer(k_len);

  ---------------------------------------------------------------------------
  -- operand banks
  ---------------------------------------------------------------------------
  banks : for i in 0 to N-1 generate
    signal a_wen, b_wen : std_logic;
  begin
    a_wen <= '1' when a_we = '1' and a_row = i else '0';
    b_wen <= '1' when b_we = '1' and b_col = i else '0';
    -- the skew: bank i is read i steps "late"
    raddr(i) <= to_unsigned((c - i) mod 2**KMAX_LOG2, KMAX_LOG2) when c >= i
                else (others => '0');
    abank : entity work.sdp_ram generic map (KMAX_LOG2, 8)
      port map (clk, a_wen, ld_addr, ld_data, raddr(i), a_q(i));
    bbank : entity work.sdp_ram generic map (KMAX_LOG2, 8)
      port map (clk, b_wen, ld_addr, ld_data, raddr(i), b_q(i));
    -- zero outside 0 <= c-i < K (registered to line up with the RAM output)
    a_left(i) <= signed(a_q(i)) when valid_d(i) = '1' else (others => '0');
    b_top(i)  <= signed(b_q(i)) when valid_d(i) = '1' else (others => '0');
  end generate;

  arr : entity work.systolic_array generic map (N)
    port map (clk, clr, en, a_left, b_top, acc);

  clr <= '1' when state = CLEAR else '0';
  en  <= run_d;

  ---------------------------------------------------------------------------
  -- run control
  ---------------------------------------------------------------------------
  process(clk)
  begin
    if rising_edge(clk) then
      done_r <= '0';
      run_d  <= '0';
      if rst = '1' then
        state <= IDLE; valid_d <= (others => '0');
      else
        if state = RUN then
          run_d <= '1';
          for i in 0 to N-1 loop
            if c >= i and c - i < klen_i then valid_d(i) <= '1'; else valid_d(i) <= '0'; end if;
          end loop;
        else
          valid_d <= (others => '0');
        end if;

        case state is
          when IDLE =>
            if start = '1' then
              steps <= klen_i + 2*N - 2;
              cyc   <= (others => '0');
              state <= CLEAR;
            end if;
          when CLEAR =>
            c <= 0;
            cyc <= cyc + 1;
            state <= RUN;
          when RUN =>
            cyc <= cyc + 1;
            if c = steps - 1 then state <= FLUSH; else c <= c + 1; end if;
          when FLUSH =>                               -- last enabled array step
            cyc <= cyc + 1;
            state <= FIN;
          when FIN =>
            done_r <= '1';
            state  <= IDLE;
        end case;
      end if;
    end if;
  end process;

  busy   <= '0' when state = IDLE else '1';
  done   <= done_r;
  cycles <= cyc;

  ---------------------------------------------------------------------------
  -- readout + requantisation of the selected element
  ---------------------------------------------------------------------------
  readout : process(rd_i, rd_j, acc, shift, relu)
    variable v : signed(ACC_W downto 0);
    variable s : natural range 0 to 31;
  begin
    v := resize(acc(rd_i, rd_j), ACC_W + 1);
    s := to_integer(shift);
    if s > 0 then
      v := shift_right(v + shift_left(to_signed(1, ACC_W + 1), s - 1), s);
    end if;
    if relu = '1' and v < 0 then v := (others => '0'); end if;
    if v > 127 then c8 <= x"7F";
    elsif v < -128 then c8 <= x"80";
    else c8 <= std_logic_vector(v(7 downto 0));
    end if;
    c32 <= std_logic_vector(acc(rd_i, rd_j));
  end process;
end architecture;

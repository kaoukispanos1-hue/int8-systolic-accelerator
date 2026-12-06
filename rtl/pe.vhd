-------------------------------------------------------------------------------
-- pe.vhd : processing element of an OUTPUT-STATIONARY systolic array
--
--            b_in (from above)
--              |
--   a_in --> [ acc += a*b ] --> a_out (to the right)
--              |
--            b_out (to below)
-- Every enabled clock: pass a right, pass b down, accumulate a*b.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.accel_pkg.all;

entity pe is
  port (
    clk, clr, en : in  std_logic;
    a_in, b_in   : in  s8_t;
    a_out, b_out : out s8_t;
    acc          : out acc_t
  );
end entity;

architecture rtl of pe is
  signal a_r, b_r : s8_t  := (others => '0');
  signal acc_r    : acc_t := (others => '0');
begin
  process(clk)
  begin
    if rising_edge(clk) then
      if clr = '1' then
        a_r <= (others => '0'); b_r <= (others => '0'); acc_r <= (others => '0');
      elsif en = '1' then
        a_r   <= a_in;
        b_r   <= b_in;
        acc_r <= acc_r + resize(a_in * b_in, ACC_W);
      end if;
    end if;
  end process;
  a_out <= a_r;
  b_out <= b_r;
  acc   <= acc_r;
end architecture;

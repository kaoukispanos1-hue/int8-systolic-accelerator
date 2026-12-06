-------------------------------------------------------------------------------
-- systolic_array.vhd : N x N grid of PEs (output stationary)
-- Inputs must arrive skewed: row i delayed by i steps, column j by j steps.
-- Then PE(i,j) accumulates C(i,j) = sum_k A(i,k) * B(k,j).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.accel_pkg.all;

entity systolic_array is
  generic ( N : positive := 4 );
  port (
    clk, clr, en : in  std_logic;
    a_left       : in  s8_vec_t(0 to N-1);
    b_top        : in  s8_vec_t(0 to N-1);
    c            : out acc_mat_t(0 to N-1, 0 to N-1)
  );
end entity;

architecture rtl of systolic_array is
  type wire_h_t is array (0 to N-1, 0 to N) of s8_t;
  type wire_v_t is array (0 to N, 0 to N-1) of s8_t;
  signal a_h : wire_h_t;
  signal b_v : wire_v_t;
begin
  edges : for k in 0 to N-1 generate
    a_h(k, 0) <= a_left(k);
    b_v(0, k) <= b_top(k);
  end generate;
  rows : for i in 0 to N-1 generate
    cols : for j in 0 to N-1 generate
      u_pe : entity work.pe
        port map (clk => clk, clr => clr, en => en,
                  a_in => a_h(i, j), b_in => b_v(i, j),
                  a_out => a_h(i, j+1), b_out => b_v(i+1, j), acc => c(i, j));
    end generate;
  end generate;
end architecture;

-------------------------------------------------------------------------------
-- accel_pkg.vhd : types and constants shared by the accelerator
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package accel_pkg is
  subtype s8_t is signed(7 downto 0);
  type s8_vec_t is array (natural range <>) of s8_t;
  constant ACC_W : positive := 32;
  subtype acc_t is signed(ACC_W-1 downto 0);
  type acc_mat_t is array (natural range <>, natural range <>) of acc_t;
  constant VERSION : natural := 1;
end package;

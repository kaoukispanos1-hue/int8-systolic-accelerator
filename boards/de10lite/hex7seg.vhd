-------------------------------------------------------------------------------
-- hex7seg.vhd : 4-bit hex digit -> DE10-Lite 7-segment (active LOW)
-- seg(6..0) = g f e d c b a, seg(7) = decimal point
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity hex7seg is
  port (
    hex : in  std_logic_vector(3 downto 0);
    dp  : in  std_logic;                       -- '1' = decimal point on
    seg : out std_logic_vector(7 downto 0)
  );
end entity;

architecture rtl of hex7seg is
  signal s : std_logic_vector(6 downto 0);     -- active HIGH, gfedcba
begin
  with hex select s <=
    "0111111" when x"0", "0000110" when x"1", "1011011" when x"2",
    "1001111" when x"3", "1100110" when x"4", "1101101" when x"5",
    "1111101" when x"6", "0000111" when x"7", "1111111" when x"8",
    "1101111" when x"9", "1110111" when x"A", "1111100" when x"B",
    "0111001" when x"C", "1011110" when x"D", "1111001" when x"E",
    "1110001" when others;
  seg <= not (dp & s);
end architecture;

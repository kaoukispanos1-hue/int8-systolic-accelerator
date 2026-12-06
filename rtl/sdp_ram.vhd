-------------------------------------------------------------------------------
-- sdp_ram.vhd : simple dual-port RAM, synchronous read (infers M9K / BRAM)
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sdp_ram is
  generic ( ADDR_W : positive := 8; DATA_W : positive := 8 );
  port (
    clk   : in  std_logic;
    we    : in  std_logic;
    waddr : in  unsigned(ADDR_W-1 downto 0);
    wdata : in  std_logic_vector(DATA_W-1 downto 0);
    raddr : in  unsigned(ADDR_W-1 downto 0);
    rdata : out std_logic_vector(DATA_W-1 downto 0)
  );
end entity;

architecture rtl of sdp_ram is
  type mem_t is array (0 to 2**ADDR_W-1) of std_logic_vector(DATA_W-1 downto 0);
  signal mem : mem_t := (others => (others => '0'));
begin
  process(clk)
  begin
    if rising_edge(clk) then
      if we = '1' then mem(to_integer(waddr)) <= wdata; end if;
      rdata <= mem(to_integer(raddr));
    end if;
  end process;
end architecture;

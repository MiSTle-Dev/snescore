-- Run from the repository root with GHDL --std=08 -fsynopsys after analyzing
-- src/mistle_nano20k/config.vhd, src/spram.vhd, src/dpram.vhd and src/chip/DSP/DSPn.vhd.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.std_logic_textio.all;
use std.textio.all;

entity dspn_rom_tb is end entity;

architecture test of dspn_rom_tb is
    constant ROM_FILE : string := "src/chip/DSP/dsp11b23410_d.hex";
    constant ROM_SIZE : positive := 7168;
    signal clk : std_logic := '0';
    signal addr : std_logic_vector(12 downto 0) := (others => '0');
    signal q : std_logic_vector(15 downto 0);
begin
    dut : entity work.DSPnPackedROM
        generic map (ROM_FILE, ROM_SIZE)
        port map (clk, addr, q);

    process
        file reference : text open read_mode is ROM_FILE;
        variable row : line;
        variable expected, previous : std_logic_vector(15 downto 0);
    begin
        -- Sequential reads cover every alias and both ends of every page.
        for i in 0 to ROM_SIZE - 1 loop
            readline(reference, row);
            hread(row, expected);
            addr <= std_logic_vector(to_unsigned(i, addr'length));
            wait for 5 ns;
            assert i = 0 or q = previous
                report "Output changed before the clock at word " & integer'image(i)
                severity failure;
            clk <= '1';
            wait for 5 ns;
            assert q = expected
                report "DSP data word " & integer'image(i) & " expected " &
                       to_hstring(expected) & " got " & to_hstring(q)
                severity failure;
            previous := expected;
            clk <= '0';
        end loop;
        assert endfile(reference) report "Unexpected extra DSP data" severity failure;
        report "PASS all 7168 DSP data ROM words and synchronous read timing";
        wait;
    end process;
end architecture;

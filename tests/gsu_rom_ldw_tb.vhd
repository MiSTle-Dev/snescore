-- Compile with GHDL --std=08 -frelaxed-rules -fsynopsys after the board config,
-- dpram_difclk.vhd, GSU_PKG.vhd and GSU.vhd.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.GSU_PKG.all;

entity gsu_rom_ldw_tb is end entity;

architecture test of gsu_rom_ldw_tb is
    subtype byte_t is std_logic_vector(7 downto 0);
    type scenario_t is (no_stall, late_rom, late_ram);
    signal clk, rst_n, wr : std_logic := '0';
    signal irq_n, ram_ce_n, ram_we_n, rom_done, ram_done : std_logic;
    signal addr : std_logic_vector(23 downto 0) := (others => '0');
    signal rom_a : std_logic_vector(20 downto 0);
    signal ram_a : std_logic_vector(16 downto 0);
    signal di, rom_di, ram_di : byte_t := x"00";
    signal scenario : scenario_t := no_stall;
begin
    dut: entity work.GSU port map (
        CLK => clk, RST_N => rst_n, ENABLE => '1',
        ADDR => addr, DI => di, DO => open, RD_N => wr, WR_N => not wr,
        SYSCLKF_CE => wr, SYSCLKR_CE => '0', TURBO => '0', FASTROM => '1',
        IRQ_N => irq_n, ROM_A => rom_a, ROM_DI => rom_di, ROM_RD_N => open,
        ROM_DONE => rom_done, RAM_A => ram_a, RAM_DI => ram_di, RAM_DO => open,
        RAM_WE_N => ram_we_n, RAM_CE_N => ram_ce_n, RAM_DONE => ram_done,
        GSU_RAM_ACCESS_O => open, GSU_ROM_ACCESS_O => open, GSU_ROM_CE_N => open
    );

    -- LDW (R1), then STOP. Insert INC R0 in the stalled cases to check
    -- that the next opcode is consumed exactly once, after both reads.
    rom_di <= x"00" when rom_done = '0' else
              x"41" when rom_a = 21x"0" else
              x"D0" when rom_a = 21x"1" and scenario /= no_stall else x"00";
    ram_di <= x"00" when ram_done = '0' else
              x"58" when ram_a = 17x"2" else x"59";

    process
        alias en is << signal .gsu_rom_ldw_tb.dut.EN : std_logic >>;
        alias regs is << signal .gsu_rom_ldw_tb.dut.R : Reg_t >>;
        procedure tick is
        begin
            wait for 5 ns;
            clk <= '1';
            wait for 5 ns;
            clk <= '0';
            wait for 1 ns;
        end procedure;
        procedure write_reg(a : natural; value : byte_t) is
        begin
            addr <= std_logic_vector(to_unsigned(a, 24));
            di <= value;
            wr <= '1';
            tick;
            wr <= '0';
        end procedure;
        variable cycles : natural;
        variable overlap : boolean;
    begin
        for speed in 0 to 1 loop
            for test_case in scenario_t loop
                scenario <= test_case;
                rst_n <= '0';
                rom_done <= '1';
                ram_done <= '1';
                tick;
                rst_n <= '1';
                write_reg(16#3002#, x"02");
                write_reg(16#3003#, x"00");
                write_reg(16#3039#, std_logic_vector(to_unsigned(speed, 8)));
                write_reg(16#303A#, x"18");
                write_reg(16#301E#, x"00");
                write_reg(16#301F#, x"80");

                cycles := 0;
                overlap := false;
                for i in 1 to 100 loop
                    if test_case = late_rom and rom_a = 21x"1" and cycles < 20 then
                        rom_done <= '0';
                    else
                        rom_done <= '1';
                    end if;
                    if test_case = late_ram and cycles < 20 then
                        ram_done <= '0';
                    else
                        ram_done <= '1';
                    end if;
                    wait for 1 ns;
                    if ram_ce_n = '0' then
                        assert ram_we_n = '1' and (ram_a = 17x"2" or ram_a = 17x"3")
                            report "Unexpected LDW access" severity failure;
                        overlap := overlap or rom_done = '0';
                    end if;
                    if en = '1' then cycles := cycles + 1; end if;
                    tick;
                    exit when irq_n = '0';
                end loop;
                assert irq_n = '0' report "STOP timed out" severity failure;
                if test_case = no_stall then
                    assert regs(0) = x"5958" and regs(15) = x"8003" severity failure;
                    assert cycles = 13 + 8 * speed
                        report "LDW / STOP took " & integer'image(cycles) & " cycles" severity failure;
                else
                    assert regs(0) = x"5959" and regs(15) = x"8004" severity failure;
                    assert test_case /= late_rom or overlap
                        report "LDW waited for the next opcode" severity failure;
                end if;
            end loop;
        end loop;
        report "PASS ROM LDW timing and independent ROM/RAM stalls at both speeds";
        wait;
    end process;
end architecture;

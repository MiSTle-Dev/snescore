-- Compile with GHDL --std=08 -frelaxed-rules -fsynopsys after the board config,
-- dpram_difclk.vhd, GSU_PKG.vhd and GSU.vhd.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity gsu_cache_tb is end entity;

architecture test of gsu_cache_tb is
    subtype byte_t is std_logic_vector(7 downto 0);
    type line_t is array (0 to 15) of byte_t;
    -- IBT R0,#$41 / INC R0 / STOP. Check the unused bytes via MMIO too.
    constant code : line_t := (
        x"A0", x"41", x"D0", x"00", x"01", x"15", x"26", x"37",
        x"48", x"59", x"6A", x"7B", x"8C", x"9D", x"AE", x"BF"
    );
    signal clk, rst_n, wr, done : std_logic := '0';
    signal irq_n, rom_ce_n, ram_ce_n : std_logic;
    signal addr : std_logic_vector(23 downto 0) := (others => '0');
    signal rom_a : std_logic_vector(20 downto 0);
    signal ram_a : std_logic_vector(16 downto 0);
    signal di, dout, rom_data, ram_data : byte_t := x"00";
begin
    dut: entity work.GSU port map (
        CLK => clk, RST_N => rst_n, ENABLE => '1',
        ADDR => addr, DI => di, DO => dout, RD_N => wr, WR_N => not wr,
        SYSCLKF_CE => wr, SYSCLKR_CE => '0', TURBO => '0', FASTROM => '1',
        IRQ_N => irq_n, ROM_A => rom_a, ROM_DI => rom_data, ROM_RD_N => open,
        ROM_DONE => done, RAM_A => ram_a, RAM_DI => ram_data, RAM_DO => open,
        RAM_WE_N => open, RAM_CE_N => ram_ce_n, RAM_DONE => done,
        GSU_RAM_ACCESS_O => open, GSU_ROM_ACCESS_O => open, GSU_ROM_CE_N => rom_ce_n
    );

    process
        procedure tick is
        begin
            wait for 4 ns;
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
        procedure check_byte(a : natural; expected : byte_t) is
        begin
            addr <= std_logic_vector(to_unsigned(a, 24));
            tick;
            assert dout = expected report "At $" & to_hstring(addr) &
                " expected " & to_hstring(expected) & " got " & to_hstring(dout) severity failure;
        end procedure;
        variable base : natural;
    begin
        for speed in 0 to 1 loop
            for use_ram in boolean loop
                rst_n <= '0';
                tick;
                rst_n <= '1';
                base := 0;
                if use_ram then base := 16#1F0#; end if;
                -- Seed the line with NOPs, then invalidate it by writing PBR.
                for i in code'range loop
                    write_reg(16#3100# + base + i, x"01");
                end loop;
                check_byte(16#3100# + base, x"01");
                if use_ram then write_reg(16#3034#, x"70");
                else write_reg(16#3034#, x"00"); end if;
                write_reg(16#3039#, std_logic_vector(to_unsigned(speed, 8)));
                write_reg(16#303A#, x"18");
                write_reg(16#301E#, std_logic_vector(to_unsigned(base mod 256, 8)));
                write_reg(16#301F#, std_logic_vector(to_unsigned(base / 256, 8)));

                for i in code'range loop
                    -- Eleven wait clocks plus one DONE clock keeps the response
                    -- on the enabled half-speed phase. Data arrives after the
                    -- falling edge, just before the rising edge advances the fill.
                    for j in 1 to 11 loop tick; end loop;
                    if use_ram then
                        assert ram_ce_n = '0' and unsigned(ram_a) = base + i severity failure;
                        ram_data <= code(i);
                    else
                        assert rom_ce_n = '0' and unsigned(rom_a) = base + i severity failure;
                        rom_data <= code(i);
                    end if;
                    done <= '1';
                    tick;
                    done <= '0';
                end loop;
                for j in 1 to 32 loop
                    tick;
                    exit when irq_n = '0';
                end loop;
                assert irq_n = '0' report "Cached program did not stop" severity failure;
                check_byte(16#3000#, x"42");
                for i in code'range loop
                    check_byte(16#3100# + base + i, code(i));
                end loop;
            end loop;
        end loop;
        report "PASS GSU ROM/RAM cache fills and MMIO at both speeds";
        wait;
    end process;
end architecture;

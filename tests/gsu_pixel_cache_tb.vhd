-- Compile with GHDL --std=08 -frelaxed-rules -fsynopsys after the board config,
-- dpram_difclk.vhd, GSU_PKG.vhd and GSU.vhd.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity gsu_pixel_cache_tb is end entity;

architecture test of gsu_pixel_cache_tb is
    subtype byte_t is std_logic_vector(7 downto 0);
    type program_t is array (0 to 31) of byte_t;
    type scenario_t is (full_row, immediate_stop, partial_row, two_rows, read_pixel);
    signal clk, rst_n, wr, done : std_logic := '0';
    signal irq_n, ram_ce_n, ram_we_n : std_logic;
    signal addr : std_logic_vector(23 downto 0) := (others => '0');
    signal ram_a : std_logic_vector(16 downto 0);
    signal di, dout, ram_di, ram_do : byte_t := x"00";
begin
    dut: entity work.GSU port map (
        CLK => clk, RST_N => rst_n, ENABLE => '1',
        ADDR => addr, DI => di, DO => dout, RD_N => wr, WR_N => not wr,
        SYSCLKF_CE => wr, SYSCLKR_CE => '0', TURBO => '0', FASTROM => '1',
        IRQ_N => irq_n, ROM_A => open, ROM_DI => x"00", ROM_RD_N => open,
        ROM_DONE => '1', RAM_A => ram_a, RAM_DI => ram_di, RAM_DO => ram_do,
        RAM_WE_N => ram_we_n, RAM_CE_N => ram_ce_n, RAM_DONE => done,
        GSU_RAM_ACCESS_O => open, GSU_ROM_ACCESS_O => open, GSU_ROM_CE_N => open
    );

    process
        alias en is << signal .gsu_pixel_cache_tb.dut.EN : std_logic >>;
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
        procedure transfer(a : natural; we_n : std_logic; data : byte_t) is
        begin
            for i in 1 to 64 loop
                exit when ram_ce_n = '0' or irq_n = '0';
                tick;
            end loop;
            -- Stall each transfer long enough to fill PC0 again during a write.
            for i in 1 to 24 loop
                assert irq_n = '1' report "STOP before pixel flush completed" severity failure;
                assert ram_ce_n = '0' and unsigned(ram_a) = a and ram_we_n = we_n
                    report "Unexpected pixel RAM access at $" & to_hstring(ram_a) severity failure;
                assert we_n = '1' or ram_do = data
                    report "Expected $" & to_hstring(data) & " got $" & to_hstring(ram_do) severity failure;
                tick;
            end loop;
            ram_di <= data;
            done <= '1';
            for i in 1 to 2 loop
                tick;
                exit when ram_ce_n = '1' or unsigned(ram_a) /= a or ram_we_n /= we_n;
            end loop;
            done <= '0';
        end procedure;
        variable code : program_t;
        variable cycles : natural;
    begin
        for speed in 0 to 1 loop
            for scenario in scenario_t loop
                rst_n <= '0';
                tick;
                rst_n <= '1';
                write_reg(16#3039#, std_logic_vector(to_unsigned(speed, 8)));
                write_reg(16#303A#, x"18"); -- 2 bpp, RAM and ROM enabled
                -- IBT R0,#3 / COLOR / eight PLOTs / NOP / STOP
                code := (0 => x"A0", 1 => x"03", 2 => x"4E", 3 to 10 => x"4C", others => x"01");
                code(12) := x"00";
                case scenario is
                    when full_row => null;
                    when immediate_stop => code(11) := x"00";
                    when partial_row =>
                        -- Start at x=7. A single PLOT crosses the tile boundary.
                        write_reg(16#3002#, x"07");
                        write_reg(16#3003#, x"00");
                        code(4 to 5) := (x"01", x"00");
                    when two_rows =>
                        -- Switch to color 1 while the first row is still pending.
                        code(11 to 13) := (x"A0", x"01", x"4E");
                        code(14 to 21) := (others => x"4C");
                        code(23) := x"00";
                    when read_pixel =>
                        code(11 to 13) := (x"3D", x"4C", x"00"); -- ALT1 / RPIX / STOP
                end case;
                for i in code'range loop
                    write_reg(16#3100# + i, code(i));
                end loop;
                write_reg(16#301E#, x"00");
                write_reg(16#301F#, x"00");

                -- The NOP after the last PLOT must start the flush on an idle bus.
                if scenario = full_row or scenario = partial_row then
                    cycles := 0;
                    for i in 1 to 32 loop
                        exit when ram_ce_n = '0';
                        if en = '1' then cycles := cycles + 1; end if;
                        tick;
                    end loop;
                    -- Pipeline fill, IBT (2), COLOR, one or eight PLOTs, NOP.
                    assert (scenario = full_row and cycles = 13) or
                           (scenario = partial_row and cycles = 6)
                        report "Pixel flush started after " & integer'image(cycles) & " cycles" severity failure;
                end if;

                if scenario = partial_row then
                    transfer(0, '1', x"80");
                    transfer(0, '0', x"81");
                    transfer(1, '1', x"00");
                    transfer(1, '0', x"01");
                elsif scenario /= immediate_stop then
                    transfer(0, '0', x"FF");
                    transfer(1, '0', x"FF");
                    if scenario = two_rows then
                        transfer(16#100#, '0', x"FF");
                        transfer(16#101#, '0', x"00");
                    elsif scenario = read_pixel then
                        transfer(16#100#, '1', x"80");
                        transfer(16#101#, '1', x"00");
                    end if;
                end if;

                for i in 1 to 32 loop
                    assert ram_ce_n = '1' report "Unexpected extra RAM access" severity failure;
                    exit when irq_n = '0';
                    tick;
                end loop;
                assert irq_n = '0' report "STOP timed out" severity failure;
                if scenario = read_pixel then
                    addr <= x"003000";
                    tick;
                    assert dout = x"01" report "Incorrect RPIX result" severity failure;
                end if;
            end loop;
        end loop;
        report "PASS GSU pixel cache flushes and stalled RPIX at both speeds";
        wait;
    end process;
end architecture;

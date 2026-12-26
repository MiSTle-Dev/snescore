// iverilog -g2012 -i -I src/icepi-zero -s mistle_gsu_turbo_tb -o /tmp/mistle_turbo src/snestang_top.v src/main.v src/mistle/{companion,mcu_spi,sysctrl}.v tests/mistle_gsu_turbo_tb.sv
// (cd src/mistle && vvp /tmp/mistle_turbo)
module mistle_gsu_turbo_tb;
  reg clk = 0;
  reg resetn = 0;
  reg ss = 0;
  reg running = 0;
  reg sclk = 0;
  reg din = 0;
  always #5 clk = ~clk;

  snestang_top dut (
`ifdef MCU_ALT
      .spi_csn (ss),
      .spi_sclk(sclk),
      .spi_dat (din),
`endif
      .mcu_ss  (ss),
      .mcu_clk (sclk),
      .mcu_din (din)
  );

  task automatic send_byte(input [7:0] value);
    for (integer i = 7; i >= 0; i = i - 1) begin
      din  = value[i];
      sclk = 1;
      repeat (2) @(negedge clk);
      sclk = 0;
      repeat (2) @(negedge clk);
    end
  endtask

  task automatic set_option(input [7:0] id, input [7:0] value);
    ss = 0;
    repeat (3) @(negedge clk);
    send_byte(0);  // system control
    send_byte(4);  // set config
    send_byte(id);
    send_byte(value);
    repeat (4) @(negedge clk);
    ss = 1;
    repeat (3) @(negedge clk);
  endtask

  initial begin
    force dut.mclk = clk;
    force dut.resetn = resetn;
    force dut.iosys_resetn = resetn;
    @(negedge clk);
    ss = 1;
    repeat (3) @(negedge clk);
    if ({dut.main.GSU_TURBO, dut.snes_resetn} !== 2'b00) $fatal(1, "Power-on state");
    resetn = 1;
    set_option("R", 0);
    if (dut.snes_resetn !== 1) $fatal(1, "Reset release");
    running = 1;
    set_option("T", 1);
    if (dut.main.GSU_TURBO !== dut.USE_GSU) $fatal(1, "Wrong Turbo state");
    set_option("S", 0);
    if (dut.main.GSU_TURBO !== dut.USE_GSU) $fatal(1, "Button setting changed Turbo");
    set_option("T", 0);
    if (dut.main.GSU_TURBO !== 0) $fatal(1, "Turbo off");
    $display("PASS MiSTle live GSU Turbo, USE_GSU=%0d", dut.USE_GSU);
    $finish;
  end

  always @(negedge clk) if (running && dut.snes_resetn !== 1) $fatal(1, "Live settings reset the SNES");
endmodule

// @formatter: verible

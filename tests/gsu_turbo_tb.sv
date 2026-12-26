// iverilog -g2012 -i -I src/primer25k/ds_controller -s gsu_turbo_tb -o /tmp/gsu_turbo src/snestang_top.v src/main.v src/iosys/iosys_serv.v tests/gsu_turbo_tb.sv && vvp /tmp/gsu_turbo
module gsu_turbo_tb;
  reg        clk = 0;
  reg        resetn = 0;
  reg [31:0] data = 0;
  reg [ 3:0] sel = 0;
  reg        we = 0;
  reg        stb = 0;
  always #5 clk = ~clk;

  snestang_top dut ();

  task automatic control(input [31:0] value, input [3:0] lanes, input write_enable);
    data = value;
    sel  = lanes;
    we   = write_enable;
    stb  = 1;
    @(negedge clk);
    if (dut.iosys.wb_ext_ack !== 1) $fatal(1, "Missing loader ACK");
    stb = 0;
  endtask

  initial begin
    force dut.mclk = clk;
    force dut.iosys_resetn = resetn;
    force dut.iosys.wb_ext_adr = 32'h40000030;
    force dut.iosys.wb_ext_dat = data;
    force dut.iosys.wb_ext_sel = sel;
    force dut.iosys.wb_ext_we = we;
    force dut.iosys.wb_ext_stb = stb;
    @(negedge clk);
    if ({dut.loading, dut.main.GSU_TURBO} !== 2'b00) $fatal(1, "Reset failed");
    resetn = 1;
    control(1, 4'hf, 1);
    if ({dut.loading, dut.main.GSU_TURBO} !== 2'b10) $fatal(1, "Load start failed");
    @(negedge clk);
    control(2, 4'hf, 1);
    if ({dut.loading, dut.main.GSU_TURBO, dut.snes_resetn} !== 3'b010)
      $fatal(1, "Turbo must be set before SNES reset releases");
    control(0, 4'he, 1);
    control(0, 4'hf, 0);
    if ({dut.main.GSU_TURBO, dut.snes_resetn} !== 2'b11) $fatal(1, "Read or masked write changed Turbo");
    control(0, 4'hf, 1);
    if ({dut.loading, dut.main.GSU_TURBO, dut.snes_resetn} !== 3'b001) $fatal(1, "Live Turbo disable failed");
    control(2, 4'hf, 1);
    if ({dut.loading, dut.main.GSU_TURBO, dut.snes_resetn} !== 3'b011) $fatal(1, "Live Turbo enable failed");
    @(negedge clk);
    if (dut.snes_resetn !== 1) $fatal(1, "Live Turbo reset the SNES");
    control(1, 4'h1, 1);
    control(0, 4'h1, 1);
    if ({dut.loading, dut.main.GSU_TURBO} !== 2'b00) $fatal(1, "Legacy load failed");
    control(2, 4'h1, 1);
    resetn = 0;
    @(negedge clk);
    if (dut.main.GSU_TURBO !== 0) $fatal(1, "Turbo survived reset");
    $display("PASS SERV GSU Turbo control and SNES reset sequencing");
    $finish;
  end
endmodule

// @formatter: verible

// Run with -I src/nano20k or -I src/mistle_nano20k.
// iverilog -g2012 -i -I src/nano20k -s nano20k_buttons_tb -o /tmp/buttons src/snestang_top.v src/iosys/iosys_serv.v src/mistle/companion.v tests/nano20k_buttons_tb.sv && vvp /tmp/buttons
module nano20k_buttons_tb;
  reg mclk = 0, s0 = 0, s1 = 0;
  wire [1:0] led;
  always #5 mclk = ~mclk;

  snestang_top dut (
      .s0 (s0),
      .s1 (s1),
      .led(led)
  );

  task automatic check_leds(input [1:0] expected);
    // Both active-low outputs must stay steady over a full former PWM period.
    repeat (1024) begin
      @(negedge mclk);
      if (led !== expected) $fatal(1, "LEDs %b, expected %b", led, expected);
    end
  endtask

  initial begin
    force dut.mclk = mclk;
    force dut.resetn = 0;
    force dut.loading = 0;
    force dut.osd_reset = 0;
    force dut.joy1_btns = 12'h001;
    check_leds(2'b11);
    force dut.resetn = 1;
    check_leds(2'b10);
    force dut.loading = 1;
    check_leds(2'b10);
    force dut.loading = 0;
    check_leds(2'b00);

    s1 = 1;
    #1;
    if (dut.joy1_snes_mapped !== 12'h001) $fatal(1, "User button changed game input");
`ifdef MISTLE
    if (dut.companion.buttons !== 2'b10) $fatal(1, "Companion missed user button");
`else
    if (dut.iosys.joy1 !== 12'h084) $fatal(1, "SERV missed Select + Right");
`endif
    s1 = 0;
    #1;
`ifndef MISTLE
    if (dut.iosys.joy1 !== 12'h001) $fatal(1, "Player 1 input did not return");
`endif

    s0 = 1;
    #1;
    if (dut.snes_resetn !== 0) $fatal(1, "SNES missed reset");
`ifdef MISTLE
    if (dut.companion.buttons !== 2'b01) $fatal(1, "Companion missed reset button");
`else
    if (dut.iosys.resetn !== 0) $fatal(1, "SERV missed reset");
`endif
    check_leds(2'b10);
    s0 = 0;
`ifdef MISTLE
    check_leds(2'b00);
`else
    check_leds(2'b10);
`endif
    $display("PASS Nano buttons and LEDs");
    $finish;
  end
endmodule

// @formatter: verible

// From src/iosys, run
// iverilog -g2012 -DLATTICE -o /tmp/textdisp_frame textdisp.v textdisp_ram.v ../../tests/textdisp_frame_tb.sv
// vvp /tmp/textdisp_frame
module textdisp_frame_tb;
  reg         hclk = 0;
  reg         resetn = 0;
  reg  [ 7:0] x = 255;
  reg  [ 7:0] y = 233;
  wire [14:0] color;
  always #5 hclk = ~hclk;

  textdisp dut (
      .clk        (1'b0),
      .hclk       (hclk),
      .resetn     (resetn),
      .x          (x),
      .y          (y),
      .color      (color),
      .reg_char_we(4'b0),
      .reg_char_di(32'b0)
  );

  initial begin
    repeat (2) @(negedge hclk);
    // The last blank line aliases the SNESPi logo in the character RAM.
    // Pin this byte so the test stays reproducible if the artwork changes.
    dut.text_disp_ram_0.mem[11'h3a0] = 8'hf8;
    dut.text_disp_ram_0.mem[0]       = " ";
    resetn                           = 1;
    repeat (3) @(negedge hclk);
    x = 0;
    repeat (3) @(negedge hclk);
    if (color !== dut.COLOR_CURSOR) $fatal(1, "Expected a lit pixel before frame wrap");

    // X stays at zero through horizontal blanking and the frame boundary.
    y = 0;
    repeat (3) @(negedge hclk);
    if (color !== 0) $fatal(1, "Stale color at the top left: %h", color);
    $display("textdisp_frame_tb PASS");
    $finish;
  end
endmodule

// @formatter: verible

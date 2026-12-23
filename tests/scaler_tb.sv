// From src/iosys, run each scaler. Use -DLATTICE instead of -DGOWIN for IcePi.
// iverilog -g2012 -i -DGOWIN -DNANO -s scaler_tb -o /tmp/nano ../snes2hdmi_nano.v textdisp.v textdisp_ram.v ../../tests/scaler_tb.sv && vvp /tmp/nano
// iverilog -g2012 -i -DGOWIN -s scaler_tb -o /tmp/regular ../snes2hdmi.v textdisp.v textdisp_ram.v ../../tests/scaler_tb.sv && vvp /tmp/regular
`timescale 1ns / 1ps

module scaler_tb;
  reg        pixel = 0;
  reg        resetn = 0;
  reg [10:0] cx = 0;
  reg [ 9:0] cy = 0;
  wire [7:0] x, y;
  wire [14:0] color;
  always #5 pixel = ~pixel;

`ifdef LATTICE
  localparam H_TOTAL = 1597, PIXEL_HZ = 72_000_000;
`else
  localparam H_TOTAL = 1647, PIXEL_HZ = 74_250_000;
`endif
  snes2hdmi #(
      .H_TOTAL_720P(H_TOTAL),
      .PIXEL_FREQ  (PIXEL_HZ)
  ) dut (
      .clk          (1'b0),
      .clk_pixel    (pixel),
      .resetn       (resetn),
      .pixel_resetn (resetn),
      .overlay      (1'b1),
      .overlay_x    (x),
      .overlay_y    (y),
      .overlay_color(color)
  );
  textdisp disp (
      .clk        (1'b0),
      .hclk       (pixel),
      .resetn     (resetn),
      .x          (x),
      .y          (y),
      .color      (color),
      .reg_char_we(4'b0),
      .reg_char_di(32'b0)
  );

  localparam [27*8-1:0] TITLE = "~~~ Welcome to SNESTang ~~~";
`ifdef LATTICE
  localparam [23:0] TEXT = 24'he0e8f0;
`else
  localparam [23:0] TEXT = 24'hf8f880;
`endif
`ifdef NANO
  localparam LEFT = 192, WIDTH = 896, TOP = 24, HEIGHT = 672;
`else
  localparam LEFT = 160, WIDTH = 960, TOP = 0, HEIGHT = 720;
`endif

  integer i, col, row, lit = 0;
  reg [7:0] glyph, bits;
  reg [23:0] expected;
  initial begin
    force dut.cx = cx;
    force dut.cy = cy;
    repeat (3) @(negedge pixel);
    for (i = 0; i < 896; i++) disp.text_disp_ram_0.mem[i] = " ";
    for (i = 0; i < 27; i++) disp.text_disp_ram_0.mem[10*32+2+i] = TITLE[(26-i)*8+:8];
    resetn = 1;

    // Include horizontal blanking. Check both empty columns before the title.
    for (cy = 0; cy < 300; cy = cy + 1) begin
      row = (cy - TOP) * 224 / HEIGHT;
      for (cx = 0; cx < H_TOTAL; cx = cx + 1) begin
        @(negedge pixel);
        if (row >= 80 && row < 88 && cx >= LEFT && cx < LEFT + WIDTH) begin
          if (dut.rgb === TEXT) lit = lit + 1;
          // Check every title pixel against the game video grid.
          col      = (cx - LEFT) * 256 / WIDTH;
          glyph    = disp.text_disp_ram_0.mem[10*32+col/8];
          bits     = disp.text_disp_ram_0.mem[1024+8*glyph+row%8];
          expected = bits[col%8] ? TEXT : 0;
          if (dut.rgb !== expected) $fatal(1, "Title mismatch at (%0d,%0d)", cx, cy);
        end
      end
    end
    if (lit == 0) $fatal(1, "Missing title");
    $display("PASS welcome title, %0d lit pixels", lit);
    $finish;
  end
endmodule

// @formatter: verible

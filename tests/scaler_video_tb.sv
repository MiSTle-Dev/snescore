// iverilog -g2012 -i -DNANO -s scaler_video_tb -o /tmp/nano_video src/snes2hdmi_nano.v tests/scaler_video_tb.sv && vvp /tmp/nano_video
// iverilog -g2012 -i -s scaler_video_tb -o /tmp/regular_video src/snes2hdmi.v tests/scaler_video_tb.sv && vvp /tmp/regular_video
// iverilog -g2012 -i -DLATTICE -s scaler_video_tb -o /tmp/icepi_video src/snes2hdmi.v tests/scaler_video_tb.sv && vvp /tmp/icepi_video +interlace
`timescale 1ns / 1ps

module scaler_video_tb;
  // Preserve the pixel/master clock ratio for each board.
  reg pixel = 0, mclk = 0, resetn = 0;
`ifdef NANO
  localparam LEFT = 192, WIDTH = 896, TOP = 24, HEIGHT = 672, PAUSE_LINE = 2;
`else
  localparam LEFT = 160, WIDTH = 960, TOP = 0, HEIGHT = 720, PAUSE_LINE = 1;
`endif
`ifdef LATTICE
  // IcePi PLLs yield an MCLK/pixel clock ratio of 275/952.
  localparam H_TOTAL = 1650;
  always #275 pixel = ~pixel;
  always #952 mclk = ~mclk;
`else
  localparam H_TOTAL = 1647;
  always #21484.375 pixel = ~pixel;
  always #74250 mclk = ~mclk;
`endif

  reg  [10:0] cx = 0;
  reg  [ 9:0] cy = 0;
  reg  [10:0] tick = 0;
  reg  [ 8:0] line = 0;
  reg         field = 0;
  wire        paused;
  wire [ 7:0] sx = tick[9:2] - 8'd19;
  // PPU OUT_Y stops incrementing after the last visible line.
  wire [ 7:0] sy = line < 224 ? line[7:0] : 8'd224;
  wire [14:0] pattern = {field, line[5:0], sx};

  snes2hdmi #(
      .H_TOTAL_720P(H_TOTAL)
  ) dut (
      .clk                      (mclk),
      .clk_pixel                (pixel),
      .resetn                   (resetn),
      .pixel_resetn             (resetn),
      .dotclk                   (tick[1]),
      .hblank                   (tick < 19 * 4 || tick >= 275 * 4),
      .vblank                   (line >= 224),
      .xs                       ({sx, tick[1]}),
      .ys                       ({field, sy}),
      .rgb5                     (pattern),
      .overlay                  (1'b0),
      .snes_refresh             (tick >= 133 * 4 && tick < 143 * 4),
      .pause_snes_for_frame_sync(paused)
  );

  // All targets accept +interlace or +switch, with optional +odd.
  integer frame = 0;
  wire    interlace = $test$plusargs("interlace") || ($test$plusargs("switch") && frame >= 2 && frame < 5);
  wire    odd = $test$plusargs("odd");
  localparam FRAMES = 7;
  localparam [8:0] LAST_LINE = 261;
  wire [10:0] last_tick = !interlace && field && line == 240 ? 1359 : 1363;
  wire        normal_release = cy == TOP && cx >= LEFT && cx < LEFT + 100;
  integer pause_cycles = 0, resumes = 0;
  always @(posedge mclk) begin
    if (resetn) begin
      if (paused) begin
        if (line != PAUSE_LINE) $fatal(1, "Paused on line %0d", line);
        pause_cycles <= pause_cycles + 1;
      end else begin
        if (pause_cycles != 0) begin
          if (pause_cycles % 2 || !normal_release)
            $fatal(1, "Bad sync release after %0d clocks at (%0d,%0d)", pause_cycles, cx, cy);
          if (resumes != 0) $display("Field %b resumed at (%0d,%0d) after %0d clocks", field, cx, cy, pause_cycles);
          resumes      <= resumes + 1;
          pause_cycles <= 0;
        end
        tick <= tick == last_tick ? 0 : tick + 1;
        if (tick == last_tick) begin
          line <= line == LAST_LINE ? 0 : line + 1;
          if (line == LAST_LINE) begin
            field <= ~field;
          end
        end
      end
    end
  end

  reg [7:0] x, y;
  reg [14:0] bgr;
  reg [23:0] expected;
  initial begin
    force dut.cx = cx;
    force dut.cy = cy;
`ifndef NANO
    // Model the initial value of the regular scaler's FPGA pause register.
    dut.pause_snes_for_frame_sync = 0;
`endif
    repeat (12) @(negedge pixel);
    field  = odd;
    resetn = 1;
    // Start in vertical blanking so the first source lines can be buffered.
    cy     = 749;
    repeat (12 * H_TOTAL) @(negedge pixel);
    for (frame = 0; frame < FRAMES; frame = frame + 1) begin
      for (cy = 0; cy < 750; cy = cy + 1) begin
        y = (cy - TOP) * 224 / HEIGHT;
        for (cx = 0; cx < H_TOTAL; cx = cx + 1) begin
          @(negedge pixel);
          expected = 0;
          if (cx >= LEFT && cx < LEFT + WIDTH && cy >= TOP && cy < TOP + HEIGHT) begin
            x        = (cx - LEFT) * 256 / WIDTH;
            bgr      = {frame[0] ^ odd, y[5:0], x};
            expected = {bgr[4:0], 3'b0, bgr[9:5], 3'b0, bgr[14:10], 3'b0};
          end
          if (cy < 720 && dut.rgb !== expected)
            $fatal(1, "Frame %0d (%0d,%0d): got %h expected %h", frame, cx, cy, dut.rgb, expected);
        end
      end
    end
    if (resumes != FRAMES) $fatal(1, "Expected %0d frame sync pauses, got %0d", FRAMES, resumes);
    $display("PASS %0dx%0d scaling, black borders and frame sync", WIDTH, HEIGHT);
    $finish;
  end
endmodule

// @formatter: verible

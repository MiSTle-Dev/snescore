// iverilog -g2012 -DVERILATOR -DINFER_DPRAM -s mistle_loader_tb -o /tmp/mistle_loader src/mistle/{companion,sd_card,sd_rw,sdcmd_ctrl}.v tests/mistle_loader_tb.sv
// vvp /tmp/mistle_loader
module mistle_loader_tb;
  reg        clk = 0;
  reg        resetn = 0;
  reg        strobe = 0;
  reg        start = 0;
  reg  [7:0] data = 0;
  reg        iack = 0;
  wire       irq;
  wire       loading;

  always #5 clk = ~clk;

  companion dut (
      .clk           (clk),
      .resetn        (resetn),
      .mcu_sdc_strobe(strobe),
      .mcu_data_start(start),
      .mcu_data_out  (data),
      .sdc_int       (irq),
      .sdc_iack      (iack),
      .dout_ready    (1'b1),
      .loading       (loading),
      .header_ok     (1'b0)
  );

  task automatic send_byte(input bit first, input [7:0] value);
    start  = first;
    data   = value;
    strobe = 1;
    @(negedge clk);
    strobe = 0;
    @(negedge clk);
  endtask

  task automatic insert_image(input [31:0] size);
    send_byte(1, 4);  // SPI_SDC_INSERTED
    send_byte(0, 0);  // cartridge drive
    for (integer i = 3; i >= 0; i--) send_byte(0, size[i*8+:8]);
    repeat (4) @(negedge clk);
  endtask

  task automatic check_mount(input [31:0] size, input [31:0] first_sector);
    reg eject_request;
    resetn = 0;
    repeat (3) @(negedge clk);
    resetn = 1;
    // The Companion reports eject before opening a file. Any IRQ
    // serviced here has no file to translate a sector against.
    insert_image(0);
    eject_request = irq || loading || dut.sd_rd;
    iack          = 1;
    @(negedge clk);
    iack = 0;
    repeat (10) @(negedge clk);
    insert_image(size);
    if ({loading, irq, dut.sd_rd, dut.sd_sector} !== {3'b111, first_sector})
      $fatal(1, "Missing header request for sector %0d after eject", first_sector);
    if (eject_request !== 1'b0) $fatal(1, "Eject started a download");
  endtask

  initial begin
    // Both formats need a fresh interrupt for MCU sector translation.
    check_mount(32'h00100000, 127);  // 1 MiB SFC, embedded header
    check_mount(32'h00100200, 0);  // 1 MiB with a prepended header
    $display("PASS MiSTle eject and cartridge insertion");
    $finish;
  end
endmodule

// @formatter: verible

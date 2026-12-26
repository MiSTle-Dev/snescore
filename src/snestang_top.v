/*
 * Top level for snestang
 * nand2mario, 2023.6
 */

//`define STEP_TRACE

`include "config.vh"

`ifndef SDRAM_3CH
`error "Only three-channel SDRAM controller is supported for now"
`endif

`ifndef VERILATOR
`ifndef MEGA
`ifndef PRIMER
`ifndef NANO
`ifndef LATTICE
`error "Need to define VERILATOR, MEGA, PRIMER, NANO or LATTICE"
`endif
`endif
`endif
`endif
`endif

`ifndef VERILATOR
`ifndef LATTICE
`define GOWIN
`endif
`endif

`ifdef CHIP_GSU
`ifndef BSRAM_BRAM
`ifndef BSRAM_CACHE
`error "GSU requires either BSRAM in BRAM on BSRAM cache"
`endif
`endif
`endif

module snestang_top #(
    parameter SNES_FREQ = `SNES_FREQ,
    parameter PIXEL_FREQ = `PIXEL_FREQ,
    parameter SDRAM_DATA_WIDTH = `SDRAM_DATA_WIDTH,
    parameter SDRAM_ROW_WIDTH = `SDRAM_ROW_WIDTH,
    parameter CORE_ID = 2 // SNEStang
) (
    input sys_clk,

`ifdef S0_N
    input s0_n,
`else
    input s0,
`endif

`ifndef MCU_ALT
    // UART is used by internal bl616 companion when MCU_ALT flag is set
    input UART_RXD,
    output UART_TXD,
`endif

    // HDMI TX
    output       tmds_clk_p,
    output [2:0] tmds_d_p,

`ifndef LATTICE
    output       tmds_clk_n,
    output [2:0] tmds_d_n,
`endif

    // MicroSD
`ifdef MISTLE
    output      sdclk,
    inout       sdcmd,
    inout [3:0] sddat,

`ifdef VERILATOR
    // in simulation there is no SPI interface to the companion
    input mcu_data_strobe,
    input mcu_data_start,
    output mcu_irq,
    input  mcu_iack,

    output [7:0] mcu_data_in,
    input  [7:0] mcu_data_out,

`else
    // FPGA Companion
    input mcu_din,
    output mcu_dout,
    input mcu_clk,
    input mcu_ss,
    output mcu_intn,
    input mcu_spare,

`ifdef MCU_ALT
    // the nano has a second companion interface used when the
    // on-board bl616 is being used as the companion
    input spi_sclk,   // in
    input spi_csn,    // in
    output spi_dir,   // out
    input spi_dat,    // in
    output spi_irqn,  // out
`endif

`ifdef S1_N
    input s1_n,
`else
    input s1,
`endif
`endif

`else
`ifdef NANO
    input wire s1,
`endif
    output sd_clk,
    inout sd_cmd,      // MOSI
    input sd_dat0,     // MISO
    output sd_dat1,
    output sd_dat2,
    output sd_dat3,

    // SPI flash
    output flash_spi_cs_n,          // chip select
    input flash_spi_miso,           // master in slave out
    output flash_spi_mosi,          // master out slave in
`ifndef LATTICE
    output flash_spi_clk,           // spi clock
`endif
    output flash_spi_wp_n,          // write protect
    output flash_spi_hold_n,        // hold operations
`endif

`ifdef CONTROLLER_SNES
    // snes controllers
    output joy1_strb,
    output joy1_clk,
    input joy1_data,
    output joy2_strb,
    output joy2_clk,
    input joy2_data,
`endif

`ifdef CONTROLLER_DS2
    // dualshock controllers
    output ds_clk,
    input ds_miso,
    output ds_mosi,
    output ds_cs,
    output ds_clk2,
    input ds_miso2,
    output ds_mosi2,
    output ds_cs2,
`endif

`ifdef CONTROLLER_USB_HID
    // Two USB HID gamepads; each port is connected directly to USB D+/D-.
    inout  [1:0] usb_dp,
    inout  [1:0] usb_dn,
    output [1:0] usb_pull_dp,
    output [1:0] usb_pull_dn,
`endif

`ifdef LATTICE
    input flash_spi_clk_ts,
`endif

`ifndef VERILATOR
    // SDRAM
    output O_sdram_clk,
    output O_sdram_cke,
    output O_sdram_cs_n,            // chip select
    output O_sdram_cas_n,           // columns address select
    output O_sdram_ras_n,           // row address select
    output O_sdram_wen_n,           // write enable

    inout [SDRAM_DATA_WIDTH-1:0] IO_sdram_dq,      // bidirectional SDRAM data bus
    output [SDRAM_ROW_WIDTH-1:0] O_sdram_addr,     // multiplexed SDRAM row/column address
    output [SDRAM_DATA_WIDTH/8-1:0] O_sdram_dqm,

    output [1:0] O_sdram_ba,        // 4 banks
`endif

    // LED
`ifdef LATTICE
    output wire [4:0] led
`else
    output wire [1:0] led
`endif
);

`ifdef VERILATOR
// sdram signals are internal in simulation since the simulated sdram is embedded
// here. To be able to use the --pins-inout-enables option for the remaining
// top level inout signals, these sdram signals must not be exposed. Otherwise the sdram
// inouts won't work with that option set.
wire O_sdram_clk;
wire O_sdram_cke;
wire O_sdram_cs_n;            // chip select
wire O_sdram_cas_n;           // columns address select
wire O_sdram_ras_n;           // row address select
wire O_sdram_wen_n;           // write enable
wire [SDRAM_DATA_WIDTH-1:0] IO_sdram_dq;       // 31 bit bidirectional data bus
wire [SDRAM_ROW_WIDTH-1:0]  O_sdram_addr;      // 11 bit multiplexed address bus
wire [SDRAM_DATA_WIDTH/8-1:0] O_sdram_dqm;     //
wire [1:0] O_sdram_ba;        // 4 banks
`endif

// Clock signals
wire mclk /* synthesis syn_keep = 1 */;                      // SNES master clock; frequency depends on board configuration
wire fclk /* synthesis syn_keep = 1 */;                      // Fast clock for SDRAM
wire fclk_p /* synthesis syn_keep = 1 */;                    // phase-shifted fast clock for the SDRAM pins
`ifndef LATTICE
wire clk27 /* synthesis syn_keep = 1 */;                     // Gowin HDMI PLL reference
`endif
wire hclk5 /* synthesis syn_keep = 1 */;                     // HDMI serializer clock, 5x the pixel clock
wire hclk /* synthesis syn_keep = 1 */;

// Board-specific 60 MHz USB clock. Supply it from a PLL when USB HID is enabled.
wire uclk /* synthesis syn_keep = 1 */;

assign O_sdram_clk = fclk_p;

wire pause;

`ifdef S0_N
wire s0 = ~s0_n;
`endif

`ifdef MISTLE
`ifdef S1_N
wire s1 = ~s1_n;
`endif
`endif

wire pll_snes_lock, pll_hdmi_lock;
wire sdram_ready;
wire resetn, fclk_resetn;
wire hclk_resetn, uclk_resetn, sdram_resetn;
wire iosys_resetn = resetn & ~s0;
wire reset = ~resetn;

`ifdef VERILATOR
// Simulated clocks for verilator
assign pll_snes_lock = 1'b1;
assign pll_hdmi_lock = 1'b1;

reg [2:0] clk_cnt = 0;          // 0 1 2 3 4 5 6 7

assign mclk   = clk_cnt[2];     // 0 0 0 0 1 1 1 1
assign fclk   = ~clk_cnt[0];    // 1 0 1 0 1 0 1 0
assign fclk_p = ~fclk;          // SDRAM samples half a fast cycle later.

always @(posedge sys_clk)
    clk_cnt <= clk_cnt + 1;

`elsif LATTICE
// Clocks for Lattice ECP5
ecp5_pll pll_snes (
    .clkin(sys_clk),
    .clkout1(mclk),
    .clkout2(fclk),
    .locked(pll_snes_lock)
);

ecp5_hdmi_pll pll_hdmi (
    .clkin(sys_clk),
    .clkout0(hclk5),
    .clkout1(hclk),
    .clkout2(uclk),
    .locked(pll_hdmi_lock)
);

ODDRX1F ddr_fclk_p (
    .D0(1'b0),
    .D1(1'b1),
    .Q(fclk_p),
    .SCLK(fclk),
    .RST(1'b0)
);

`elsif NANO
// Clocks for Nano 20K
wire snes_ref;
assign clk27 = sys_clk;
gowin_pll_hdmi pll_hdmi (
    .clkin(sys_clk),            // 27 Mhz input
    .clkout(hclk5),             // 371.25Mhz
    .clkoutd(snes_ref),         // 371.25 / 12 = 30.9375 MHz
    .lock(pll_hdmi_lock)
);

CLKDIV #(.DIV_MODE(5)) div5 (
    .CLKOUT(hclk),              // 74.25Mhz
    .HCLKIN(hclk5),
    .RESETN(pll_hdmi_lock),
    .CALIB(1'b0)
);

gowin_pll_snes pll_snes (
    .clkin(snes_ref),
    .reset(~pll_hdmi_lock),
    .clkout(fclk),              // 30.9375 * 25 / 9 = 85.9375 MHz
    .clkoutp(fclk_p),           // 225-degrees shifted
    .clkoutd(mclk),             // 21.484375 MHz
    .lock(pll_snes_lock)
);

`else
// Clocks for other Gowin boards
wire pll_27_lock, pll_hdmi_core_lock;
assign pll_hdmi_lock = pll_27_lock & pll_hdmi_core_lock;
gowin_pll_snes pll_snes (
    .clkout0(mclk),             // 21.4844
    .clkout1(fclk),
    .clkout2(fclk_p),
    .lock(pll_snes_lock),
    .clkin(sys_clk)             // 50 Mhz input
);

// HDMI clocks
gowin_pll_27 pll_27 (
    .clkin(sys_clk),
    .clkout0(clk27),
    .lock(pll_27_lock)
);
gowin_pll_hdmi pll_hdmi (
    .clkin(clk27),              // 27 Mhz input
    .clkout0(hclk5),
    .clkout1(hclk),
    .lock(pll_hdmi_core_lock)
);
`endif

rst_sync resets (
    .clk_mclk(mclk), .clk_fclk(fclk), .clk_hclk(hclk), .clk_uclk(uclk),
    .pll_snes_lock(pll_snes_lock), .pll_hdmi_lock(pll_hdmi_lock),
`ifdef LATTICE
    .pll_usb_lock(pll_hdmi_lock),
`else
    .pll_usb_lock(pll_snes_lock),
`endif
    .sdram_ready(sdram_ready),
    .rst_mclk_n(resetn), .rst_fclk_n(fclk_resetn),
    .rst_hclk_n(hclk_resetn), .rst_uclk_n(uclk_resetn),
    .rst_sdram_n(sdram_resetn)
);

wire DOT_CLK_CE;

wire [23:0] ROM_ADDR;
wire        ROM_CE_N;
wire        ROM_OE_N;
wire        ROM_WE_N;
wire        ROM_WORD;
wire        ROM_DONE;
wire [15:0] ROM_D;
wire [15:0] ROM_Q;

wire [16:0] WRAM_ADDR;
wire        WRAM_CE_N;
wire        WRAM_OE_N;
wire        WRAM_RD_N;
wire        WRAM_WE_N;
wire  [7:0] WRAM_Q;
wire  [7:0] WRAM_D;

wire [19:0] BSRAM_ADDR;
wire        BSRAM_CE_N;
wire        BSRAM_OE_N;
wire        BSRAM_WE_N;
wire        BSRAM_RD_N;
wire        BSRAM_DONE;
wire  [7:0] BSRAM_Q;
wire  [7:0] BSRAM_D;

wire [15:0] VRAM1_ADDR;
wire [15:0] VRAM2_ADDR;
wire        VRAM_OE_N;
wire        VRAM1_WE_N;
wire        VRAM2_WE_N;
wire  [7:0] VRAM1_D, VRAM1_Q;
wire  [7:0] VRAM2_D, VRAM2_Q;

wire [15:0] ARAM_ADDR;
wire        ARAM_CE_N;
wire        ARAM_OE_N;
wire        ARAM_WE_N;
wire  [7:0] ARAM_Q;
wire  [7:0] ARAM_D;

wire        GSU_ACTIVE;
wire        GSU_RAM_ACCESS;
wire        GSU_ROM_ACCESS;
wire        gsu_turbo;

wire BLEND = 1'b0;
wire PAL   = 1'b0; // we do support NTSC only

wire [7:0] R_OUT  /*verilator public*/;
wire [7:0] G_OUT  /*verilator public*/;
wire [7:0] B_OUT  /*verilator public*/;

wire [8:0] x_out /*verilator public*/;
wire [8:0] y_out /*verilator public*/;

wire       dotclk  /*verilator public*/;
wire       hblankn, vblankn;

wire [15:0] audio_l /*verilator public*/;
wire [15:0] audio_r /*verilator public*/;
wire        audio_ready /*verilator public*/;

wire       snes_joy_strb;
wire       snes_joy1_clk, snes_joy2_clk;
wire [1:0] snes_joy1_di, snes_joy2_di;

// Controller sources share a wired OR so enabled controllers can coexist.
wor  [11:0] joy1_btns, joy2_btns;
wire [11:0] hid1, hid2;

`ifdef MISTLE
`define NO_RV
`endif

`ifdef MCU_BL616
`define NO_RV
`endif

`ifndef MCU_BL616
assign hid1 = 12'b0;
assign hid2 = 12'b0;
`endif

// SNES order: R L X A Right Left Down Up Start Select Y B.
// For pads without Start/Select, hold X+Y and press A/B respectively.
// After the first chord, keep chord mode active until X or Y is released,
// allowing repeated A/B presses without sending the held X+Y to the game.
// Consume the face buttons while a chord is active so games see only
// Start/Select (plus any held directions or shoulder buttons).
function [11:0] map_joy_chords;
    input [11:0] buttons;
    input chord_start, chord_select;
    input chord_active;
    begin
        map_joy_chords = buttons;
        map_joy_chords[9:8] = buttons[9:8] & {2{~chord_active}}; // X, A
        map_joy_chords[3] = buttons[3] | chord_start;   // Start
        map_joy_chords[2] = buttons[2] | chord_select;  // Select
        map_joy_chords[1:0] = buttons[1:0] & {2{~chord_active}}; // Y, B
    end
endfunction

wire [11:0] joy_raw [0:1];
wire [11:0] hid_raw [0:1];
wire [11:0] joy_mapped [0:1];
wire [11:0] joy_snes_mapped [0:1];

assign joy_raw[0] = joy1_btns;
assign joy_raw[1] = joy2_btns;
assign hid_raw[0] = hid1;
assign hid_raw[1] = hid2;

genvar joy_idx;
generate for (joy_idx = 0; joy_idx < 2; joy_idx = joy_idx + 1) begin : joy_chords
    wire [11:0] snes_raw = joy_raw[joy_idx] | hid_raw[joy_idx];
    wire chord_base = joy_raw[joy_idx][9] & joy_raw[joy_idx][1];
    wire snes_chord_base = snes_raw[9] & snes_raw[1];
    reg [1:0] chord_q, snes_chord_q; // {Start, Select}
    reg chord_active_q, snes_chord_active_q;

    // Only chord detection is registered; ordinary buttons stay combinational.
    always @(posedge mclk or negedge resetn) begin
        if (!resetn) begin
            chord_q <= 2'b0;
            snes_chord_q <= 2'b0;
            chord_active_q <= 1'b0;
            snes_chord_active_q <= 1'b0;
        end else begin
            chord_q <= {chord_base & joy_raw[joy_idx][8],
                        chord_base & joy_raw[joy_idx][0]};
            snes_chord_q <= {snes_chord_base & snes_raw[8],
                             snes_chord_base & snes_raw[0]};
            chord_active_q <= chord_base &
                              (chord_active_q | joy_raw[joy_idx][8] | joy_raw[joy_idx][0]);
            snes_chord_active_q <= snes_chord_base &
                                   (snes_chord_active_q | snes_raw[8] | snes_raw[0]);
        end
    end

    assign joy_mapped[joy_idx] = map_joy_chords(joy_raw[joy_idx], chord_q[1], chord_q[0], chord_active_q);
    assign joy_snes_mapped[joy_idx] = map_joy_chords(snes_raw, snes_chord_q[1], snes_chord_q[0], snes_chord_active_q);
end endgenerate

`ifndef MISTLE
`ifdef NANO
// SERV checks for an exact Select + Right match. Leave the game input alone.
wire [11:0] joy1_mapped = s1 ? 12'h084 : joy_mapped[0];
`else
wire [11:0] joy1_mapped = joy_mapped[0];
`endif
wire [11:0] joy2_mapped = joy_mapped[1];
`endif
wire [11:0] joy1_snes_mapped = joy_snes_mapped[0], joy2_snes_mapped = joy_snes_mapped[1];

wire pause_snes_for_frame_sync;

wire [7:0] loader_do;
reg [7:0] loader_do_r;
wire loader_do_valid, loader_do_ready;
wire loader_byte_accepted /* synthesis syn_keep=1 */;
wire loading, header_finished;

`ifdef MISTLE
wire header_ok;
// The Companion keeps the cartridge loaded across a console reset.
wire loader_resetn = resetn;
`elsif NANO
wire loader_resetn = iosys_resetn;
`else
wire loader_resetn = resetn;
`endif

reg loaded;

reg [22:0] loader_addr = 0;

wire  [7:0] smc_rom_type /* synthesis syn_keep=1 */;
wire  [3:0] smc_rom_size /* synthesis syn_keep=1 */;
wire  [3:0] smc_ram_size /* synthesis syn_keep=1 */;
wire [23:0] smc_rom_mask /* synthesis syn_keep=1 */;
wire [23:0] smc_ram_mask /* synthesis syn_keep=1 */;

wire sdram_refreshing;

wire refresh;
wire snes_enable;

// values set via OSD (if present)
wire osd_reset;

reg snes_resetn = 1'b0;

always @(posedge mclk, negedge iosys_resetn) begin
    if (~iosys_resetn)
        snes_resetn <= 1'b0;
    else
        snes_resetn <= iosys_resetn & ~loading & !osd_reset;
end

assign snes_enable = loaded && ~pause_snes_for_frame_sync;

wire sysclkf_ce, sysclkr_ce;
wire overlay;

`ifdef CHIP_DSPn
parameter USE_DSPn = 1;
`else
parameter USE_DSPn = 0;
`endif

`ifdef CHIP_GSU
parameter USE_GSU = 1;
`else
parameter USE_GSU = 0;
`endif

`ifndef DISABLE_SNES
main #(
    .USE_DSPn(USE_DSPn),
    .USE_GSU(USE_GSU),
    .USE_SS(1'b0)
) main (
    .MCLK(mclk), .ACLK(mclk), .RESET_N(snes_resetn), .ENABLE(snes_enable),
    .SYSCLKF_CE(sysclkf_ce), .SYSCLKR_CE(sysclkr_ce), .REFRESH(refresh),

    .ROM_TYPE(smc_rom_type), .ROM_MASK(smc_rom_mask), .RAM_MASK(smc_ram_mask), .RAM_SIZE(smc_ram_size),

    .ROM_ADDR(ROM_ADDR), .ROM_D(ROM_D), .ROM_Q(ROM_Q),
    .ROM_CE_N(ROM_CE_N), .ROM_OE_N(ROM_OE_N), .ROM_WE_N(ROM_WE_N),
    .ROM_WORD(ROM_WORD), .ROM_DONE(ROM_DONE),

    .GSU_ACTIVE(GSU_ACTIVE), .GSU_RAM_ACCESS(GSU_RAM_ACCESS), .GSU_ROM_ACCESS(GSU_ROM_ACCESS),

    .BSRAM_ADDR(BSRAM_ADDR), .BSRAM_D(BSRAM_D), .BSRAM_Q(BSRAM_Q),
    .BSRAM_CE_N(BSRAM_CE_N), .BSRAM_OE_N(BSRAM_OE_N), .BSRAM_WE_N(BSRAM_WE_N),
    .BSRAM_RD_N(BSRAM_RD_N), .BSRAM_DONE(BSRAM_DONE),

    .WRAM_ADDR(WRAM_ADDR), .WRAM_D(WRAM_D), .WRAM_Q(WRAM_Q),
    .WRAM_CE_N(WRAM_CE_N), .WRAM_OE_N(WRAM_OE_N), .WRAM_WE_N(WRAM_WE_N),
    .WRAM_RD_N(WRAM_RD_N),

    .VRAM1_ADDR(VRAM1_ADDR), .VRAM1_DI(VRAM1_Q), .VRAM1_DO(VRAM1_D),
    .VRAM1_WE_N(VRAM1_WE_N), .VRAM2_ADDR(VRAM2_ADDR), .VRAM2_DI(VRAM2_Q),
    .VRAM2_DO(VRAM2_D), .VRAM2_WE_N(VRAM2_WE_N), .VRAM_OE_N(VRAM_OE_N),

    .ARAM_ADDR(ARAM_ADDR), .ARAM_Q(ARAM_Q), .ARAM_D(ARAM_D),
    .ARAM_CE_N(ARAM_CE_N), .ARAM_OE_N(ARAM_OE_N), .ARAM_WE_N(ARAM_WE_N),

    .BLEND(BLEND), .PAL(PAL), .HIGH_RES(), .FIELD(), .INTERLACE(),
    .DOTCLK(dotclk), .R(R_OUT), .G(G_OUT), .B(B_OUT), .HBLANKn(hblankn),
    .VBLANKn(vblankn), .X_OUT(x_out), .Y_OUT(y_out),

    .JOY1_DI(overlay?2'b11:snes_joy1_di), .JOY2_DI(overlay?2'b11:snes_joy2_di), .JOY_STRB(snes_joy_strb),
    .JOY1_CLK(snes_joy1_clk), .JOY2_CLK(snes_joy2_clk),

    .AUDIO_L(audio_l), .AUDIO_R(audio_r), .AUDIO_READY(audio_ready),

    .JOY1_P6(), .JOY2_P6(), .JOY2_P6_in(1'b0), .DOT_CLK_CE(DOT_CLK_CE), .EXT_RTC(65'd0),
    .GG_EN(1'b0), .GG_CODE(129'd0), .GG_RESET(1'b0), .GG_AVAILABLE(),
    .SPC_MODE(1'b0), .IO_ADDR(17'd0), .IO_DAT(16'd0), .IO_WR(1'b0),

    .TURBO(1'b0), .DSP_FREQ(1'b0),

    .GSU_TURBO(gsu_turbo), .GSU_FASTROM(1'b1), .SUFAMI_SWAP(1'b0), .CC_DIP(8'd0),

    .MSU_TRACK_MOUNTING(1'b0), .MSU_TRACK_MISSING(1'b0), .MSU_AUDIO_STOP(1'b0),
    .MSU_AUDIO_SECTOR(22'd0), .MSU_AUDIO_LOOP_INDEX(32'd0),
    .MSU_DATA(8'd0), .MSU_DATA_ACK(1'b0), .MSU_ENABLE(1'b0),

    .SS_SAVE(1'b0), .SS_TOSD(1'b0), .SS_LOAD(1'b0), .SS_SLOT(2'b00),
    .SS_DDR_DI(64'd0), .SS_DDR_ACK(1'b0),

    .DBG_BG_EN(5'b11111), .DBG_CPU_EN(1'b1)
);
`endif

// Independent ROM and WRAM requests share SDRAM channel 0 with BSRAM and RV.
reg         rom_req;
wire        rom_req_ack;
reg  [22:0] rom_addr_sd;
wire [15:0] rom_word;
reg  [15:0] rom_din;
reg   [1:0] rom_ds;
reg         rom_we;
reg         rom_word_valid;
reg         rom_gsu;
reg         rom_done;
reg         rom_done_r;

// Start from CE so CPU reads have time to complete before sampling.
// The GSU asserts CE only while its ROM state selects a valid fetch address.
wire        rom_rd = ~ROM_CE_N;

reg         wram_req;
wire        wram_req_ack;
reg  [16:0] wram_addr_sd;
wire [15:0] wram_word;
reg   [7:0] wram_din;
reg         wram_word_valid;
reg         wram_wr_r;
reg         wram_we;

wire        wram_rd = ~WRAM_CE_N & ~WRAM_RD_N;
wire        wram_wr = ~WRAM_CE_N & ~WRAM_WE_N;

reg         bsram_req;
wire        bsram_req_ack;
reg  [19:0] bsram_addr_sd /* synthesis syn_keep=1 */;
wire  [7:0] bsram_dout /* synthesis syn_keep=1 */;
wire [15:0] bsram_word;
reg         bsram_word_valid;
reg   [7:0] bsram_din /* synthesis syn_keep=1 */;
reg         bsram_wr_r /* synthesis syn_keep=1 */;
reg         bsram_we;
wire        bsram_done /* synthesis syn_keep=1 */;
reg         bsram_gsu /* synthesis syn_keep=1 */;
reg         bsram_done_r;
reg         bsram_blocked;
wire        bsram_busy;

wire        bsram_rd = ~BSRAM_CE_N & ~BSRAM_RD_N;
wire        bsram_wr = ~BSRAM_CE_N & ~BSRAM_WE_N;

wire        bsram_write_request;
wire        bsram_read_request;

`ifdef BSRAM_BRAM
assign bsram_busy          = 0;
assign bsram_write_request = 0;
assign bsram_read_request  = 0;
`elsif BSRAM_CACHE
wire [19:0] bsram_sd_addr;
wire [15:0] bsram_sd_din;
wire [15:0] bsram_sd_word;
wire  [1:0] bsram_sd_ds;
wire        bsram_sd_we;
wire        bsram_sd_req;
wire        bsram_sd_ack;
wire        bsram_sd_done;
reg         bsram_uncached;

reg         bsram_cache_clear;
reg   [2:0] bsram_cache_snes_resetn_r;

bsram_cache bsram_cache_inst (
    .clk(fclk), .resetn(fclk_resetn), .clear(bsram_cache_clear),
    .front_addr(bsram_addr_sd), .front_din(bsram_din),
    .front_we(bsram_we), .front_req(bsram_req),
    .front_inhibit({bsram_uncached, ~bsram_gsu}), .front_ack(bsram_req_ack),
    .front_done(bsram_done), .front_dout(bsram_dout),
    .sd_addr(bsram_sd_addr), .sd_din(bsram_sd_din),
    .sd_ds(bsram_sd_ds), .sd_we(bsram_sd_we), .sd_req(bsram_sd_req),
    .sd_ack(bsram_sd_ack), .sd_done(bsram_sd_done), .sd_dout(bsram_sd_word),
    .busy(bsram_busy), .dbg_state()
);

always @(posedge fclk) begin
    if (!fclk_resetn) begin
        bsram_cache_snes_resetn_r <= 0;
        bsram_cache_clear <= 0;
    end else begin
        // Two synchronization stages followed by the previous synchronized value.
        bsram_cache_snes_resetn_r <= {bsram_cache_snes_resetn_r[1:0], snes_resetn};
        bsram_cache_clear <= !bsram_cache_snes_resetn_r[1] && bsram_cache_snes_resetn_r[2];
    end
end

assign bsram_write_request = ((bsram_wr && (BSRAM_ADDR != bsram_addr_sd)) || (bsram_wr && ~bsram_wr_r)) && snes_resetn;
assign bsram_read_request  =  (bsram_rd && (BSRAM_ADDR != bsram_addr_sd || !bsram_word_valid)) && snes_resetn;

`else
assign bsram_busy          = 0;
assign bsram_write_request = ((bsram_wr && (BSRAM_ADDR != bsram_addr_sd)) || (bsram_wr && ~bsram_wr_r)) && snes_resetn;
assign bsram_read_request  =  (bsram_rd && (BSRAM_ADDR != bsram_addr_sd || !bsram_word_valid)) && snes_resetn;

assign bsram_dout = BSRAM_ADDR[0] ? bsram_word[15:8] : bsram_word[7:0];
`endif

reg         aram_req;
wire        aram_req_ack;
reg  [15:0] aram_addr_sd;
reg   [7:0] aram_din;
wire [15:0] aram_word;
reg         aram_word_valid;
reg         aram_wr_r;
wire        aram_rd = ~ARAM_CE_N & ~ARAM_OE_N;
wire        aram_wr = ~ARAM_CE_N & ~ARAM_WE_N;

assign ROM_Q  = (ROM_WORD || ~ROM_ADDR[0]) ? rom_word : { rom_word[7:0], rom_word[15:8] };
assign WRAM_Q = WRAM_ADDR[0] ? wram_word[15:8] : wram_word[7:0];
assign BSRAM_Q = bsram_dout;
assign ARAM_Q = ARAM_ADDR[0] ? aram_word[15:8] : aram_word[7:0];

// Hold completion high until the next ROM request snapshots the done toggle.
assign ROM_DONE = (rom_done_r != rom_done);

`ifdef BSRAM_BRAM
assign BSRAM_DONE = 1'b1;
`else
// Mask the previous completion through the edge that launches a blocked request.
assign BSRAM_DONE = (bsram_done_r != bsram_done) && !bsram_blocked;
`endif

// Queue ROM/WRAM/ARAM when their own ACK matches req; BSRAM uses cache busy.
// Read word tracking suppresses repeats until the address changes; adjacent
// ROM bytes share one SDRAM read. Loader writes override a coincident ROM read.
always @(posedge mclk) begin
    if (~resetn) begin
        wram_wr_r <= 0;
        wram_we <= 0;
        bsram_wr_r <= 0;
        bsram_we <= 0;
`ifdef BSRAM_CACHE
        bsram_uncached <= 0;
`endif
        aram_wr_r <= 0;

        rom_word_valid <= 0;
        wram_word_valid <= 0;
        bsram_word_valid <= 0;
        aram_word_valid <= 0;

        wram_req <= 0;
        rom_req <= 0;
        bsram_req <= 0;
        aram_req <= 0;

        rom_done_r <= rom_done;
        bsram_done_r <= bsram_done;
        bsram_blocked <= 0;

    end else begin
        if (!wram_wr) wram_wr_r <= 0;
        if (!bsram_wr) bsram_wr_r <= 0;
        if (!aram_wr) aram_wr_r <= 0;
`ifdef BSRAM_CACHE
        if (!snes_resetn) begin
            bsram_word_valid <= 0;
            bsram_wr_r <= 0;
        end
`endif

        if (rom_req == rom_req_ack) begin
            if (rom_rd && (ROM_ADDR[22:1] != rom_addr_sd[22:1] || !rom_word_valid)) begin
                rom_addr_sd <= ROM_ADDR[22:0];
                rom_word_valid <= 1;
                rom_done_r <= rom_done;

                rom_req <= ~rom_req;
                rom_we <= 0;
                rom_ds <= 2'b11;
                rom_gsu <= GSU_ROM_ACCESS;
            end

            if (loading && loader_do_valid && loader_do_ready && header_finished && loader_addr[0]) begin
                rom_addr_sd <= loader_addr;
                rom_word_valid <= 0;
                rom_done_r <= rom_done;

                rom_req <= ~rom_req;
                rom_we <= 1;
                rom_ds <= 2'b11;
                rom_din <= {loader_do, loader_do_r};
                rom_gsu <= 0;
            end
        end

        if (wram_req == wram_req_ack) begin
            if ((wram_rd && (WRAM_ADDR[16:1] != wram_addr_sd[16:1] || !wram_word_valid)) ||
                (wram_wr && (WRAM_ADDR[16:0] != wram_addr_sd[16:0])) ||
                (wram_wr && ~wram_wr_r)) begin
                wram_addr_sd <= WRAM_ADDR;
                wram_word_valid <= ~wram_wr;
                wram_wr_r <= wram_wr;
                wram_we <= wram_wr;

                wram_req <= ~wram_req;
                wram_din <= WRAM_D;
            end
        end

        bsram_blocked <= bsram_busy && (bsram_read_request || bsram_write_request);
`ifndef BSRAM_CACHE
        if (bsram_req == bsram_req_ack) begin
`endif
        if ((bsram_read_request || bsram_write_request) && !bsram_busy) begin
            bsram_done_r <= bsram_done;
            bsram_addr_sd <= BSRAM_ADDR;
            bsram_word_valid <= ~bsram_wr;
            bsram_wr_r <= bsram_wr;
            bsram_we <= bsram_wr;

            bsram_req <= ~bsram_req;
            bsram_din <= BSRAM_D;
            bsram_gsu <= GSU_RAM_ACCESS;
`ifdef BSRAM_CACHE
            // Cache only GSU cartridges; their shared SNES/RV region also bypasses.
`ifdef NANO
            bsram_uncached <= !GSU_ACTIVE || BSRAM_ADDR[16:10] == 7'h1F; // include 128 KiB mirrors
`else
            bsram_uncached <= !GSU_ACTIVE || BSRAM_ADDR[19:10] == 10'h01F;
`endif
`endif
        end
`ifndef BSRAM_CACHE
        end
`endif

        if (aram_req == aram_req_ack) begin
            if ((aram_rd && (ARAM_ADDR[15:1] != aram_addr_sd[15:1] || !aram_word_valid)) ||
                (aram_wr && (ARAM_ADDR[15:0] != aram_addr_sd[15:0])) ||
                (aram_wr && ~aram_wr_r)) begin
                aram_addr_sd <= ARAM_ADDR;
                aram_word_valid <= ~aram_wr;
                aram_wr_r <= aram_wr;

                aram_req <= ~aram_req;
                aram_din <= ARAM_D;
            end
        end
    end
end

`ifndef NO_RV
localparam RV_IDLE_REQ0 = 3'd0;
localparam RV_WAIT0_REQ1 = 3'd1;
localparam RV_DATA0 = 3'd2;
localparam RV_WAIT1 = 3'd3;
localparam RV_DATA1 = 3'd4;

reg [2:0]   rvst;

wire        rv_valid;
reg         rv_ready;
wire [22:0] rv_addr;
wire [31:0] rv_wdata;
wire [3:0]  rv_wstrb;
reg  [15:0] rv_dout0;
reg         rv_valid_r;
reg         rv_word;           // which word
reg         rv_req;            // SDRAM request toggle
wire [15:0] rv_sdram_dout;
reg [1:0]   rv_ds;
reg         rv_new_req;
wire        rv_write = |rv_wstrb;
wire        rv_new_req_t = rv_valid & ~rv_valid_r;
wire        rv_sdram_req_ack;
`else
wire        rv_req = 1'b0;
wire [15:0] rv_sdram_dout = 16'h0000;
wire        rv_sdram_req_ack = 1'b0;
`endif

`ifdef BSRAM_BRAM
// IOSys maps 0x700000-0x7fffff to BSRAM. The 64 KiB block RAM mirrors
// throughout that window, as it does for the SNES BSRAM address port.
reg         bsram_bram_req_ack;
wire        bsram_bram_en = resetn;  // continuous read
`ifndef NO_RV
wire        rv_bsram_sel = rv_addr[22:20] == 3'b111;
reg         rv_bram_req, rv_bram_req_ack;
wire [15:0] rv_bram_dout;
wire        rv_req_ack = rv_bsram_sel ? rv_bram_req_ack : rv_sdram_req_ack;
wire        rv_req_active = rv_bsram_sel ? rv_bram_req : rv_req;
wire [15:0] rv_dout = rv_bsram_sel ? rv_bram_dout : rv_sdram_dout;
wire        rv_bram_en = resetn && (rv_bram_req ^ rv_bram_req_ack);
`endif

bsram_bram bsram_mem (
    .clk(mclk),
    .snes_en(bsram_bram_en), .snes_addr(BSRAM_ADDR[15:0]),
    .snes_we(bsram_wr), .snes_din(BSRAM_D), .snes_dout(bsram_dout),
`ifdef NO_RV
    .rv_en(1'b0), .rv_addr(16'h00000),
    .rv_we(1'b0), .rv_ds(2'b00),
    .rv_din(16'h0000), .rv_dout()
`else
    .rv_en(rv_bram_en), .rv_addr({rv_addr[15:2], rv_word}),
    .rv_we(rv_write), .rv_ds(rv_ds),
    .rv_din(rv_word ? rv_wdata[31:16] : rv_wdata[15:0]), .rv_dout(rv_bram_dout)
`endif
);

always @(posedge mclk) begin
    if (~resetn) begin
        bsram_bram_req_ack <= 0;
`ifndef NO_RV
        rv_bram_req_ack <= 0;
`endif

    end else begin
        bsram_bram_req_ack <= bsram_req;
`ifndef NO_RV
        rv_bram_req_ack <= rv_bram_req;
`endif
    end
end

assign bsram_req_ack = bsram_bram_req_ack;

`else
wire        rv_req_ack = rv_sdram_req_ack;
wire        rv_req_active = rv_req;
wire [15:0] rv_dout = rv_sdram_dout;
`endif
`ifndef NO_RV
wire [31:0] rv_rdata = {rv_dout, rv_dout0};
`endif

reg vram1_req;
reg vram2_req;

reg [14:0] vram1_addr_sd, vram2_addr_sd;
reg        vram1_we_n_r,  vram2_we_n_r;
reg  [7:0] vram1_din,     vram2_din;

wire vram1_read_request = ~VRAM_OE_N && (VRAM1_ADDR[14:0] != vram1_addr_sd);
wire vram2_read_request = ~VRAM_OE_N && (VRAM2_ADDR[14:0] != vram2_addr_sd);

wire vram1_write_request = ~VRAM1_WE_N && vram1_we_n_r;
wire vram2_write_request = ~VRAM2_WE_N && vram2_we_n_r;

wire vram_pending = vram1_read_request || vram2_read_request || vram1_write_request || vram2_write_request;

always @(posedge mclk) begin
    vram1_we_n_r <= VRAM1_WE_N;
    if (vram1_read_request || vram1_write_request) begin
        vram1_addr_sd <= VRAM1_ADDR[14:0];
        vram1_din <= VRAM1_D;
        vram1_req <= ~vram1_req;
    end

    vram2_we_n_r <= VRAM2_WE_N;
    if (vram2_read_request || vram2_write_request) begin
        vram2_addr_sd <= VRAM2_ADDR[14:0];
        vram2_din <= VRAM2_D;
        vram2_req <= ~vram2_req;
    end
end

sdram_snes sdram(
    .clk(fclk), .mclk(mclk), .clkref(DOT_CLK_CE), .resetn(sdram_resetn), .ready(sdram_ready), .refreshing(sdram_refreshing),

    // SDRAM pins
    .SDRAM_DQ(IO_sdram_dq), .SDRAM_A(O_sdram_addr), .SDRAM_BA(O_sdram_ba),
    .SDRAM_nCS(O_sdram_cs_n), .SDRAM_nWE(O_sdram_wen_n), .SDRAM_nRAS(O_sdram_ras_n),
    .SDRAM_nCAS(O_sdram_cas_n), .SDRAM_CKE(O_sdram_cke), .SDRAM_DQM(O_sdram_dqm),

    // WRAM accesses
    .wram_addr(wram_addr_sd), .wram_din(wram_din), .wram_dout(wram_word),
    .wram_req(wram_req), .wram_req_ack(wram_req_ack), .wram_we(wram_we),

    // CPU/GSU ROM reads and cartridge loader writes
    .rom_addr(rom_addr_sd[22:1]), .rom_din(rom_din), .rom_dout(rom_word),
    .rom_req(rom_req), .rom_req_ack(rom_req_ack), .rom_we(rom_we), .rom_ds(rom_ds),
    .rom_done(rom_done), .rom_gsu(rom_gsu),

    // BSRAM accesses
`ifdef BSRAM_BRAM
    .bsram_addr(20'b0), .bsram_din(8'b0), .bsram_dout(),
    .bsram_req(1'b0), .bsram_req_ack(), .bsram_we(1'b0),
    .bsram_done(),
`elsif BSRAM_CACHE
    .bsram_addr(bsram_sd_addr), .bsram_din(bsram_sd_din), .bsram_dout(bsram_sd_word),
    .bsram_req(bsram_sd_req), .bsram_req_ack(bsram_sd_ack), .bsram_we(bsram_sd_we),
    .bsram_ds(bsram_sd_ds), .bsram_done(bsram_sd_done), .bsram_gsu(bsram_gsu),
`else
    .bsram_addr(bsram_addr_sd), .bsram_din({bsram_din, bsram_din}), .bsram_dout(bsram_word),
    .bsram_req(bsram_req), .bsram_req_ack(bsram_req_ack), .bsram_we(bsram_we),
    .bsram_ds({bsram_addr_sd[0], ~bsram_addr_sd[0]}), .bsram_done(bsram_done), .bsram_gsu(bsram_gsu),
`endif

    // ARAM accesses
    .aram_addr(aram_addr_sd), .aram_din(aram_din), .aram_dout(aram_word),
    .aram_req(aram_req), .aram_req_ack(aram_req_ack), .aram_we(aram_wr_r),

    // VRAM accesses
    .vram1_addr(vram1_addr_sd), .vram1_din(vram1_din), .vram1_dout(VRAM1_Q),
    .vram1_req(vram1_req), .vram1_ack(), .vram1_we(~vram1_we_n_r),

    .vram2_addr(vram2_addr_sd), .vram2_din(vram2_din), .vram2_dout(VRAM2_Q),
    .vram2_req(vram2_req), .vram2_ack(), .vram2_we(~vram2_we_n_r),

    .vram_pending(vram_pending),

    // IOSys risc-v softcore
`ifdef NO_RV
    .rv_addr(22'h00000), .rv_din(16'h0000), .rv_dout(),
    .rv_req(1'b0), .rv_req_ack(), .rv_ds(2'b00), .rv_we(1'b0)
`else
    .rv_addr({rv_addr[22:2], rv_word}), .rv_din(rv_word ? rv_wdata[31:16] : rv_wdata[15:0]), .rv_dout(rv_sdram_dout),
    .rv_req(rv_req), .rv_req_ack(rv_sdram_req_ack), .rv_ds(rv_ds), .rv_we(rv_wstrb != 0)
`endif
);

assign loader_do_ready = (rom_req == rom_req_ack);
assign loader_byte_accepted = loader_do_valid && loader_do_ready;

reg       loading_r;

// Decode the 64-byte cartridge header into mapper, ROM/RAM sizes, and address masks.
smc_parser smc (
    .clk(mclk), .resetn(resetn & ~(loading & ~loading_r)),
    .rom_d(loader_do), .rom_strb(loader_byte_accepted),
    .rom_type(smc_rom_type),
    .rom_mask(smc_rom_mask), .rom_size(smc_rom_size),
    .ram_mask(smc_ram_mask), .ram_size(smc_ram_size),
`ifdef MISTLE
    .header_ok(header_ok),
`endif
    .header_finished(header_finished)
);

always @(posedge mclk, negedge loader_resetn) begin
    if (~loader_resetn) begin
        loader_addr <= 0;
        loading_r <= 0;
        loaded <= 0;

    end else begin
        loading_r <= loading;
        if (loader_byte_accepted && header_finished) begin
            loader_addr <= loader_addr + 23'd1;
            loader_do_r <= loader_do;
        end
        if (loading & ~loading_r) begin
            loader_addr <= 0;
            loaded <= 0;
        end
        if (~loading & loading_r)
            loaded <= 1;
    end
end

`ifndef VERILATOR

// Controller input
`ifdef CONTROLLER_SNES
controller_snes joy1_snes (
    .clk(mclk), .resetn(resetn), .buttons(joy1_btns),
    .joy_strb(joy1_strb), .joy_clk(joy1_clk), .joy_data(joy1_data)
);
controller_snes joy2_snes (
    .clk(mclk), .resetn(resetn), .buttons(joy2_btns),
    .joy_strb(joy2_strb), .joy_clk(joy2_clk), .joy_data(joy2_data)
);
`endif

`ifdef CONTROLLER_DS2
controller_ds2 joy1_ds2 (
    .clk(mclk), .snes_buttons(joy1_btns),
    .ds_clk(ds_clk), .ds_miso(ds_miso), .ds_mosi(ds_mosi), .ds_cs(ds_cs)
);
controller_ds2 joy2_ds2 (
   .clk(mclk), .snes_buttons(joy2_btns),
   .ds_clk(ds_clk2), .ds_miso(ds_miso2), .ds_mosi(ds_mosi2), .ds_cs(ds_cs2)
);
`endif

`ifdef CONTROLLER_USB_HID
wire [1:0] usb_oe, usb_dp_o, usb_dm_o;
wire [1:0] usb_connected, usb_report_type;
wire usb_full_report, usb_report_port;
reg [1:0] pad_seen = 2'b00;
wire [1:0] game_l, game_r, game_u, game_d;
wire [1:0] game_a, game_b, game_x, game_y, game_sel, game_sta;
wire [7:0] game_extra;
wire [11:0] usb_game_buttons [0:1];

assign usb_pull_dp = 2'b00;
assign usb_pull_dn = 2'b00;

usb_hid_host #(
    .PORTS(2), .FULL_SPEED(1), .KEYBOARD_SUPPORT(0), .MOUSE_SUPPORT(0), .GAME_SUPPORT(1), .SWAP_AB_XY(1),
`ifdef LATTICE
    .MEMORY_FILE("../usb_hid_host/rom/usb_hid_host_rom.mem")
`else
    .MEMORY_FILE("src/usb_hid_host/rom/usb_hid_host_rom.mem")
`endif
) usb_host (
    .clk(uclk), .reset(~uclk_resetn),
    .usb_dp_i(usb_dp), .usb_dm_i(usb_dn),
    .usb_dp_o(usb_dp_o), .usb_dm_o(usb_dm_o), .usb_oe(usb_oe),
    .port_connected(usb_connected), .typ(usb_report_type),
    .full_report(usb_full_report), .report_port(usb_report_port),
    .game_l(game_l), .game_r(game_r), .game_u(game_u), .game_d(game_d),
    .game_a(game_a), .game_b(game_b), .game_x(game_x), .game_y(game_y),
    .game_sel(game_sel), .game_sta(game_sta), .game_extra(game_extra),
    .rom_b_clk(1'b0), .rom_b_en(1'b0), .rom_b_we(1'b0), .rom_b_addr(11'b0), .rom_b_din(8'b0)
);

genvar usb_port;
generate for (usb_port = 0; usb_port < 2; usb_port = usb_port + 1) begin : usb_hid_ports
    wire [3:0] extra = game_extra[4*usb_port +: 4];

    assign usb_dp[usb_port] = usb_oe[usb_port] ? usb_dp_o[usb_port] : 1'bz;
    assign usb_dn[usb_port] = usb_oe[usb_port] ? usb_dm_o[usb_port] : 1'bz;

    // A connected device counts only after its first complete gamepad report.
    always @(posedge uclk) begin
        if (!uclk_resetn || !usb_connected[usb_port])
            pad_seen[usb_port] <= 1'b0;
        else if (usb_full_report && usb_report_port == usb_port && usb_report_type == 2'b11)
            pad_seen[usb_port] <= 1'b1;
    end

    // SNES order: R L X A Right Left Down Up Start Select Y B.
    // Either shoulder or trigger activates the corresponding SNES shoulder.
    assign usb_game_buttons[usb_port] = {
        |extra[1:0], |extra[3:2], game_x[usb_port], game_a[usb_port],
        game_r[usb_port], game_l[usb_port], game_d[usb_port], game_u[usb_port],
        game_sta[usb_port], game_sel[usb_port], game_y[usb_port], game_b[usb_port]
    };
end endgenerate

`ifdef LATTICE
// Swap controllers for IcePi (better physical access to 2nd USB port)
assign joy1_btns = usb_game_buttons[1];
assign joy2_btns = usb_game_buttons[0];
`else
assign joy1_btns = usb_game_buttons[0];
assign joy2_btns = usb_game_buttons[1];
`endif
`endif

// -------------------------------------------------------------------------------
// ------------------------------ MiSTle integration -----------------------------
// -------------------------------------------------------------------------------

wire [14:0] overlay_color;
wire [7:0] overlay_x;
wire [7:0] overlay_y;

`ifdef MISTLE
companion companion
   (
    .clk(mclk), .resetn(resetn),

    // sd card interface
    .sd_clk(sdclk), .sd_cmd(sdcmd), .sd_dat(sddat),

    // Companion SPI interface
    .mcu_din(mcu_din),
    .mcu_dout(mcu_dout),
    .mcu_clk(mcu_clk),
    .mcu_ss(mcu_ss),
    .mcu_intn(mcu_intn),
    .mcu_spare(mcu_spare),

`ifdef MCU_ALT
    // Alternate Companion SPI interface
    // e.g. for the bl616 on the tang nano 20k
    .mcu_alt_din(spi_dat),
    .mcu_alt_dout(spi_dir),
    .mcu_alt_clk(spi_sclk),
    .mcu_alt_ss(spi_csn),
    .mcu_alt_intn(spi_irqn),
`endif

    // integrate OSD into video data
    .osd_clk(hclk),
    .osd_enable(overlay),
    .osd_color(overlay_color),
    .osd_x(overlay_x),
    .osd_y(overlay_y),

    .buttons({s1,s0}),

    // values set via OSD/config file
    .system_reset(osd_reset),
    .gsu_turbo(gsu_turbo),

    // wire up two joysticks/gamepads
    .joy1_btns(joy1_btns),
    .joy2_btns(joy2_btns),

    // rom loader interface
    .dout(loader_do), .dout_valid(loader_do_valid), .dout_ready(loader_do_ready),
    .loading(loading), .header_ok(header_ok)
);
`else
assign osd_reset = 1'b0;
`endif //  `ifdef MISTLE

// -------------------------------------------------------------------------------
`ifdef CONTROLLER_MISTLE
mcu_spi mcu (
  .clk(mclk),
  .reset(reset),

  // SPI interface to FPGA Companion
  .spi_io_ss (mcu_ss),
  .spi_io_clk(mcu_clk),
  .spi_io_din(mcu_din),
  .spi_io_dout(mcu_dout),

  // byte wide data in/out to the submodules
  .mcu_sys_strobe(),
  .mcu_hid_strobe(mcu_hid_strobe),
  .mcu_osd_strobe(),
  .mcu_sdc_strobe(),
  .mcu_start(mcu_start),
  .mcu_dout(mcu_data_out),
  .mcu_sys_din(8'b0),
  .mcu_hid_din(hid_data_out),
  .mcu_osd_din(8'b0),
  .mcu_sdc_din(8'b0)
);

assign mcu_intn = 1'b1;

mistle_hid hid (
  .clk(mclk),
  .reset(reset),

  .data_in_strobe(mcu_hid_strobe),
  .data_in_start(mcu_start),
  .data_in(mcu_data_out),
  .data_out(hid_data_out),

  .db9_port(6'b000000),
  .irq(),
  .iack(1'b1),

  .mouse_buttons(),

  .kbd_mouse_level(),
  .kbd_mouse_type(),
  .kbd_mouse_data(),
  .kbd_reset(),

  .joystick0(joy1_btns),
  .joystick1(joy2_btns)
);

`endif

// output button presses to SNES
controller_adapter joy1_adapter (
    .clk(mclk), .snes_joy_strb(snes_joy_strb),
    .snes_buttons(joy1_snes_mapped), .snes_joy_clk(snes_joy1_clk), .snes_joy_di(snes_joy1_di[0])
);
controller_adapter joy2_adapter (
    .clk(mclk), .snes_joy_strb(snes_joy_strb),
    .snes_buttons(joy2_snes_mapped), .snes_joy_clk(snes_joy2_clk), .snes_joy_di(snes_joy2_di[0])
);

assign snes_joy1_di[1] = 0;  // P3
assign snes_joy2_di[1] = 0;  // P4

wire [14:0] rgb5 = {B_OUT[7:3], G_OUT[7:3], R_OUT[7:3]};

`ifdef LATTICE
wire       audio_ce;
wire       tmds_clk_n;
wire [2:0] tmds_d_n;
`endif

// Keep the HDMI frame slightly longer than a 262-line NTSC field.
`ifdef GOWIN
localparam H_TOTAL_720P = 1647;  // 60.109 Hz at 74.25 MHz
`else
localparam H_TOTAL_720P = 1597;  // 60.113 Hz at 72 MHz on IcePi
`endif

// Use black outside the OSD until the cartridge is loaded.
reg [1:0] loaded_sync;
always @(posedge hclk)
    loaded_sync <= {loaded_sync[0], loaded};

snes2hdmi #(.SNES_FREQ(SNES_FREQ), .PIXEL_FREQ(PIXEL_FREQ), .H_TOTAL_720P(H_TOTAL_720P)) s2h (
    .clk(mclk), .resetn(resetn), .pixel_resetn(hclk_resetn), .snes_refresh(refresh),
    .pause_snes_for_frame_sync(pause_snes_for_frame_sync),
    .dotclk(dotclk), .hblank(~hblankn),.vblank(~vblankn),.rgb5(rgb5),
    .xs(x_out), .ys(y_out),
    .overlay(overlay || !loaded_sync[1]),
    .overlay_color(overlay ? overlay_color : 15'd0),
    .overlay_x(overlay_x), .overlay_y(overlay_y),
    .audio_l(audio_l), .audio_r(audio_r), .audio_ready(audio_ready),
`ifdef LATTICE
    .aclk_tick(audio_ce),
`endif
    .clk_pixel(hclk),.clk_5x_pixel(hclk5),
    .tmds_clk_n(tmds_clk_n), .tmds_clk_p(tmds_clk_p),
    .tmds_d_n(tmds_d_n), .tmds_d_p(tmds_d_p)
);

`ifdef MCU_BL616

assign gsu_turbo = 1'b0;

iosys_bl616 #(.CORE_ID(CORE_ID), .FREQ(SNES_FREQ)) iosys (
    .clk(mclk), .hclk(hclk), .resetn(iosys_resetn),
    .overlay(overlay), .overlay_x(overlay_x), .overlay_y(overlay_y),
    .overlay_color(overlay_color),
    .joy1(joy1_mapped), .joy2(joy2_mapped), .hid1(hid1), .hid2(hid2),
    .uart_tx(UART_TXD), .uart_rx(UART_RXD),
    .rom_loading(loading), .rom_do(loader_do), .rom_do_valid(loader_do_valid)
);

`else

`ifdef LATTICE
USRMCLK usrmclk (
    .USRMCLKI(flash_spi_clk),
    .USRMCLKTS(flash_spi_clk_ts)   // 0 = drive clock, this cannot be a constant!
) /* synthesis syn_noprune=1 */ ;
`endif

// IOSys for menu, rom loading...
`ifndef MISTLE
`ifdef MCU_SERV
iosys_serv
`else
assign gsu_turbo = 1'b0;
iosys_picorv32
`endif
    #(
`ifdef LATTICE
        .COLOR_LOGO(15'b11111_10100_10111),  // SNESPi lavender (#B8A0F8), BGR555
`endif
        .CORE_ID(CORE_ID), .FREQ(SNES_FREQ)
    ) iosys (
    .clk(mclk), .hclk(hclk), .resetn(iosys_resetn),

    .overlay(overlay), .overlay_x(overlay_x), .overlay_y(overlay_y),
    .overlay_color(overlay_color),

    .joy1(joy1_mapped), .joy2(joy2_mapped),

`ifdef MCU_SERV
    .gsu_turbo(gsu_turbo),
`endif
    .rom_loading(loading), .rom_do(loader_do), .rom_do_valid(loader_do_valid), .rom_do_ready(loader_do_ready),

    .rv_valid(rv_valid), .rv_ready(rv_ready), .rv_addr(rv_addr),
    .rv_wdata(rv_wdata), .rv_wstrb(rv_wstrb), .rv_rdata(rv_rdata),

    .flash_spi_cs_n(flash_spi_cs_n), .flash_spi_miso(flash_spi_miso),
    .flash_spi_mosi(flash_spi_mosi), .flash_spi_clk(flash_spi_clk),
    .flash_spi_wp_n(flash_spi_wp_n), .flash_spi_hold_n(flash_spi_hold_n),

    .uart_tx(UART_TXD), .uart_rx(UART_RXD),

    .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat0(sd_dat0), .sd_dat1(sd_dat1),
    .sd_dat2(sd_dat2), .sd_dat3(sd_dat3)
);

always @(posedge mclk) begin            // RV
    if (~resetn) begin
        rvst <= RV_IDLE_REQ0;
        rv_ready <= 0;
        rv_valid_r <= 0;
        rv_new_req <= 0;
        // Keep the toggle handshake idle across a warm reset.
        rv_req <= rv_sdram_req_ack;
`ifdef BSRAM_BRAM
        rv_bram_req <= rv_bram_req_ack;
`endif
    end else begin
        if (rv_new_req_t) rv_new_req <= 1;

        rv_ready <= 0;
        rv_valid_r <= rv_valid;

        case (rvst)
        RV_IDLE_REQ0: if (rv_new_req || rv_new_req_t) begin
            rv_new_req <= 0;
`ifdef BSRAM_BRAM
            if (rv_bsram_sel)
                rv_bram_req <= ~rv_bram_req;
            else
`endif
            rv_req <= ~rv_req;
            if (rv_write && rv_wstrb[1:0] == 2'b0) begin
                // shortcut for only writing the upper word
                rv_word <= 1;
                rv_ds <= rv_wstrb[3:2];
                rvst <= RV_WAIT1;
            end else begin
                rv_word <= 0;
                if (rv_write)
                    rv_ds <= rv_wstrb[1:0];
                else
                    rv_ds <= 2'b11;
                rvst <= RV_WAIT0_REQ1;
            end
        end

        RV_WAIT0_REQ1: begin
            if (rv_req_active == rv_req_ack) begin
                if (rv_write && rv_wstrb[3:2] == 2'b0) begin
                    // Only the lower halfword was written.
                    rv_ready <= 1;
                    rvst <= RV_IDLE_REQ0;
                end else begin
`ifdef BSRAM_BRAM
                    if (rv_bsram_sel)
                        rv_bram_req <= ~rv_bram_req;
                    else
`endif
                    rv_req <= ~rv_req;  // request upper halfword
                    rv_word <= 1;
                    rv_ds <= rv_write ? rv_wstrb[3:2] : 2'b11;
                    rvst <= rv_write ? RV_WAIT1 : RV_DATA0;
                end
            end
        end

        RV_DATA0: begin
            rv_dout0 <= rv_dout;
            rvst <= RV_WAIT1;
        end

        RV_WAIT1:
            if (rv_req_active == rv_req_ack) begin
                if (rv_write) begin
                    rv_ready <= 1;
                    rvst <= RV_IDLE_REQ0;
                end else
                    rvst <= RV_DATA1;
            end

        RV_DATA1: begin
            rv_ready <= 1;
            rvst <= RV_IDLE_REQ0;
        end

        default:;
        endcase
    end
end
`endif //  `ifndef MISTLE

`endif      // MCU_BL616

`else       // VERILATOR

assign gsu_turbo = 1'b0;

`ifdef MISTLE
companion companion
   (
    .clk(mclk), .resetn(resetn),

    .sd_clk(sdclk), .sd_cmd(sdcmd), .sd_dat(sddat),

    .mcu_sdc_strobe(mcu_data_strobe),
    .mcu_data_start(mcu_data_start),
    .sdc_data_out(mcu_data_in),
    .mcu_data_out(mcu_data_out),
    .sdc_int(mcu_irq),
    .sdc_iack(mcu_iack),

    .dout(loader_do), .dout_valid(loader_do_valid), .dout_ready(loader_do_ready),
    .loading(loading),

    .header_ok(header_ok)
);
`else
// test loader with embedded rom
test_loader test_loader (
    .clk(mclk), .resetn(resetn),
    .dout(loader_do), .dout_valid(loader_do_valid), .dout_ready(loader_do_ready),
    .loading(loading), .fail()
);
`endif

// test audio sink: FIFO-like rate limiting to sound sample generation
reg [3:0] sample_counter = 0;

always @(posedge mclk) begin
    if (audio_ready)
        sample_counter <= 0;
    else
        sample_counter <= sample_counter == 15 ? 15 : sample_counter + 1;
end

// test video sync by turning on pause_snes_for_frame_sync periodically
reg test_halt_snes, test_sync_done;
reg [3:0] test_halt_cnt = 0;

assign pause_snes_for_frame_sync = test_halt_snes;

always @(posedge mclk) begin    // halt SNES during snes dram refresh on line 2
    if (~resetn) begin
        test_halt_cnt <= 0;
        test_halt_snes <= 0;
        test_sync_done <= 0;

    end else begin
        if (~test_sync_done) begin
            if (~test_halt_snes) begin
                if (y_out[7:0] == 2 && refresh) begin
                    test_halt_snes <= 1;
                    test_halt_cnt <= 4'd12;        // halt snes for 13 cycles
                end
            end else begin
                if (test_halt_cnt != 0) begin
                    test_halt_cnt <= test_halt_cnt - 4'd1;
                end else begin
                    test_halt_snes <= 0;
                    test_sync_done <= 1;
                end
            end
        end else if (y_out[7:0] == 8'd200)
            test_sync_done <= 0;
    end
end
`endif

`ifdef LATTICE
`ifndef CONTROLLER_USB_HID
wire [1:0] pad_seen = 2'b00;
`endif

// IcePi: LED 4 is P1 (USB 1), LED 3 is P2 (USB 0).
// Both edges of the 48 kHz HDMI audio clock give 24 kHz PWM at 25% duty.
reg [1:0] led_pwm = 0;
always @(posedge hclk)
    if (audio_ce)
        led_pwm <= led_pwm + 1'b1;

wire running = snes_resetn && loaded && !loading;
assign led = {pad_seen, running, loading, sdram_ready} & {5{led_pwm == 2'b00}};
`elsif NANO
// Active-low status LEDs.
wire running = snes_resetn && loaded && !loading;
assign led = ~{running, resetn};
`elsif LED_N
assign led[0] = ~resetn;
assign led[1] = ~loaded;
`else
assign led[0] = resetn;
assign led[1] = loaded;
`endif

`ifdef VERILATOR
sdr_chip_model #(
    .DATA_WIDTH(SDRAM_DATA_WIDTH),
    .ROW_WIDTH(SDRAM_ROW_WIDTH)
) sdram_chip (
    .clk(O_sdram_clk), .dq(IO_sdram_dq), .addr(O_sdram_addr),
    .dqm(O_sdram_dqm), .ba(O_sdram_ba), .cs_n(O_sdram_cs_n),
    .ras_n(O_sdram_ras_n), .cas_n(O_sdram_cas_n), .we_n(O_sdram_wen_n)
);
`endif

endmodule

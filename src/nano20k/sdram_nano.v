// Triple-channel CL2 SDRAM controller for SNES on Tang Nano 20K
// nand2mario 2024.3
// m1nl 2026.9
//
// Fixed 8 MiB SDRAM: four 2 MiB banks, 2K rows, 256 32-bit words per row.
// CH0 serves WRAM, ROM and BSRAM in priority order. The 4 MiB ROM mirrors
// at bit 22. Offsets 0x000000-0x3AFFFF map directly, 0x3B0000-0x3FFFFF
// move to 0x4B0000-0x4FFFFF. BSRAM and WRAM stay at 0x3C0000 and 0x3E0000.
// ARAM has two 64 KiB copies at 0x3B0000 and 0x400000. CH1 reads
// the copy outside CH0's bank. Posted writes use both channels together.
// Reset leaves SDRAM untouched. Unwritten ARAM bytes are unspecified.
// RV uses 0x500000-0x5FFFFF or the BSRAM alias and requires CH0 idle.
// VRAM occupies the last 64 KiB of bank 3 (0x7F0000-0x7FFFFF).
//
// Eight fast clocks per frame, CL2 at about 86 MHz. All CAS commands
// auto-precharge. CH1 writes only alongside a write or an idle CH0.
//
//        CH0              CH1              VRAM
// 0      ACT
// 1                       ACT / ARAM ACK
// 2      R/W, ACK                          DATA
// 3                       R/W, RV ACK
// 4                                        ACT
// 5      DATA
// 6                       DATA
// 7                                        R/W, ACK
//
// Paired ARAM writes use cycles 3 and 4 to leave cycle 2 free for VRAM
// read data. VRAM still reserves at 4, with ACT at 5 and CAS at 7.
//
// Hosts toggle req with stable payload until ACK. ARAM write ACK means
// queued, not committed. ROM and BSRAM reads toggle done at cycle 5 or 7.
// BSRAM writes toggle done at cycle 2. ROM writes use ACK only.
//
// A rising clkref edge realigns an idle schedule to cycle 3. Busy channels
// keep their reserved transaction until its command/data sequence completes.
//
// The board SDC gives transfers between mclk and clk multicycle timing.
// VRAM request toggles have a separate one-fast-cycle constraint because the
// cycle-2 refresh decision must see requests captured on the preceding mclk edge.
// Recheck those constraints when changing the frame schedule or clock phase:
//
// set_multicycle_path 3 -setup -end -from [get_clocks {mclk}] -to [get_clocks {fclk}]
// set_multicycle_path 2 -hold -end -from [get_clocks {mclk}] -to [get_clocks {fclk}]
// set_multicycle_path 3 -setup -start -from [get_clocks {fclk}] -to [get_clocks {mclk}]
// set_multicycle_path 2 -hold -start -from [get_clocks {fclk}] -to [get_clocks {mclk}]
//
// Nano SDRAM geometry is fixed; there are no SDRAM size configuration branches.

module sdram_snes
#(
    // Fast clock frequency in Hz, used for the initialization delay
    parameter FREQ = 86_000_000,

    // Read done toggles at cycle 5, or cycle 7 when delayed (two fast clocks
    // after data capture). BSRAM write done remains at its cycle-2 command.
    parameter ROM_DONE_DELAY   = 1,
    parameter BSRAM_DONE_DELAY = 0,

    // Time delays for 86MHz max clock (min clock cycle 11.6ns)
    // Recheck device timing and the fixed transfer schedule before changing clk.
    parameter [4:0]   CAS   = 5'd2,     // CL2, programmed in the mode register
    parameter [4:0]   T_WR  = 5'd2,     // 2 cycles, write recovery
    parameter [4:0]   T_MRD = 5'd2,     // 2 cycles, mode register set
    parameter [4:0]   T_RP  = 5'd2,     // 15ns, precharge to active
    parameter [4:0]   T_RCD = 5'd2,     // 15ns, active to r/w
    parameter [4:0]   T_RC  = 5'd6      // 63ns, ref/active to ref/active
)
(
    // SDRAM side interface
    inout      [31:0] SDRAM_DQ,
    output     [10:0] SDRAM_A,
    output reg [3:0]  SDRAM_DQM,
    output reg [1:0]  SDRAM_BA,
    output            SDRAM_nCS,
    output            SDRAM_nWE,
    output            SDRAM_nRAS,
    output            SDRAM_nCAS,
    output            SDRAM_CKE,    // not strictly necessary, always 1

    // Logic side interface
    input             clk,          // sdram clock, max 86MHz
    input             mclk,
    input             clkref,       // reference edge for aligning an idle frame
    input             resetn,

    // ROM reads serve the SNES CPU or GSU; writes load the cartridge image.
    // GSU ROM/BSRAM requests yield for required refresh; no RV starvation gate.
    input      [22:1] rom_addr,     // logical word address; bit 22 mirrors into the 4 MiB ROM region
    input      [15:0] rom_din,
    output reg [15:0] rom_dout,     // last ROM halfword read
    output reg        rom_done,
    input             rom_gsu,
    input             rom_req,
    output reg        rom_req_ack,
    input             rom_we,
    input       [1:0] rom_ds,       // which bytes to enable

    input      [16:0] wram_addr,    // byte address within 128 KiB WRAM
    input       [7:0] wram_din,
    output reg [15:0] wram_dout,    // last WRAM word; host selects the requested byte
    input             wram_req,
    output reg        wram_req_ack,
    input             wram_we,

    input      [19:0] bsram_addr,   // low 17 bits select the mirrored 128 KiB BSRAM window
    input      [15:0] bsram_din,
    input       [1:0] bsram_ds,
    output reg [15:0] bsram_dout,
    input             bsram_req,
    output reg        bsram_req_ack,
    output reg        bsram_done,
    input             bsram_we,
    input             bsram_gsu,

    // ARAM reads use bank 1 or 2
    input      [15:0] aram_addr,
    input       [7:0] aram_din,
    output reg [15:0] aram_dout,
    input             aram_req,
    output reg        aram_req_ack,
    input             aram_we,

    // VRAM1
    // Two modes are supported for VRAM.
    // 1. A pending port reads or writes its byte lane.
    // 2. Both ports transfer a full word when their pending addresses and
    //    read/write directions match.
    input      [14:0] vram1_addr,
    input       [7:0] vram1_din,
    output reg  [7:0] vram1_dout,
    input             vram1_req,
    output reg        vram1_ack,
    input             vram1_we,     // 1 = write the low byte lane

    // VRAM2
    input      [14:0] vram2_addr,
    input       [7:0] vram2_din,
    output reg  [7:0] vram2_dout,
    input             vram2_req,
    output reg        vram2_ack,
    input             vram2_we,

    // Shared interface compatibility. Nano uses the registered request toggles
    // with cycle-3 alignment, so this live PPU lookahead is intentionally unused.
    input             vram_pending,

    // RISC-V softcore
    input      [22:1] rv_addr,      // low 20 bits select RV RAM; 0x700000-0x7FFFFF selects BSRAM
    input      [15:0] rv_din,       // 16-bit accesses
    input      [1:0]  rv_ds,
    output reg [15:0] rv_dout,
    input             rv_req,
    output reg        rv_req_ack,   // acceptance toggle; read data is captured at cycle 6
    input             rv_we,

    output            refreshing,
    output reg [23:0] total_refresh,

    output wire       ready
);

// Tri-state DQ input/output
reg [31:0] dq_out;
reg        dq_oen;        // 0 means output

assign SDRAM_DQ = dq_oen ? {32{1'bz}} : dq_out;

wire [31:0] dq_in = SDRAM_DQ;  // DQ input

reg  [3:0] cmd;
reg [10:0] a;

assign {SDRAM_nCS, SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE} = cmd;
assign SDRAM_A = a;
assign SDRAM_CKE = 1'b1;

// CS# RAS# CAS# WE#
localparam CMD_NOP          = 4'b1111;
localparam CMD_SetModeReg   = 4'b0000;
localparam CMD_BankActivate = 4'b0011;
localparam CMD_Write        = 4'b0100;
localparam CMD_Read         = 4'b0101;
localparam CMD_AutoRefresh  = 4'b0001;
localparam CMD_PreCharge    = 4'b0010;

localparam  [2:0] BURST_LEN  = 3'b0;      // burst length 1
localparam        BURST_MODE = 1'b0;     // sequential
localparam [10:0] MODE_REG   = {4'b0, CAS[2:0], BURST_MODE, BURST_LEN};

// Keep the shared controller's conservative refresh cadence (7.8us at 86MHz).
// Nano has only 2048 rows, so this also meets its 64ms refresh requirement.
localparam RFRSH_CYCLES_LOW  = 10'd336;
localparam RFRSH_CYCLES_HIGH = 10'd640;

// state
reg [7:0] cycle;  // one hot encoded
reg       normal;
reg [4:0] setup;

// requests
reg [22:0] addr_latch[3];
reg [15:0] din_latch[3];
reg  [2:0] oe_latch;
reg  [2:0] we_latch;
reg  [1:0] ds[3];

localparam PORT_NONE  = 3'd0;

localparam PORT_WRAM  = 3'd1;
localparam PORT_ROM   = 3'd2;
localparam PORT_BSRAM = 3'd3;
localparam PORT_ARAM_WRITE = 3'd4; // paired ARAM write, both channels

localparam [6:0] ARAM_A = 7'h3B;
localparam [6:0] ARAM_B = 7'h40;

localparam PORT_ARAM_READ  = 3'd1;
localparam PORT_RV    = 3'd2;

localparam PORT_VRAM  = 3'd1;
localparam PORT_VRAM1 = 3'd2;
localparam PORT_VRAM2 = 3'd3;

reg  [2:0] port[3];
reg  [2:0] next_port[3];
reg [22:0] next_addr[3];  // bank[22:21], row[20:10], column[9:2], byte lane[1:0]
reg [15:0] next_din[3];
reg  [1:0] next_ds[3];
reg  [2:0] next_we;
reg  [2:0] next_oe;

reg aram_req_last;
reg late_vram_act;
reg clkref_r;

always @(posedge clk)
    clkref_r <= clkref;

reg [9:0] refresh_cnt;
reg       refresh;

reg can_refresh;
reg need_refresh;
reg do_refresh;

always @(posedge clk, negedge resetn) begin
    if (!resetn) begin
        do_refresh <= 0;
        can_refresh <= 0;
        need_refresh <= 0;

    end else if (refresh) begin
        do_refresh   <= 1'b0;
        can_refresh  <= 1'b0;
        need_refresh <= 1'b0;

    end else begin
        do_refresh <= (can_refresh && aram_req_last) || need_refresh;

        if (refresh_cnt == RFRSH_CYCLES_LOW)
            can_refresh <= 1'b1;
        if (refresh_cnt == RFRSH_CYCLES_HIGH)
            need_refresh <= 1'b1;
    end
end

assign refreshing = refresh;
assign ready      = normal;

// Slot 0 holds the oldest posted byte. Slot 1 is valid only when both are full.
// Both channels reserve slot 0 before it is retired at cycle 1. A simultaneous
// push can use the freed slot without changing either valid bit.
reg [23:0] aram_slot0, aram_slot1;
reg        aram_slot0_valid, aram_slot1_valid;

wire       aram_pending   = aram_req != aram_req_ack;
wire       aram_read      = aram_pending && !aram_we;
wire [6:0] aram_read_bank = addr_latch[0][22] ? ARAM_A : ARAM_B;

wire       paired_write = port[0] == PORT_ARAM_WRITE;
wire       push_aram    = aram_pending && aram_we && (!aram_slot1_valid || paired_write);

wire [15:0] mirror_addr = aram_slot0[23:8];
wire [15:0] mirror_data = {2{aram_slot0[7:0]}};
wire  [1:0] mirror_ds   = {mirror_addr[0], ~mirror_addr[0]};

wire ch0_idle = port[0] == PORT_NONE;

always @(posedge clk, negedge resetn) begin
    if (!resetn) begin
        aram_slot0_valid <= 1'b0;
        aram_slot1_valid <= 1'b0;
        aram_req_ack <= 0;

    end else if (normal && cycle[1]) begin
        if (push_aram || next_port[1] == PORT_ARAM_READ)
            aram_req_ack <= aram_req;
        if (paired_write && aram_slot1_valid)
            aram_slot0 <= aram_slot1;
        if (push_aram) begin
            if (!aram_slot0_valid || (paired_write && !aram_slot1_valid))
                aram_slot0 <= {aram_addr, aram_din};
            else
                aram_slot1 <= {aram_addr, aram_din};
        end
        case ({push_aram, paired_write})
            2'b10: {aram_slot1_valid, aram_slot0_valid} <= {aram_slot0_valid, 1'b1};
            2'b01: {aram_slot1_valid, aram_slot0_valid} <= {1'b0, aram_slot1_valid};
            default: ;
        endcase
    end
end

// The queue cannot change between a read's reservation and return. Register
// the byte overlays at CAS to keep address comparisons off the DQ path.
reg  [1:0] forward_mask;
reg [15:0] forward_data;

wire slot0_match = aram_slot0_valid && aram_slot0[23:9] == addr_latch[1][15:1];
wire slot1_match = aram_slot1_valid && aram_slot1[23:9] == addr_latch[1][15:1];

wire [15:0] read_half = addr_latch[1][1] ? dq_in[31:16] : dq_in[15:0];

always @(posedge clk) begin
    if (cycle[3]) begin
        forward_mask[0] <= (slot0_match && !aram_slot0[8]) || (slot1_match && !aram_slot1[8]);
        forward_mask[1] <= (slot0_match && aram_slot0[8]) || (slot1_match && aram_slot1[8]);

        forward_data[ 7:0] <= slot1_match && !aram_slot1[8] ? aram_slot1[7:0] : aram_slot0[7:0];
        forward_data[15:8] <= slot1_match && aram_slot1[8] ? aram_slot1[7:0] : aram_slot0[7:0];
    end
end

// Channel 0. Only use otherwise idle frames for paired writes. Yield to
// requested refresh unless the queue is full. VRAM can block refresh for
// several frames and the DSP cannot wait for space in the queue.
// Default to the ARAM address to keep write eligibility off the address mux.
// ARAM_A keeps bit 22 low for CH1 bank selection when CH0 is idle.
always @(*) begin
    next_port[0] = PORT_NONE;
    next_addr[0] = {ARAM_A, mirror_addr};
    next_we[0] = 0;
    next_oe[0] = 0;
    next_ds[0] = 0;
    next_din[0] = 0;
    if (wram_req ^ wram_req_ack) begin
        next_port[0] = PORT_WRAM;
        next_addr[0] = {6'b01_1111, wram_addr[16:1], 1'b0};
        next_din[0] = {wram_din, wram_din};
        next_ds[0] = {wram_addr[0], ~wram_addr[0]};
        next_we[0] = wram_we;
        next_oe[0] = ~wram_we;
    end else if ((rom_req ^ rom_req_ack) && (!rom_gsu || !need_refresh)) begin
        next_port[0] = PORT_ROM;
        next_addr[0] = rom_addr[21:16] >= 6'h3B ?
                       {3'b100, rom_addr[19:1], 1'b0} : {1'b0, rom_addr[21:1], 1'b0};
        next_din[0] = rom_din;
        next_ds[0] = rom_ds;
        next_we[0] = rom_we;
        next_oe[0] = ~rom_we;
    end else if ((bsram_req ^ bsram_req_ack) && (!bsram_gsu || !need_refresh)) begin
        next_port[0] = PORT_BSRAM;
        next_addr[0] = {6'b01_1110, bsram_addr[16:1], 1'b0};
        next_din[0] = bsram_din;
        next_ds[0] = bsram_ds;
        next_we[0] = bsram_we;
        next_oe[0] = ~bsram_we;
    end else if (aram_slot0_valid && !aram_read && (!need_refresh || aram_slot1_valid)) begin
        next_port[0] = PORT_ARAM_WRITE;
        next_din[0] = mirror_data;
        next_ds[0] = mirror_ds;
        next_we[0] = 1;
    end
end

// Use the actual cycle-0 reservation for bank selection and RV exclusion.
// Bank 2 is the default unless CH0 reserved the relocated ROM region.
// Select the RV address by default, even when no command is issued.
always @(*) begin
    next_port[1] = PORT_NONE;
    if (rv_addr[22:20] == 3'b111)
        next_addr[1] = {6'b01_1110, rv_addr[16:1], 1'b0};
    else
        next_addr[1] = {3'b10_1, rv_addr[19:1], 1'b0};
    next_we[1] = 0;
    next_oe[1] = 0;
    next_ds[1] = 0;
    next_din[1] = 0;
    if (paired_write) begin
        next_port[1] = PORT_ARAM_WRITE;
        next_addr[1] = {ARAM_B, mirror_addr};
        next_we[1] = 1;
        next_din[1] = mirror_data;
        next_ds[1] = mirror_ds;
    end else if (aram_read) begin
        next_port[1] = PORT_ARAM_READ;
        next_addr[1] = {aram_read_bank, aram_addr};
        next_oe[1] = 1;
    end else if (ch0_idle && !need_refresh && (rv_req ^ rv_req_ack)) begin
        next_port[1] = PORT_RV;
        next_din[1] = rv_din;
        next_ds[1] = rv_ds;
        next_we[1] = rv_we;
        next_oe[1] = ~rv_we;
    end
end

// VRAM: bank 3
always @(*) begin
    next_port[2] = PORT_NONE;
    next_addr[2] = 0;
    next_we[2] = 0;
    next_oe[2] = 0;
    next_din[2] = 0;
    next_ds[2] = 0;
    if ((vram1_req ^ vram1_ack) && (vram2_req ^ vram2_ack) && (vram1_addr == vram2_addr) && (vram1_we == vram2_we))
    begin
        // 16 bit VRAM access
        next_port[2] = PORT_VRAM;
        next_addr[2] = {7'b11_11111, vram1_addr, 1'b0};
        next_we[2] = vram1_we;
        next_oe[2] = ~vram1_we;
        next_din[2] = { vram2_din, vram1_din };
        next_ds[2] = 2'b11;
    end else if (vram1_req ^ vram1_ack) begin
        next_port[2] = PORT_VRAM1;
        next_addr[2] = {7'b11_11111, vram1_addr, 1'b0};
        next_we[2] = vram1_we;
        next_oe[2] = ~vram1_we;
        next_din[2] = { vram1_din, vram1_din };
        next_ds[2] = 2'b01;
    end else if (vram2_req ^ vram2_ack) begin
        next_port[2] = PORT_VRAM2;
        next_addr[2] = {7'b11_11111, vram2_addr, 1'b0};
        next_we[2] = vram2_we;
        next_oe[2] = ~vram2_we;
        next_din[2] = { vram2_din, vram2_din };
        next_ds[2] = 2'b10;
    end
end

//
// Release SDRAM setup after the power-up delay (normally 200 us)
//
reg [14:0] rst_cnt;
reg        rst_done;

`ifdef VERILATOR
localparam integer RST_DELAY = 0;
`else
localparam integer RST_DELAY = (200 * FREQ) / 1000000;  // 200us
`endif

always @(posedge clk, negedge resetn) begin
    if (~resetn) begin
        rst_done <= 1'b0;
        rst_cnt  <= 15'd0;
    end else begin
        if (rst_cnt == RST_DELAY[14:0])
            rst_done <= 1'b1;
        else
            rst_cnt  <= rst_cnt + 15'd1;
    end
end

//
// SDRAM state machine
//
always @(posedge clk, negedge resetn) begin
    if (~resetn) begin
        normal <= 0;
        setup <= 0;
        refresh_cnt <= 0;
        dq_oen <= 1;
        SDRAM_DQM <= 4'b1111;
        SDRAM_BA <= 0;
        cmd <= CMD_NOP;
        a <= 0;
        refresh <= 0;
        total_refresh <= 0;
        aram_req_last <= 0;
        late_vram_act <= 0;
        oe_latch <= 0;
        we_latch <= 0;
        wram_req_ack <= 0;
        rom_req_ack <= 0;
        bsram_req_ack <= 0;
        rv_req_ack <= 0;
        vram1_ack <= 0;
        vram2_ack <= 0;
        rom_done <= 0;
        bsram_done <= 0;

    end else begin
        // defaults
        dq_oen <= 1'b1;
        SDRAM_DQM <= 4'b1111;
        cmd <= CMD_NOP;

        // setup process
        if (~normal && rst_done) begin
            setup <= setup + 4'd1;
            // configuration sequence
            if (setup == 5'd0) begin
                // precharge all
                cmd <= CMD_PreCharge;
                a[10] <= 1'b1;
            end
            if (setup == T_RP) begin
                // 1st AutoRefresh
                cmd <= CMD_AutoRefresh;
            end
            if (setup == T_RP+T_RC) begin
                // 2nd AutoRefresh
                cmd <= CMD_AutoRefresh;
            end
            if (setup == T_RP+T_RC+T_RC) begin
                // set register
                cmd <= CMD_SetModeReg;
                a[10:0] <= MODE_REG;
            end
            if (setup == T_RP+T_RC+T_RC+T_MRD) begin
                normal <= 1;
                cycle  <= 8'b0000_0001;
            end
        end
        if (normal) begin
            cycle <= {cycle[6:0], cycle[7]};

            if (clkref && ~clkref_r && !refresh &&
                !(cycle[0] && next_port[0] != PORT_NONE) &&
                !(cycle[1] && next_port[1] != PORT_NONE) &&
                !(cycle[4] && next_port[2] != PORT_NONE) &&
                !(|oe_latch) && !(|we_latch)) begin
                cycle <= 8'b00001000;  // cycle 3: refresh sees registered VRAM requests
            end

            if (!(&refresh_cnt))
                refresh_cnt <= refresh_cnt + 1'd1;

            // RAS
            // Channel 0 - ROM, WRAM, BSRAM
            if (cycle[0]) begin
                port[0] <= next_port[0];
                { we_latch[0], oe_latch[0] } <= { next_we[0], next_oe[0] };
                addr_latch[0] <= next_addr[0];
                a <= next_addr[0][20:10];
                SDRAM_BA <= next_addr[0][22:21];
                din_latch[0] <= next_din[0];
                ds[0] <= next_ds[0];
                if (next_port[0] != PORT_NONE && (next_oe[0] || next_we[0]))
                    cmd <= CMD_BankActivate;
            end

            // Channel 1 - ARAM or RV (RV can target the bank-1 BSRAM window)
            if (cycle[1]) begin
                port[1] <= next_port[1];
                { we_latch[1], oe_latch[1] } <= { next_we[1], next_oe[1] };
                addr_latch[1] <= next_addr[1];
                a <= next_addr[1][20:10];
                SDRAM_BA <= next_addr[1][22:21];
                din_latch[1] <= next_din[1];
                ds[1] <= next_ds[1];
                if (next_port[1] != PORT_NONE) begin
                    cmd <= CMD_BankActivate;
                    aram_req_last <= 1'b1;
                end
            end

            // Channel 2 - bank 3 VRAM
            if (cycle[4]) begin
                late_vram_act <= paired_write && next_port[2] != PORT_NONE;
                port[2] <= next_port[2];
                { we_latch[2], oe_latch[2] } <= { next_we[2], next_oe[2] };
                addr_latch[2] <= next_addr[2];
                a <= next_addr[2][20:10];
                SDRAM_BA <= 2'b11;
                din_latch[2] <= next_din[2];
                ds[2] <= next_ds[2];
                if (!paired_write && next_port[2] != PORT_NONE)
                    cmd <= CMD_BankActivate;
            end
            if (cycle[5] && late_vram_act) begin
                a <= addr_latch[2][20:10];
                SDRAM_BA <= 2'b11;
                cmd <= CMD_BankActivate;
            end

            // The cycle-3 alignment puts this decision one fast clock after the
            // mclk request capture. Check registered toggles, not the live PPU
            // address calculation: pending requests exclude the next VRAM slot.
            // The previous frame's cycle-5 ACT or cycle-7 WRITE would
            // leave only 5 or 3 clocks until refresh (tRC=6, tWR+tRP=4).
            if (cycle[2] && do_refresh && !late_vram_act && !we_latch[2] &&
                (vram1_req == vram1_ack) && (vram2_req == vram2_ack) &&
                !we_latch[0] && !oe_latch[0] && !we_latch[1] && !oe_latch[1]) begin
                refresh <= 1'b1;
                refresh_cnt <= 0;
                cmd <= CMD_AutoRefresh;
                total_refresh <= total_refresh + 1;
            end

            // Clear channel-1 activity tracking when neither ARAM nor RV is reserved
            if (cycle[2] && !we_latch[1] && !oe_latch[1]) begin
                aram_req_last <= 1'b0;
            end

            // T_RC=6
            if (cycle[0]) refresh <= 1'b0;

            // CAS
            // Bank 2 gets the posted byte at cycle 3 through CH1. Bank 1
            // follows at cycle 4, four clocks before its next possible ACT.
            if ((paired_write ? cycle[4] : cycle[2]) && (oe_latch[0] || we_latch[0])) begin
                cmd <= we_latch[0]?CMD_Write:CMD_Read;
                if (we_latch[0]) begin
                    dq_oen <= 0;
                    dq_out <= {din_latch[0], din_latch[0]};
                    SDRAM_DQM <= addr_latch[0][1] ? {~ds[0], 2'b11} : {2'b11, ~ds[0]};
                end else
                    SDRAM_DQM <= 4'b0000;
                a <= {3'b100, addr_latch[0][9:2]};  // auto precharge
                SDRAM_BA <= addr_latch[0][22:21];
            end
            if (cycle[2]) begin
                case (port[0])
                PORT_WRAM: wram_req_ack <= wram_req;
                PORT_ROM: rom_req_ack <= rom_req;
                PORT_BSRAM: begin
                    bsram_req_ack <= bsram_req;
                    if (we_latch[0]) bsram_done <= ~bsram_done;
                end
                default: ;
                endcase
            end

            // ARAM/RV
            if (cycle[3]) begin
                if (oe_latch[1] || we_latch[1]) begin
                    cmd <= we_latch[1]?CMD_Write:CMD_Read;
                    if (we_latch[1]) begin
                        dq_oen <= 0;
                        dq_out <= {din_latch[1], din_latch[1]};
                        SDRAM_DQM <= addr_latch[1][1] ? {~ds[1], 2'b11} : {2'b11, ~ds[1]};
                    end else
                        SDRAM_DQM <= 4'b0000;
                    a <= {3'b100, addr_latch[1][9:2]};  // auto precharge
                    SDRAM_BA <= addr_latch[1][22:21];
                    if (port[1] == PORT_RV) rv_req_ack <= rv_req;
                end
            end

            // VRAM
            if(cycle[7] && (oe_latch[2] || we_latch[2])) begin
                cmd <= we_latch[2]?CMD_Write:CMD_Read;
                if (we_latch[2]) begin
                    dq_oen <= 0;
                    dq_out <= {din_latch[2], din_latch[2]};
                    SDRAM_DQM <= addr_latch[2][1] ? {~ds[2], 2'b11} : {2'b11, ~ds[2]};
                end else
                    SDRAM_DQM <= 4'b0000;
                a <= {3'b100, addr_latch[2][9:2]};  // auto precharge
                SDRAM_BA <= 2'b11;
            end
            if(cycle[7]) begin
                case (port[2])
                    PORT_VRAM: { vram1_ack, vram2_ack } <= { vram1_req, vram2_req };
                    PORT_VRAM1: vram1_ack <= vram1_req;
                    PORT_VRAM2: vram2_ack <= vram2_req;
                    default: ;
                endcase
            end

            // read
            // ROM, WRAM, BSRAM
            if (cycle[5] && oe_latch[0]) begin
                case (port[0])
                PORT_WRAM: wram_dout <= addr_latch[0][1] ? dq_in[31:16] : dq_in[15:0];
                PORT_ROM: begin
                    rom_dout <= addr_latch[0][1] ? dq_in[31:16] : dq_in[15:0];
                    if (!ROM_DONE_DELAY)
                        rom_done <= ~rom_done;
                end
                PORT_BSRAM: begin
                    bsram_dout <= addr_latch[0][1] ? dq_in[31:16] : dq_in[15:0];
                    if (!BSRAM_DONE_DELAY)
                        bsram_done <= ~bsram_done;
                end
                default: ;
                endcase
            end
            if (cycle[7] && oe_latch[0] && ~we_latch[0]) begin
                case (port[0])
                PORT_ROM: begin
                    if (ROM_DONE_DELAY)
                        rom_done <= ~rom_done;
                end
                PORT_BSRAM: begin
                    if (BSRAM_DONE_DELAY)
                        bsram_done <= ~bsram_done;
                end
                default: ;
                endcase
            end

            // ARAM/RV
            if (cycle[6] && oe_latch[1]) begin
                case (port[1])
                PORT_ARAM_READ: begin
                    aram_dout[7:0] <= forward_mask[0] ? forward_data[7:0] : read_half[7:0];
                    aram_dout[15:8] <= forward_mask[1] ? forward_data[15:8] : read_half[15:8];
                end
                PORT_RV: rv_dout <= read_half;
                default: ;
                endcase
            end

            // VRAM
            if (cycle[2] && oe_latch[2]) begin
                case (port[2])
                PORT_VRAM: { vram2_dout, vram1_dout } <= addr_latch[2][1] ? dq_in[31:16] : dq_in[15:0];
                PORT_VRAM1: vram1_dout <= addr_latch[2][1] ? dq_in[23:16] : dq_in[7:0];
                PORT_VRAM2: vram2_dout <= addr_latch[2][1] ? dq_in[31:24] : dq_in[15:8];
                default: ;
                endcase
            end
            if (cycle[2] && we_latch[2]) begin
                case (port[2])
                PORT_VRAM: { vram2_dout, vram1_dout } <= din_latch[2];
                PORT_VRAM1: vram1_dout <= din_latch[2][7:0];
                PORT_VRAM2: vram2_dout <= din_latch[2][7:0];
                default: ;
                endcase
            end

        end
    end
end

endmodule

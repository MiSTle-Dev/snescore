// SNES video and sound to HDMI converter
// nand2mario, 2022.9
// This is a special version for tang nano 20k as it uses less BRAM (4 vs the normal 8)

`timescale 1ns / 1ps

module snes2hdmi #(
    parameter SNES_FREQ = 21_484_400,
    parameter PIXEL_FREQ = 74_250_000
) (
	input clk,      // snes clock
	input resetn,
	input pixel_resetn,

    // snes video and audio signals
    input dotclk,
    input hblank,
    input vblank,
    input [14:0] rgb5,
    input [8:0] xs, // {x,dotclk}
    input [8:0] ys, // {field,y}

    input overlay,
    output reg [7:0] overlay_x,
    output reg [7:0] overlay_y,
    input [14:0] overlay_color,

    input [15:0] audio_l,
    input [15:0] audio_r,
    input audio_ready,
    output audio_en,

    // frame-sync pause happens during snes_refresh
    input snes_refresh,

	// video clocks
	input clk_pixel,
	input clk_5x_pixel,

    output reg pause_snes_for_frame_sync,

    // output [7:0] led,

	// output signals
	output       tmds_clk_n,
	output       tmds_clk_p,
	output [2:0] tmds_d_n,
	output [2:0] tmds_d_p
);

    localparam VIDEOID = 4;  // 1280x720
    localparam VIDEO_REFRESH = 60.0;
    localparam AUDIO_BIT_WIDTH = 16;

    // Center 256x224 at 3.5x horizontally and 3x vertically (896x672).
    localparam LEFT = 192, RIGHT = LEFT + 896;
    localparam TOP = 24, BOTTOM = TOP + 3*224;
    wire [9:0] cy, frameHeight;
    wire [10:0] cx, frameWidth;
    wire active = cx >= LEFT && cx < RIGHT && cy >= TOP && cy < BOTTOM;

    //
    // BRAM line buffer for 16 lines. Each pixel is 5:5:5 RGB
    // Each BRAM block holds 4 lines. So 16 lines needs 4 blocks.
    //
    localparam BUF_WIDTH = 4;        // 2 ^ BUF_WIDTH lines
    localparam BUF_SIZE = 1 << BUF_WIDTH;
    reg [14:0] mem [0:BUF_SIZE*256-1];
    reg [11:0] mem_portA_addr;
    reg [14:0] mem_portA_wdata;
    reg mem_portA_we;
    wire [11:0] mem_portB_addr;
    reg [14:0] mem_portB_rdata;

    // Pause on line 2 during DRAM refresh until HDMI starts reading line 0.
    // Keep the pause an even number of SNES clocks for PPU SDRAM alignment.
    reg sync_done, pause_sync;
    reg hdmi_first_line, hdmi_first_line_r, hdmi_first_line_rr;
    reg hdmi_late, hdmi_late_r, hdmi_late_rr;
    always @(posedge clk_pixel) begin
        // Field 1 can arrive 659 master clocks late after a 263-line field 0.
        hdmi_late <= pixel_resetn && ((cy == TOP && cx >= LEFT) || cy == TOP + 1);
        hdmi_first_line <= pixel_resetn && cy == TOP && cx >= LEFT && cx < LEFT + 100;
    end

    always @(posedge clk) begin
        if (!resetn) begin
            hdmi_late_r <= 0;
            hdmi_late_rr <= 0;
            hdmi_first_line_r <= 0;
            hdmi_first_line_rr <= 0;
            pause_snes_for_frame_sync <= 0;
            pause_sync <= 0;
            sync_done <= 0;
        end else begin
            hdmi_late_r <= hdmi_late;
            hdmi_late_rr <= hdmi_late_r;
            hdmi_first_line_r <= hdmi_first_line;
            hdmi_first_line_rr <= hdmi_first_line_r;
            if (pause_snes_for_frame_sync) begin
                pause_sync <= ~pause_sync;
                if ((ys[8] ? hdmi_late_rr : hdmi_first_line_rr) && pause_sync) begin
                    pause_snes_for_frame_sync <= 0;
                    sync_done <= 1;
                end
            end else if (!sync_done && ys[7:0] == 8'd2 && snes_refresh) begin
                pause_snes_for_frame_sync <= 1;
                pause_sync <= 0;
            end else if (ys[7:0] == 8'd200)
                sync_done <= 0;
        end
    end

    // BRAM port A read/write
	always_ff @(posedge clk) begin
		if (mem_portA_we) begin
			mem[mem_portA_addr] <= mem_portA_wdata;
		end
	end

    // BRAM port B read
    always_ff @(posedge clk_pixel) begin
        mem_portB_rdata <= mem[mem_portB_addr];
    end

    // Capture one pixel on each rising dot clock during active video.
    reg r_dotclk;
    always @(posedge clk) begin
        r_dotclk <= dotclk;
        mem_portA_we <= resetn && dotclk && !r_dotclk && !hblank && !vblank && ys[7:0] < 224;
        if (dotclk && !r_dotclk) begin
            mem_portA_addr <= {ys[BUF_WIDTH-1:0], xs[8:1]};
            mem_portA_wdata <= rgb5;
        end
    end

    reg [31:0] audio_sample;
    reg [15:0] audio_sample_word [1:0];
    reg        audio_sample_ack;
    reg  [1:0] audio_sample_ack_d;

    // An integer divider cannot hit 48kHz: 74250000 / 48000 / 2 = 773.4375, and the
    // truncation leaves the stream running fast, which makes sinks drop a chunk of
    // audio every few seconds. A phase accumulator keeps the fractional part.
    localparam integer AUDIO_RATE = 48000;
    localparam integer AUDIO_ACC_WIDTH = $clog2(PIXEL_FREQ + AUDIO_RATE);

    localparam [AUDIO_ACC_WIDTH-1:0] AUDIO_INC = ((AUDIO_ACC_WIDTH*2)'(AUDIO_RATE) <<< AUDIO_ACC_WIDTH) / PIXEL_FREQ;

    reg [AUDIO_ACC_WIDTH-1:0] aclk_acc;
    reg                       clk_audio /* synthesis syn_keep=1 */;
    reg                       aclk_tick;

    always @(posedge clk_pixel) begin
        aclk_acc  <= aclk_acc + AUDIO_INC;
        clk_audio <= aclk_acc[AUDIO_ACC_WIDTH-1];                 // msb of the accumulator = 48kHz
        aclk_tick <= (clk_audio != aclk_acc[AUDIO_ACC_WIDTH-1]);  // high the cycle after each edge

        // The sample word must not change on the same clk_pixel edge that toggles
        // clk_audio: the hdmi module latches it on that very edge, so data and
        // clock would race and the captured word could pick up wrong bits, which
        // is audible as noisy samples. Updating one cycle later leaves the word
        // stable for a full audio half period before it is sampled.
        if (aclk_tick) begin
            {audio_sample_word[1], audio_sample_word[0]} <= audio_sample;
            audio_sample_ack <= ~audio_sample_ack;
        end
    end

    always @(posedge clk) begin
        audio_sample_ack_d <= {audio_sample_ack_d[0], audio_sample_ack};

        if (audio_sample_ack_d[0] != audio_sample_ack_d[1])
            audio_sample <= {audio_r, audio_l};
    end

    // textdisp takes two clocks to fetch a pixel. Advance its X one
    // clock before the BRAM address, then hold X at zero through blanking.
    // A late fetch from the right margin would leak into the next line.
    reg [2:0] x_phase;
    reg [1:0] y_repeat;
    reg [7:0] x;
    reg r_active;
    always @(posedge clk_pixel) begin
        r_active <= pixel_resetn && active;
        x <= overlay_x;
        if (!pixel_resetn || !active) begin
            overlay_x <= 0;
            x_phase <= 0;
        end else begin
            // Display each pair as AAAABBB. Start the text fetch one clock early.
            x_phase <= x_phase == 3'd6 ? 3'd0 : x_phase + 1'b1;
            if (x_phase == 3'd2 || x_phase == 3'd5)
                overlay_x <= overlay_x + 1'b1;
        end

        // Hold the last row over vertical blanking so the first row is
        // fetched before the left edge, even when X stays at zero.
        if (!pixel_resetn) begin
            overlay_y <= 223;
            y_repeat <= 0;
        end else if (cx == 0) begin
            if (cy == TOP) begin
                overlay_y <= 0;
                y_repeat <= 0;
            end else if (cy > TOP && cy < BOTTOM) begin
                y_repeat <= y_repeat == 2'd2 ? 2'd0 : y_repeat + 1'b1;
                if (y_repeat == 2)
                    overlay_y <= overlay_y + 1'b1;
            end
        end
    end

    assign mem_portB_addr = {overlay_y[BUF_WIDTH-1:0], x};
    wire [14:0] bgr = overlay ? overlay_color : mem_portB_rdata;
    wire [23:0] rgb = r_active ? {bgr[4:0], 3'b0, bgr[9:5], 3'b0, bgr[14:10], 3'b0} : 24'h000000;

    // HDMI output.
    logic[2:0] tmds;

    hdmi #( .VIDEO_ID_CODE(VIDEOID),
            .DVI_OUTPUT(0),
            .VIDEO_REFRESH_RATE(VIDEO_REFRESH),
            .IT_CONTENT(1),
            .AUDIO_RATE(AUDIO_RATE),
            .AUDIO_BIT_WIDTH(AUDIO_BIT_WIDTH),
            .START_X(0),
            .START_Y(0) )

    hdmi( .clk_pixel_x5(clk_5x_pixel),
          .clk_pixel(clk_pixel),
          .clk_audio(clk_audio),
          .rgb(rgb),
          .reset( ~pixel_resetn ),
          .audio_sample_word(audio_sample_word),
          .tmds(tmds),
          .tmds_clock(),
          .cx(cx),
          .cy(cy),
          .frame_width( frameWidth ),
          .frame_height( frameHeight ) );

    // Gowin LVDS output buffer
    ELVDS_OBUF tmds_bufds [3:0] (
        .I({clk_pixel, tmds}),
        .O({tmds_clk_p, tmds_d_p}),
        .OB({tmds_clk_n, tmds_d_n})
    );

endmodule

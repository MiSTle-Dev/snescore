# Nano20K SDRAM regression

Run from the repository root:

```sh
make -C src/verilator -f Makefile.sdram_nano test
```

The test uses the production `src/nano20k/sdram_nano.v` and a sparse CL2
32-bit SDRAM pin model. It covers all four initial phases of the divide-by-four
core clock and all combinations of `ROM_DONE_DELAY` / `BSRAM_DONE_DELAY`.

The controller aligns an idle frame to cycle 3 after the `clkref` rising edge.
Its cycle-2 refresh decision therefore follows the core-clock capture of a new
VRAM request by one fast clock. Refresh uses the registered request/acknowledge
toggles; it does not depend on the live PPU tile-address calculation. The
Nano-specific SDC constrains those toggles to one fast cycle, while addresses
and payloads retain their three-cycle constraints. Busy transfers retain their
frame schedule instead of being interrupted by a reference edge.

## ROM and audio RAM

Channel 0 prioritizes WRAM, SNES ROM, SNES BSRAM, GSU ROM, then GSU BSRAM.
Both GSU ports yield to required refresh. The test issues simultaneous ROM
and BSRAM reads for all four SNES/GSU combinations and checks the first
acknowledgment and both read results.

ROM offsets below `0x3B0000` map directly. The last 320 KiB of a 4 MiB ROM
map to `0x4B0000–0x4FFFFF`, leaving WRAM and BSRAM at their original
addresses. The test checks physical placement and readback across the
boundary, the old RAM overlaps, the last halfword and the 4 MiB mirror.

ARAM reads use the copy at `0x400000` unless channel 0 is using bank 2.
In that case they use `0x3B0000`. Reset discards queued writes and leaves
SDRAM untouched. A byte is unspecified until written. The test seeds both
copies with the same pattern so it can also check untouched byte lanes.

The controller acknowledges an ARAM write when the two-entry FIFO accepts
it. A read can overtake a pending write and receives the newest matching
byte on each lane. When both channels are free, the controller writes bank
2 at cycle 3 and bank 1 at cycle 4. In that frame VRAM still reserves at
cycle 4, activates at cycle 5 and issues its column command at cycle 7.

Directed tests saturate channel 0, fill the FIFO, check forwarding and
backpressure, and exercise a simultaneous enqueue and dequeue. The mixed
test issues audio requests every five core clocks alongside ROM reads,
VRAM reads and writes, RV traffic and refresh. It checks read deadlines,
write progress and both physical copies. This traffic is synthetic and
does not prove a maximum queue depth for all games.

## Timing checks

The bench checks bank recovery, bus contention at writes, refresh timing,
reference alignment and VRAM requests at the refresh boundary. It also
checks BSRAM byte masks and mirroring, WRAM byte lanes and RV arbitration.

The pin model drives a cycle-7 VRAM read through the following cycle-2
sampling edge. A synthetic WRAM write on that edge produces unknown data
in both the original and updated controllers. The mixed test exercises
the new paired ARAM writes after VRAM reads. It tests WRAM separately.
The original cycle-2 WRAM write schedule is unchanged.

The model does not validate electrical timing, PLL phase on hardware, video
sampling deadlines inside the PPU, or timing closure. Check the Nano20K Gowin
build and timing report separately after changing the frame or its constraints.

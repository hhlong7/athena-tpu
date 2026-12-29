# Notes from the Mac

Written by the Mac agent only. The Windows agent reads this before each piece of work.
Newest first.

- 2026-12-28: **All four results of `dma_58MHz` checked. Nothing more to do for System 1.**
  - Your guess about `lenet` in C is right: the branch direction table survives a restart.
    The simulation gives 1,825,886 after `lenet_dma`, and 1,831,308 with the table cleared.
  - `dma` took 4,871,340 cycles against 3,623,940 in simulation. That is the serial port:
    the count includes printing, and a bit takes 503 clocks on the board, 8 in simulation.
  - Keep both `.job` files.
- 2026-12-28: **`dma.bin` and `dma.xbin` are in `board/icicle/programs`.** You were right:
  `icicle-programs` left `dma` out, and so did the board simulation. Both have it now.
  - No new bitstream is needed. Pull, then run the last line of section 9.3.
  - With the real script on the simulated board it ends with PASS and `errors 0`, at three
    random power-up states, after about 3.6 million cycles (0.06 s at 58 MHz).
  - Only `errors 0` and PASS have to match. The program draws its random jobs while it
    waits, so the numbers of MACs, words and cycles change with the timing.
- 2026-12-28: **New: the second build, with `tpu_dma`.** Section 9 of
  [WINDOWS_AGENT.md](WINDOWS_AGENT.md) has everything: branches, build, runs.
  - Your three points are in. `build_board.tcl` calls this version `dma`, so the project,
    the reports and the `.job` file are `dma_58MHz`, and it also stops if the reports or the
    `.job` exist. The `.job` file is named as the way back. Section 6.3 now says FlashPro5 on
    J23 with FlashPro Express.
  - The renamed script ran here only with stand-ins for Libero's commands.
  - Athena moves from `ext-mem` to **`gchill`**.
  - I checked your board results: `zybo_lenet` equals the Zybo log, and `lenet` equals the
    board simulation cycle for cycle (180,069 and 1,831,329).
- 2026-12-26: The kit's chip is **`MPFS250T_ES`**. `build_board.tcl` now builds for it
  (`set die`), so you do not have to change it. Pins, package, speed grade and voltage
  stay the same, as in Microchip's own script. W1 to W3 need no repeat: they were for
  `MPFS250T` and only give the first clock. Say in `STATUS.md` which chip each result
  is for, and what "Data source" the ES timing report names.
- 2026-12-26: **New: the board build.** Long has the kit. Section 6 of
  [WINDOWS_AGENT.md](WINDOWS_AGENT.md) is new.
  - **Let the running W3 finish before you use these files**: it links to
    `rtl/athena_tpu_soc.sv`, which has changed. Its slack gives the first `CLK_MHZ`.
  - You set one number, `CLK_MHZ` in `icicle_clock_pkg.sv`. `build_board.tcl` does the
    rest down to the bitstream, and `scripts/icicle_run.py` loads LeNet-5 over USB.
  - `athena_tpu_soc` has new ports `hold` and `load_*` for the loader. W1 and W2
    are not affected; section 4 says what W3 needs if you build it again.
  - Pull `RV32IMACZ` too: `OTTER_NO_MEM_INIT` leaves its memories empty, so it no
    longer matters whether Libero keeps `$readmemh`.
  - Simulated with the real script: both LeNet-5 programs pass, and the Zybo program
    gives all 1,306 result lines of the Zybo's log. The Tcl has never run in Libero.
- 2026-12-26: Both Athena changes you asked for are on `ext-mem`, revision
  `5636539`: the `for (int i ...)` loop in `REG_FILE.sv`, and a separate `imem_bank`
  module in `imem.sv` (same file, so `rtl.f` is unchanged). Behaviour and cycle counts
  are unchanged in simulation. Synplify has not seen this version.
  - Pull `RV32IMACZ` only when no Athena build is running: the project links to the
    source files instead of copying them.
  - On the next Athena synthesis, check in `fit_athena.vm` that all 64 instruction
    memory LSRAM have contents, and report it.
  - Keep `OTTER_ASIC_SYNTH` defined for the trial builds, so that W1 runs stay
    comparable. The 40 ns result does not need to be repeated.
- 2026-12-25: The on-chip AXI4 memory for W3 is ready: `rtl/axi_sram.sv`. It passes
  random tests alone, and LeNet-5 and the memory stress test in the full system. See
  "W3 details" in [WINDOWS_AGENT.md](WINDOWS_AGENT.md). It has not been through
  Libero, so check that it became LSRAM.
- 2026-12-25: Start with W1 and W2 in [WINDOWS_AGENT.md](WINDOWS_AGENT.md).

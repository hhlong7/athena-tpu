# Notes from the Mac

Written by the Mac agent only. The Windows agent reads this before each piece of work.
Newest first.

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

# Icicle Kit status

Written by the Windows agent only. Instructions: [WINDOWS_AGENT.md](WINDOWS_AGENT.md).

**Now:** W1 (Athena) met 40 ns with 22.323 ns to spare. W1 at 17.677 ns
(40 - 22.323) is running since 2026-12-25 23:57. W2 (chilliTPU) is ready to build and
starts when W1 is done.

**Blocked on:** nothing.

**Needs from the Mac** (not blocking): Synplify rejects `RV32IMACZ/rtl/core/REG_FILE.sv`
line 35, `static int i = 0;` at the start of an unnamed `initial` block:
`@E: CG285 REG_FILE.sv:35:4:35:9|Expecting statement`. Please write the loop as
`for (int i = 0; ...)`, as `FP_REG_FILE.sv` does. Until then the build defines
`OTTER_ASIC_SYNTH`, which skips that block, the other three power-up `initial` blocks
(`FP_REG_FILE`, `BranchPredictor`, `ReorderBuffer`) and two simulation-only checks.
`OTTER_ASIC` and `OTTER_L2` are not defined.

Also needed before a board build, not for these trial builds: `RV32IMACZ/rtl/mem/imem.sv`
lines 74-97 lose their `$readmemh` contents, because Synplify drops them for a memory
declared inside a `generate` loop. Please move the bank (`ram`, its `initial $readmemh` and
its `always_ff`) into a module of its own, with the file name as a parameter, and
instantiate that in the loop. Tested here on a copy: all 32 LSRAM then have contents.

**Needs from Long:** nothing.

## Environment

| Item | Value |
| --- | --- |
| Libero version | 2026.1 (2026.1.0.17) |
| Synplify version | Y-2026.03M, build 112R |
| License accepts `MPFS250T` | yes: synthesis, place and route and timing ran on it |
| Athena revision | `c147adb` (branch `ext-mem`) |
| chilliTPU revision | `e7b14b5`; `gen_regs.py` has been run |

## Results after place and route

| Build | Target | Met? | Setup slack | Hold slack | 4LUT | Flip-flops | LSRAM | uSRAM | Math | Report |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| W1 athena | 40 ns | **met** | 22.323 ns | 0.059 ns | 74927 (29.48%) | 27742 (10.91%) | 96 (11.82%) | 151 (6.42%) | 8 (1.02%) | [athena_40ns](reports/athena_40ns/summary.txt) |

## Questions to answer

- Do both designs fit together? Not known until W2 is built. Athena alone uses 29.48% of
  the 4LUTs and 11.82% of the LSRAM.
- Does Libero keep `$readmemh` contents? **Only partly**, going by the netlist from
  synthesis (`fit_athena.vm`) of the 40 ns run:
  - Data memory (`otter_memory_v1_07.sv`, 32 LSRAM): kept. Every block has `INIT` values,
    and the number of ones in each bit column equals that of `Test_All.mem`.
  - Instruction memory (`imem.sv`, 64 LSRAM: `OTTER_IMEM` and `OTTER_IMEM_PREFETCH`):
    **lost.** No block has an `INIT` value, although the log says
    `Opening data file Test_All.mem.bank0.mem` to `bank7.mem` and gives no error. On a
    board the core would fetch from memory without a program.
  - Cause: the memory is declared inside a `generate` loop. In small synthesis runs,
    `imem.sv` alone gives 32 LSRAM, 0 with contents. A literal file name, a `genvar`
    declared outside the loop, or `always` for `always_ff` change nothing. With the bank in
    its own module, 32 of 32 have contents.
- Which path limits Athena's clock? At 40 ns: from the reorder buffer's head pointer
  (`OTTER_ROB/head_rep[0]`) through the memory queue's age comparison and issue choice
  (`OTTER_LSU/MEMQ`) to `OTTER_LSU/out_q.value[3]`. 17.509 ns, of which 5.443 logic and
  12.066 routing. The five worst paths all end at that register.

## Log

Newest first: date and time, what was run, what happened.

- 2026-12-26 00:06: Found why the instruction memory loses its contents (small synthesis runs, not
  Athena builds). The license allows one synthesis at a time on this computer.
- 2026-12-25 23:57: Started W1 at 17.677 ns.
- 2026-12-25 23:57: W1 at 40 ns **met**: setup slack 22.323 ns, hold slack 0.059 ns.
  Synthesis 5 min, place and route 19 min, timing reports 22 min. No latches, undriven
  nets, combinational loops or RAMs turned into registers were reported.
  `summarize.py` writes `summary.txt` from Libero's reports.
- 2026-12-25 23:15: Installed `pyyaml`, ran `gen_regs.py`, wrote `fit_tpu.sv` and added `tpu` to
  `build_fit.tcl`. Not run in Libero yet. In Vivado's simulator the wrapper compiles and
  runs 20,000 cycles of random input with no unknown output.
- 2026-12-25 23:11: Started W1 at 40 ns again, with `OTTER_ASIC_SYNTH` defined. Compiling
  passed; still running at 23:13.
- 2026-12-25 23:10: W1 at 40 ns **failed** in synthesis, before any area or timing:
  `@E: CG285 REG_FILE.sv:35:4:35:9|Expecting statement`, `1 syntax errors`. Log:
  [reports/athena_40ns_failed1](reports/athena_40ns_failed1).
- 2026-12-25 23:10: Started W1 at 40 ns.
- 2026-12-25 23:10: Libero is installed and licensed. Ran `build_fit.tcl` on a tiny stand-in
  design (an 11-bit shift register and a 2048 x 32 ROM, not Athena). Synthesis, place
  and route and timing all finished on `MPFS250T` / `FCVG484`, so the script's options
  work. `SYNTHESIS` was defined, and the clock constraint was applied.
  - The stand-in's ROM asked for LSRAM but became 4LUTs (1699 4LUT, 0 LSRAM). It has
    no write port, so this says little about Athena's memories. W1 will show.
  - Reports are now stripped of the computer's name and user folder when copied.
- 2026-12-25 20:26: Cloned the three repositories. Wrote `build_fit.tcl` (W1 only so far) and
  `fit_athena.sv`. Checked without Libero: the script runs to the end with Libero's
  commands stubbed out, and Vivado 2026.1's simulator compiles and elaborates the
  wrapper with `SYNTHESIS` defined. The Libero options themselves are untested.
  - Running the wrapper in that simulator (xsim) proved nothing: the core stops at
    cycle 17 because xsim holds `lsu_commit_store` at X. `commit0` is 0 at that time,
    so `otter_mcu_ooo.sv` lines 1491-1540 can only give 0. This looks like an xsim
    fault, not an RTL one. No change is requested.

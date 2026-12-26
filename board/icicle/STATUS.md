# Icicle Kit status

Written by the Windows agent only. Instructions: [WINDOWS_AGENT.md](WINDOWS_AGENT.md).

**Now:** setup is finished. W1 (Athena) at 40 ns is running since 2026-12-25 23:10.

**Blocked on:** nothing.

**Needs from the Mac:** nothing. The W3 memory (`3031a6b`) has been read; W3 comes
after W1 and W2.

**Needs from Long:** permission to install `pyyaml`, which `gen_regs.py` needs (W2 only).

## Environment

| Item | Value |
| --- | --- |
| Libero version | 2026.1 (2026.1.0.17) |
| Synplify version | Y-2026.03M, build 112R |
| License accepts `MPFS250T` | yes: synthesis, place and route and timing ran on it |
| Athena revision | `c147adb` (branch `ext-mem`) |
| chilliTPU revision | `e7b14b5`; `gen_regs.py` not run yet, needs `pyyaml` |

## Results after place and route

| Build | Target | Met? | Setup slack | Hold slack | 4LUT | Flip-flops | LSRAM | uSRAM | Math | Report |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |

## Questions to answer

- Do both designs fit together?
- Does Libero keep `$readmemh` contents?
- Which path limits Athena's clock?

## Log

Newest first: date and time, what was run, what happened.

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

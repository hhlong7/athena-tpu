# Icicle Kit status

Written by the Windows agent only. Instructions: [WINDOWS_AGENT.md](WINDOWS_AGENT.md).

**Now:** setup is partly done. The W1 script and wrapper are written but have not run
in Libero. No build has been run.

**Blocked on:** Libero SoC 2026.1 is still installing, and no license is set up yet.

**Needs from the Mac:** nothing.

**Needs from Long:** finish the Libero 2026.1 install, set up a license that
accepts `MPFS250T` (the free Silver one), and allow `pyyaml` to be installed (W2 only).

## Environment

| Item | Value |
| --- | --- |
| Libero version | 2026.1, installing |
| Synplify version | |
| License accepts `MPFS250T` | not checked yet |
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

- 2026-12-25 20:26: Cloned the three repositories. Wrote `build_fit.tcl` (W1 only so far) and
  `fit_athena.sv`. Checked without Libero: the script runs to the end with Libero's
  commands stubbed out, and Vivado 2026.1's simulator compiles and elaborates the
  wrapper with `SYNTHESIS` defined. The Libero options themselves are untested.
  - Running the wrapper in that simulator (xsim) proved nothing: the core stops at
    cycle 17 because xsim holds `lsu_commit_store` at X. `commit0` is 0 at that time,
    so `otter_mcu_ooo.sv` lines 1491-1540 can only give 0. This looks like an xsim
    fault, not an RTL one. No change is requested.

# Instructions for the Windows agent (Libero)

You are a coding agent on Long's Windows laptop. Another agent, on Long's Mac,
owns the RTL and the simulations. You own everything that needs Libero SoC. The two
of you talk only through this repository, so **what is not pushed did not happen**.

**Your goal now:** a trial build that answers three questions. Does Athena fit the
FPGA on the PolarFire SoC Icicle Kit, does chilliTPU, and how fast does each run? No
board is needed. Do not build a bitstream or program anything.

Read first: this file, the [project README](../../README.md), then
[STATUS.md](STATUS.md) and [MAC_NOTES.md](MAC_NOTES.md) for where things stand.

## 1. Rules

1. Work on the branch `icicle`. Never push to `main`, and never force-push.
2. Change files only under `board/icicle/`. Do not edit `rtl/`, `sw/`, `tb/`, Athena
   or chilliTPU. If the RTL must change, write the request in `STATUS.md` under
   "Needs from the Mac", with the exact error, file and line.
3. Report what the tool printed. Never estimate a number and never call a failed run
   a pass. If a run fails, push the error message.
4. This repository is public. Keep out license files, host IDs, account names,
   e-mail addresses and `C:\Users\...` paths. Look through the staged changes
   (`git diff --cached`) each time.
5. Keep Libero project folders out too. What belongs here is scripts, constraints,
   and text reports under 1 MB each.
6. Long does these, not you: create the Microchip account, request the license,
   accept license terms, install software. Tell Long what is needed and wait.
7. Do not buy the board or tell Long to. This build is what decides whether it is
   worth buying.

## 2. Set up

**Software**

- Libero SoC **v2025.2 or later**, with its Synplify Pro. Microchip's current
  [Icicle Kit reference design](https://github.com/polarfire-soc/icicle-kit-reference-design)
  needs that version and says any free or paid Libero license works. The free one is
  called Silver. Confirm that yours accepts `MPFS250T` before anything else.
- Git, and Python 3 with `pyyaml`.

**Folders.** Libero fails on long paths, so keep everything short:

```powershell
mkdir C:\fpga
cd C:\fpga
git clone -b icicle https://github.com/hhlong7/athena-tpu
git clone -b ext-mem https://github.com/hhlong7/athena-core RV32IMACZ
git clone https://github.com/hhlong7/chiliTPU chilliTPU
cd chilliTPU
python scripts/gen_regs.py
```

`gen_regs.py` writes `rtl/pkg/dnn_regs_pkg.sv`, which synthesis needs. Put Libero
projects in `C:\fpga\build\`, outside every repository.

This file was written against Athena `c147adb` and chilliTPU `e7b14b5`. Record what
you actually build in `STATUS.md`.

**Part settings,** from Microchip's reference design script:

| `new_project` option | Value |
| --- | --- |
| `-family` | `PolarFireSoC` |
| `-die` | `MPFS250T` (the older kit has `MPFS250T_ES`; use the plain one) |
| `-package` | `FCVG484` |
| `-speed` | `STD` |
| `-die_voltage` | `1.05` |
| `-part_range` | `EXT` |

Copy the `-adv_options` lines from that script too.

## 3. Things that differ from the Zybo build

Check each of these; they are the likely causes of trouble.

- **Power-up values.** PolarFire flip-flops start in an unknown state, unlike
  Xilinx's. Everything must come out of reset properly, so never rely on
  `logic x = 1'b1;` in your own files. Athena's `initial` blocks for its register
  files, reorder-buffer banks and branch table are not needed for correct operation;
  if Synplify ignores them, note the warning and go on.
- **Memory contents.** Athena's program is loaded with `$readmemh` in
  `rtl/mem/otter_memory_v1_07.sv` and `rtl/mem/imem.sv`. Find out from the
  synthesis log and Microchip's "Inferring PolarFire RAM Blocks" note whether
  Libero keeps those contents. It does not matter for a trial build, but the board
  build depends on it, so answer it in `STATUS.md`.
- **RAM style.** The RTL says `(* ram_style = "block" *)`, which is Vivado's
  spelling; Synplify's is `syn_ramstyle`. Check that the big memories became LSRAM.
  If one turned into registers, set the attribute from a constraint file instead of
  editing the RTL.
- **The `SYNTHESIS` macro** must be defined, or `imem.sv` compiles its simulation
  model. Do **not** define `OTTER_ASIC` or `OTTER_L2`.
- **SystemVerilog.** Every file is `.sv`. Turn SystemVerilog on, and compile in the
  listed order: the packages must come first.
- **LUT size.** PolarFire LUTs have 4 inputs and Xilinx's have 6, so expect more of
  them. Do not compare the two counts directly; use the percentage of the device.

## 4. The three builds

Write one Tcl script, `board/icicle/build_fit.tcl`, that takes the build name and
the clock period as arguments, creates the project, runs `SYNTHESIZE`, `PLACEROUTE`
and `VERIFYTIMING`, and copies the reports out. Run it without the GUI:

```powershell
libero SCRIPT:build_fit.tcl "SCRIPT_ARGS:athena 40" LOGFILE:build_fit.log
```

Each build needs a small wrapper, `board/icicle/fit_<name>.sv`:

- Its only pins are `clk`, `rst_n`, `si` (serial in) and `so` (serial out).
- Feed every input of the design from a shift register fed by `si`.
- Register every output, XOR them all together, and register that into `so`.
  Without this, synthesis deletes logic whose outputs go nowhere and the area comes
  out too small.
- Bring `rst_n` in through a two-flip-flop synchronizer. Athena's `RESET` is active
  high; check the polarity of chilliTPU's.

| Build | What is inside | Sources |
| --- | --- | --- |
| **W1** `athena` | `OTTER_MCU #(.XMEM(0))` | files in `RV32IMACZ/rtl.f`, in order |
| **W2** `tpu` | chilliTPU's `mt_top`, default parameters | the `rtl/` lines of `chilliTPU/tb/mt_top/files.f`, in order |
| **W3** `soc` | `athena_tpu_soc` with its `m_axi_*` pins on an on-chip memory | all of the above, then `athena-tpu/rtl/*.sv` |

**W1 details**

- In the wrapper tie `INTR` low, `IOBUS_READY` high, `XMEM_READY`, `XMEM_RVALID`
  and `XMEM_RDATA` low, and `XMEM_IDLE` high. Tie the program-loading inputs
  (`LOAD_*`) low; their comments are in `RV32IMACZ/rtl/core/otter_mcu_ooo.sv`. The
  other inputs come from the shift register.
- The memories read `Test_All.mem` and `Test_All.mem.bank0.mem` to
  `Test_All.mem.bank7.mem` from the synthesis folder. Make them from
  `RV32IMACZ/board/zybo/coremark.mem`: the first is a copy, and bank *b* holds every
  eighth line, starting at line *b* and counting from 0. The Tcl procedure
  `otter_prepare_mem` in `RV32IMACZ/tools/vivado/otter_common.tcl` does exactly this
  and uses no Vivado commands, so copy it.

**W3 details**

- `rtl/axi_sram.sv` is the on-chip memory that stands in for DDR. In the wrapper,
  connect its port to the `m_axi_*` pins of `athena_tpu_soc`, name for name, and
  leave `FILE` empty. Both resets are active high. `tb/axi_ram.sv` is simulation
  only; do not use it.
- It must become LSRAM. As a check, Yosys maps it to 64 of Xilinx's 36 Kbit block
  RAMs, about 60 LUTs and about 64 flip-flops. If Libero gives thousands of either,
  the memory was not recognized: report it.
- If the FPGA runs out of LSRAM, build with `BYTES` set to `128 * 1024`. LeNet-5
  still fits. Report both results.
- Feed `io_rdata` from the shift register. The memory files are the same as for W1.
- Do W1 and W2 first. Start W3 at the slower of the two clocks they met.

**Clock targets.** Start W1 at 40 ns (25 MHz) and W2 at 20 ns (50 MHz). Then:

- If it meets timing, set the period to the old period minus the worst setup slack,
  and run again. Stop after the first target that fails, or after four runs.
- If it fails, set the period to the old period plus the missing slack, and run again.
- The result is the fastest target that **met** timing after place and route. Do not
  report a frequency worked out from slack as if it had been built.

For comparison, on the Xilinx Zybo Z7-20 after place and route: Athena took 41,959
LUTs (79%), 22,859 flip-flops, 48 block RAMs and 6 DSPs at 35.7 MHz; chilliTPU took
24,346 LUTs (46%), 94 block RAMs and 24 DSPs at 50 MHz.

## 5. What to save for each run

In `board/icicle/reports/<build>_<period>ns/`, as text:

- `summary.txt`: tool version, Git revisions built, clock target, met or not, worst
  setup and hold slack with their corners, and the used, available and percent of
  4LUTs, flip-flops, LSRAM, uSRAM and math blocks. Take every value from the tool's
  reports.
- The area report after place and route.
- The five worst setup paths, with start point, end point, and the logic and routing
  delay of each. The Mac agent needs these to speed up the RTL.
- Synthesis warnings about latches, black boxes, undriven nets, ignored `initial`
  values, combinational loops, and RAMs that became registers. Give a count and the
  first few of each kind, not the whole log.

## 6. How to report

Two files, one writer each, so that they never conflict:

- **`STATUS.md` is yours.** Rewrite its top part each time so that it is always
  current, and add a line to the log at the bottom.
- **`MAC_NOTES.md` is the Mac agent's.** Read it; do not edit it.

Before each piece of work, run `git pull --rebase` and read `MAC_NOTES.md`. Push:

- when setup is finished,
- when a long run starts (say what is running and since when),
- after **every** finished run, passed or failed,
- as soon as you are blocked.

Start every Git message with `icicle:` and say the result, for example "icicle: W1
met 40 ns" with the percentage from the report.

If you are blocked, try to solve it for about 30 minutes. Then push what you have
with the error text, and carry on with another build if you can.

## 7. Done when

- W1 and W2 each have a clock that met timing after place and route, or a clear
  reason why they do not fit.
- `STATUS.md` answers its three questions. Until W3 is built, "do both fit
  together?" is the sum of W1 and W2; say that it is a sum.
- Everything needed to repeat the builds is pushed: script, wrappers, constraints.

Then stop and tell Long. The board work (clock, reset, UART, DDR) is planned after
these results.

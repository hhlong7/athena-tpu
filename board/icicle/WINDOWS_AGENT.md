# Instructions for the Windows agent (Libero)

You are a coding agent on Long's Windows laptop. Another agent, on Long's Mac,
owns the RTL and the simulations. You own everything that needs Libero SoC. The two
of you talk only through this repository, so **what is not pushed did not happen**.

**Your goal now:** LeNet-5 running on the PolarFire SoC Icicle Kit, on Athena and
chilliTPU together. Long has the kit. The trial builds (sections 3 to 5) find how fast
each part runs; the board build (section 6) makes the bitstream and runs LeNet-5. Let
the W3 run you have started finish, then do section 6.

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
7. Write to the kit only when Long says it is connected and that you may. Ask before
   the first time: it replaces the FPGA design the kit came with. Never write the boot
   memory (eNVM) or the eMMC.

## 2. Set up

**Software**

- Libero SoC **v2025.2 or later**, with its Synplify Pro. Microchip's current
  [Icicle Kit reference design](https://github.com/polarfire-soc/icicle-kit-reference-design)
  needs that version and says any free or paid Libero license works. The free one is
  called Silver. Confirm that yours accepts the chip before anything else.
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
| `-die` | `MPFS250T` for the trial builds, **`MPFS250T_ES` for the board build**: Long's kit has that chip |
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

## 4. The trial builds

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

**W3** `soc`: both designs with `axi_sram`, in `fit_soc.sv`. One finished run is enough:
its slack gives the first clock for section 6, and further steps are done there, on the
real top level. `athena_tpu_soc` has since gained the loader's ports. To build W3 again,
tie `hold`, `load_req`, `load_we`, `load_addr` and `load_wdata` low in `fit_soc.sv`, and
add `RV32IMACZ/board/uart.sv` to its sources.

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

## 6. The board build

`icicle_top.sv` is the whole system: PLL, reset, Athena, chilliTPU, 256 KB of on-chip
memory (`rtl/axi_sram.sv`) and a loader on the USB serial port. LeNet-5 is **not** in
the bitstream. The computer sends it over USB, so one bitstream runs every program and
no memory contents have to survive Libero.

It passes in simulation, with the real loading script, with the macros below and with
random power-up values. **None of the Tcl has run in Libero**: it was only checked with
stand-ins for Libero's commands. Expect to fix something, most likely the two
`create_and_configure_core` calls. You may edit every file in `board/icicle/`.

### 6.1 Set the clock

One number, in `icicle_clock_pkg.sv`:

```systemverilog
localparam int CLK_MHZ = 50;
```

The PLL, the timing constraints and the serial port all follow it. Whole MHz only.
Take W3's result, rounded **down** to a whole MHz: 1000 / (period - setup slack). If W3
met 16.726 ns, that is 59 or a little more. If W3 did not finish, start at 50, which W1
and W2 both met alone. The trial builds were for `MPFS250T`, so their timing is only a
first guess here: `MPFS250T_ES` has to meet timing in its own run. Then step as in section 4, and leave the file at the fastest
value that met timing.

### 6.2 Build

Pull `athena-tpu` (`icicle`) and `RV32IMACZ` (`ext-mem`) first, when no build is
running: projects link to the source files. Athena must have the
`OTTER_NO_MEM_INIT` macro: `git -C ../../../RV32IMACZ grep OTTER_NO_MEM_INIT` must
print lines from `imem.sv` and `otter_memory_v1_07.sv`.

```powershell
libero SCRIPT:build_board.tcl "SCRIPT_ARGS:build" LOGFILE:build_board.log
```

It stops with an error, and makes no bitstream, if timing is not met or if the clock in
the timing report is not the one asked for. Check these once by hand:

- The PLL's configured output is `CLK_MHZ`, and `*derived*.sdc` has a 20 ns clock on
  `REF_CLK_50MHz` and the PLL output. If the constraints did not reach synthesis and
  place and route, the slack means nothing.
- `axi_sram`'s memory, Athena's data memory and both instruction memories became LSRAM.
  If the FPGA runs out, set `BYTES` to `128 * 1024` in `icicle_top.sv`: LeNet-5 still
  fits.
- Pins and voltages in the pin report equal `icicle.pdc`. They come from Microchip's
  reference design.
- No flip-flop relies on a power-up value.

Copy the area and timing into `STATUS.md` as for W1. `summarize.py` expects the names
of the trial builds; extend it.

### 6.3 Program the kit

Ask Long first (rule 7). The kit's chip is `MPFS250T_ES`, which Long read from its
label. `build_board.tcl` builds for it.

- Jumpers J9 and J24 closed (embedded FlashPro6). Micro-USB to **J33** for programming
  and to **J11** for the serial ports, then power.

```powershell
libero SCRIPT:build_board.tcl "SCRIPT_ARGS:program" LOGFILE:program_board.log
```

LED0 then blinks. Microchip's design can be put back with the `BASE_DESIGN_ES` job file
from the releases of its icicle-kit-reference-design. Use the `ES` one.

### 6.4 Run LeNet-5

From `C:\fpga\athena-tpu`, with `python -m pip install pyserial` done once:

```powershell
python scripts/icicle_run.py
python scripts/icicle_run.py lenet --port COM5 --save board/icicle/results/lenet.txt
python scripts/icicle_run.py zybo_lenet --port COM5 --save board/icicle/results/zybo_lenet.txt
```

The first line lists the ports; use the first of the kit's four (interface 0). Loading
takes about 10 seconds. The script checks that the memory holds what was sent, runs the
program and prints the comparison:

- `lenet`: one digit with chilliTPU and in C on Athena alone. In simulation: about
  180,000 against 1,831,300 cycles.
- `zybo_lenet`: the program that ran on the Zybo. Every cycle count and output byte
  must equal the Zybo's log.

If a program fails or a count differs, push the saved output and say so in `STATUS.md`.
Do not change `sw/` or `rtl/`.

| Symptom | Look at |
| --- | --- |
| LED0 does not blink | PLL not locked, or `DEVICE_INIT_DONE` never high |
| LED0 blinks, no answer | wrong one of the four ports; `UART_TXD` and `UART_RXD` swapped |
| "does not hold what was sent" | memory mapping, hold time, or timing not really met |
| LED3 on | the program failed, or an AXI error |

## 7. How to report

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

## 8. Done when

- `icicle_top` met timing at a clock you can name, and the next step up did not.
- LeNet-5 and the Zybo program both ended with PASS on the kit, and their output is in
  `board/icicle/results/`.
- `STATUS.md` says which revisions were built, the clock, the area, and the results.
- Everything needed to repeat it is pushed.

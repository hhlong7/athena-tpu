# Icicle Kit status

Written by the Windows agent only. Instructions: [WINDOWS_AGENT.md](WINDOWS_AGENT.md).

**Now: the second build runs on the kit.** `dma_58MHz` (with `tpu_dma` and `mem_arb`) met 58 MHz
with 1.881 ns of setup slack and is programmed on Long's kit. All four programs of section
9.3 **PASS**, so everything in section 9.4 is done.

| Program | Result on `dma_58MHz` | Output |
| --- | --- | --- |
| `lenet_dma` | **PASS**, 4 of 4 digits, 0 wrong bytes. 72,544 cycles (1.251 ms) a digit, 54,985 (0.948 ms) overlapped: 2.48 and 3.27 times as fast as the first bitstream | [lenet_dma.txt](results/dma_58MHz/lenet_dma.txt) |
| `lenet` | **PASS**, 0 wrong bytes. 179,995 cycles with chilliTPU, 1,824,893 in C (see the log for the C count) | [lenet.txt](results/dma_58MHz/lenet.txt) |
| `zybo_lenet` | **PASS**, 1306 of 1306 result lines equal the Zybo's | [zybo_lenet.txt](results/dma_58MHz/zybo_lenet.txt) |
| `dma` | **PASS**, errors 0: 48 random jobs (180,825 MACs) and 40 copies (12,654 words) while Athena used the same memory. Athena waited 16,396 of 4,871,340 cycles | [dma.txt](results/dma_58MHz/dma.txt) |

### The first build, `board_58MHz`

It is no longer on the kit; `board_58MHz.job` is kept as the way back.

`icicle_top` (Athena + chilliTPU) ran at **58 MHz** on Long's kit, chip `MPFS250T_ES`, and both
programs **PASS**:

| Program | Result on the kit at 58 MHz | Output |
| --- | --- | --- |
| `lenet` | 4 of 4 digits right with chilliTPU and in C, 0 wrong bytes. 180,069 cycles (3.105 ms) a digit with chilliTPU, 1,831,329 cycles (31.575 ms) in C: 10.2 times as fast | [lenet.txt](results/lenet.txt) |
| `zybo_lenet` | 1306 of 1306 result lines equal the Zybo's log, all cycle counts included | [zybo_lenet.txt](results/zybo_lenet.txt) |

58 MHz met timing with 0.823 ns of setup slack; the next step tried, 60 MHz, did not, nor did
65 MHz. 59 was not tried. Fastest targets met alone, for the chip `MPFS250T`: Athena 16.726 ns
(59.8 MHz), chilliTPU 8.245 ns (121.3 MHz), both together 16.726 ns (59.8 MHz). Everything in
section 8 of the instructions is done.

### Open

**Blocked on:** nothing.

**Needs from the Mac:** nothing. Both changes in Athena `5636539` also work in the full
synthesis of W3: `REG_FILE.sv` compiles, and all 64 LSRAM of the instruction memory have
contents.

**Needs from Long:** nothing. Not checked: that LED0 blinks, and the core voltage at `TP_VDD`
(J45 on 1.05 V, going by a photo).

## Environment

| Item | Value |
| --- | --- |
| Libero version | 2026.1 (2026.1.0.17) |
| Synplify version | Y-2026.03M, build 112R |
| License accepts `MPFS250T` | yes: synthesis, place and route and timing ran on it |
| Athena revision | W1: `c147adb`; W3: `5636539`; `board_*` builds: `8da2126` (branch `ext-mem`); `dma_58MHz`: `1940747` (branch `gchill`) |
| chilliTPU revision | `e7b14b5`; `gen_regs.py` has been run |

## Results after place and route

`board` and `dma` are for `MPFS250T_ES`, W1 to W3 are for `MPFS250T`. The timing report for
`MPFS250T_ES` names the data source "Production".

| Build | Target | Met? | Setup slack | Hold slack | 4LUT | Flip-flops | LSRAM | uSRAM | Math | Report |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| dma | 58 MHz (17.241 ns) | **met** | 1.881 ns | 0.033 ns | 115668 (45.50%) | 60349 (23.74%) | 388 (47.78%) | 288 (12.24%) | 176 (22.45%) | [dma_58MHz](reports/dma_58MHz/summary.txt) |
| board | 58 MHz (17.241 ns) | **met** | 0.823 ns | 0.058 ns | 113986 (44.84%) | 59330 (23.34%) | 388 (47.78%) | 282 (11.99%) | 176 (22.45%) | [board_58MHz](reports/board_58MHz/summary.txt) |
| board | 60 MHz (16.667 ns) | **not met** | -0.424 ns | 0.028 ns | 114019 (44.85%) | 59332 (23.34%) | 388 (47.78%) | 282 (11.99%) | 176 (22.45%) | [board_60MHz](reports/board_60MHz/summary.txt) |
| board | 65 MHz (15.385 ns) | **not met** | -1.673 ns | 0.033 ns | 113962 (44.83%) | 59332 (23.34%) | 388 (47.78%) | 282 (11.99%) | 176 (22.45%) | [board_65MHz](reports/board_65MHz/summary.txt) |
| W3 soc | 16.726 ns | **met** | 1.385 ns | 0.029 ns | 114071 (44.88%) | 59352 (23.35%) | 388 (47.78%) | 281 (11.95%) | 176 (22.45%) | [soc_16.726ns](reports/soc_16.726ns/summary.txt) |
| W2 tpu | 8.245 ns | **met** | 0.221 ns | 0.028 ns | 33555 (13.20%) | 26892 (10.58%) | 164 (20.20%) | 130 (5.53%) | 168 (21.43%) | [tpu_8.245ns](reports/tpu_8.245ns/summary.txt) |
| W2 tpu | 8.178 ns | **not met** | -0.067 ns | 0.041 ns | 33664 (13.24%) | 26899 (10.58%) | 164 (20.20%) | 130 (5.53%) | 168 (21.43%) | [tpu_8.178ns](reports/tpu_8.178ns/summary.txt) |
| W2 tpu | 20 ns | **met** | 11.822 ns | 0.035 ns | 33193 (13.06%) | 26842 (10.56%) | 164 (20.20%) | 130 (5.53%) | 168 (21.43%) | [tpu_20ns](reports/tpu_20ns/summary.txt) |
| W1 athena | 16.523 ns | **not met** | -0.210 ns | 0.066 ns | 75036 (29.52%) | 27877 (10.97%) | 96 (11.82%) | 151 (6.42%) | 8 (1.02%) | [athena_16.523ns](reports/athena_16.523ns/summary.txt) |
| W1 athena | 16.726 ns | **met** | 0.203 ns | 0.064 ns | 75120 (29.55%) | 27877 (10.97%) | 96 (11.82%) | 151 (6.42%) | 8 (1.02%) | [athena_16.726ns](reports/athena_16.726ns/summary.txt) |
| W1 athena | 17.677 ns | **met** | 0.951 ns | 0.061 ns | 75114 (29.55%) | 27877 (10.97%) | 96 (11.82%) | 151 (6.42%) | 8 (1.02%) | [athena_17.677ns](reports/athena_17.677ns/summary.txt) |
| W1 athena | 40 ns | **met** | 22.323 ns | 0.059 ns | 74927 (29.48%) | 27742 (10.91%) | 96 (11.82%) | 151 (6.42%) | 8 (1.02%) | [athena_40ns](reports/athena_40ns/summary.txt) |

## Questions to answer

- Do both designs fit together? **Yes**, built together in W3 with the 256 KB on-chip memory
  `axi_sram`: 4LUT 44.88%, flip-flops 23.35%, LSRAM 47.78%, uSRAM 11.95%, Math 22.45% of
  `MPFS250T`. `axi_sram` became 128 LSRAM.
- Which path limits both together? From one bit of the program counter to another
  (`CPU/pc_out[6]` to `CPU/pc_out[14]`): 15.248 ns, of which 4.449 logic and 10.799 routing.
  It is inside Athena, as are the next four.
- Which path limits the board build? At 65 MHz (not met): from the store buffer's entry
  count (`OTTER_LSU/STORE_BUFFER/count_q_fast[1]`) to the enable of the data cache's
  replacement bits (`OTTER_LSU/DCACHE/TAGS/g_plru.tree[0]`): 16.685 ns, of which 5.732 logic
  and 10.953 routing. On the way it goes through the store buffer's address compare,
  `dcache_miss_start`, `x_addr[18]` and `tpu_sel` in `athena_tpu_soc`. The 20 worst paths all
  go from the store buffer to `g_plru.tree`. At 58 MHz (met): from the reorder buffer's head
  pointer (`OTTER_ROB/head_rep[0]`) to `OTTER_LSU/out_q.value[1]`: 16.205 ns, of which 4.799
  logic and 11.406 routing. At 60 MHz (not met) it is the same kind of path as at 65 MHz: 16.714 ns,
  of which 5.961 logic and 10.753 routing, and the 20 worst all end in `g_plru.tree`.
- What did `tpu_dma` and `mem_arb` cost? `dma_58MHz` against `board_58MHz`: +1682 4LUT, +1019
  flip-flops, +6 uSRAM, the same LSRAM and Math.
- Did they become the slowest path? No. The five worst paths of `dma_58MHz` go from the reorder
  buffer's head pointer (`OTTER_ROB/head_rep[0]`) to the reset or load pins of the `OTTER_LSU/ld`
  register: 15.062 ns, of which 4.374 logic and 10.688 routing. None goes through `ARBITER`, `DMA`
  or `dma_sel`.
- Does Libero keep `$readmemh` contents? **Yes since Athena `5636539`**: in the netlist of W3
  all 64 LSRAM of the instruction memory and all 32 of the data memory have `INIT` values.
  With `c147adb` **only partly**, going by the netlist from synthesis (`fit_athena.vm`) of
  the W1 run at 40 ns:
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
- Which path limits Athena's clock? At 16.726 ns: from the program counter
  (`pc_out_rep_rep[3]`) to an address pin of an instruction memory LSRAM
  (`OTTER_IMEM/ram_2_1_ram_2_0_0`, `A_ADDR[4]`). 16.026 ns, of which 4.445 logic and 11.581
  routing. The five worst paths all go from the program counter to `OTTER_IMEM`. At
  17.677 ns and 40 ns the worst paths ended in the register `OTTER_LSU/out_q.value` instead, coming
  from the reorder buffer's head pointer through the memory queue (`OTTER_LSU/MEMQ`). At
  16.523 ns (not met) the worst paths go from the same head pointer to the `OTTER_LSU/ld`
  register: 16.579 ns, of which 4.273 logic and 12.306 routing.
- Which path limits chilliTPU's clock? At 8.178 ns (not met): from a math block of an output
  stage (`u_core/g_out[0].u_slice/u_out/WideMult_0_0`) to the synchronous reset or load pin
  (`SLn`) of `out_data[1]` in the same stage. 7.935 ns, of which 3.557 logic and 4.378
  routing. The five worst paths are all of this kind, as they were at 20 ns and 8.245 ns.

## Log

Newest first: date and time, what was run, what happened.

- 2026-12-28: `dma` **PASS** on `dma_58MHz`, errors 0, with the program from `804c8e6`. One run that
  reached the board; the tries before it got no answer because the kit had no power.
  - The kit's first port is now COM14 on this computer. It was COM4.
- 2026-12-28 18:26: On `dma_58MHz`, `lenet_dma`, `lenet` and `zybo_lenet` **PASS**; `dma` stopped with
  `ERROR: no program 'dma'`. The saved files are the first run of each program.
  - `lenet` in C took 1,824,893 cycles, 0.35% fewer than the 1,831,329 of the first bitstream, which is
    more than the 0.1% allowed, so it was repeated. Right after `lenet_dma`: 1,825,899, twice. Right
    after `zybo_lenet` or `lenet`: 1,831,335 and 1,831,328. So the count depends on the program that
    ran before, nearly all of it in conv1. Probably state that a restart does not clear, such as the
    branch predictor; that was not checked. No wrong bytes in any run.
  - With chilliTPU, all five `lenet` runs took 179,962 to 179,995 cycles. `lenet_dma` was run three
    times: 72,535 to 72,544 cycles, and 54,983 to 54,985 overlapped.
- 2026-12-28: Programmed the kit with `dma_58MHz.job` through FlashPro Express and the FlashPro5 on
  J23: `PROGRAM PASSED`. Read back: design `icicle_top`, checksum 7B6D, the same as the job file.
- 2026-12-28 18:14: `dma_58MHz` **met** timing at the first try: setup slack 1.881 ns, hold slack
  0.033 ns, no violations. Bitstream made (`dma_58MHz.job`, kept out of this repository). It
  programs the fabric and sNVM, like the first one.
  - Synthesis 7 min, place and route 32 min, timing reports 17 min.
  - All 7 pins are as in `icicle.pdc`. No latches, undriven nets or combinational loops were
    reported.
  - `board_58MHz.job` still has the same SHA-256 as before.
- 2026-12-28 17:16: Started `dma_58MHz`: athena-tpu `57c6245`, Athena `1940747` (`gchill`), chilliTPU
  `e7b14b5`. The renamed `build_board.tcl` ran in Libero as far as synthesis, with the PLL at 58 MHz.
  `board_58MHz.job` is unchanged, and a second copy is kept outside the build folder.
- 2026-12-28: `lenet` and `zybo_lenet` **PASS** on the kit at 58 MHz, over the first port of J11, one
  run each. Loading took 10.8 s and 7.9 s, and the memory held what was sent.
- 2026-12-28 16:46: Programmed the kit with `board_58MHz.job`: `PROGRAM PASSED`, 1 min 34 s. Read
  back afterwards: design `icicle_top`, checksum 24F1, the same as the job file.
  - Done with FlashPro Express and the exported job, not with `build_board.tcl program`, and through an
    external FlashPro5 on J23. J9 has no cap on this kit, so the embedded FlashPro6 (J33) cannot
    reach the FPGA: `TDO stuck at 1`, scan chain failed.
  - The FlashPro5 needed the driver from Libero's `fp_drivers/FP5_drivers`, and J11 needed
    Silicon Labs' CP210x driver.
  - Before, the kit held `MPFS_ICICLE_KIT_BASE_DESIGN`. `DEVICE_INFO` says
    `Device Integrity Status : FAIL` both before and after, with all integrity bits zero; cause not known.
- 2026-12-26: Prepared the kit; it has not been powered on or programmed.
  - **Core voltage:** jumper J45 was on 1 V, the default in the ES kit's guide (UG0882). The build
    and its timing are for 1.05 V, so Long reports having moved J45 to 1.05 V. Section 6.3 does
    not mention this jumper. Microchip's newer guide also has it on 1.05 V.
  - UG0882 asks for 12 V / 5 A at J29. It does not give the plug's size or polarity.
- 2026-12-26 17:03: The board build at 60 MHz **was not met**: setup slack -0.424 ns, hold slack
  0.028 ns (no hold violations). No bitstream was made.
  - Synthesis 8 min, place and route 27 min, timing reports 18 min.
  - The rule gives 1000 / (16.667 + 0.424) = 58.5 next, so 58, which has already met. The clock
    steps are finished after three runs.
- 2026-12-26 16:10: Started the board build at 60 MHz.
- 2026-12-26 16:09: The board build at 58 MHz **met** timing: setup slack 0.823 ns, hold slack
  0.058 ns, no violations. Bitstream made (`board_58MHz.job`, kept out of this repository).
  - Synthesis 18 min, timing reports 13 min. Place and route shows 415 min, but the computer
    was asleep from 09:00 to 15:26, so it took about 30 min.
  - All 7 pins are as in `icicle.pdc`. No latches, undriven nets or combinational loops were
    reported.
  - The bitstream programs the fabric and also **sNVM**: 4368 bytes of start-up data that
    Libero makes itself. It does not contain eNVM.
- 2026-12-26 08:39: Started the board build at 58 MHz.
- 2026-12-26 08:38: The board build at 65 MHz **was not met**: setup slack -1.673 ns, hold slack
  0.033 ns (no hold violations). The script stopped there, so no bitstream was made.
  - Synthesis 20 min, place and route 74 min, timing reports 40 min.
  - The pin report has all 7 pins on the balls of `icicle.pdc`: Bank0 1.8 V, Bank1 3.3 V.
  - No latches, undriven nets or combinational loops were reported. All 112,406 setup
    checks inside the design are constrained; only the serial and LED pins are not.
  - `summarize.py` now copes with single-corner reports that are switched off.
- 2026-12-26 07:05: Synthesis of the board build passed (11 min); place and route is running.
  - Synplify has the 65 MHz PLL clock (15.385 ns), so the constraints reached it.
  - 388 LSRAM of 812 (47%): `axi_sram` 128, Athena's data memory 32, instruction memories 64,
    chilliTPU 164. None has contents, as intended.
  - Synplify put chilliTPU's delay lines (`skew_buf.sv`) into uRAM, with 44 address
    flip-flops (`SLE_INIT`) that have no reset and no start value. I simulated that
    block's netlist (tenant 0) against the RTL's delays: 2,400 random starts, with short
    resets in between, and no difference on any checked cycle. They do not rely on a power-up value.
- 2026-12-26 06:24: Started the board build at 65 MHz again.
- 2026-12-26 06:20: The board build at 65 MHz stopped before synthesis, on a mistake in a check I had
  added to `build_board.tcl` (`bad option "-multiply_by (\d+)"`). Fixed.
- 2026-12-26 06:18: Changed `build_board.tcl`. Tried on a tiny stand-in for the SoC at 50 MHz on
  `MPFS250T_ES`, all but the last two points, down to a bitstream. That one is not for the kit.
  - Both `create_and_configure_core` calls work as written, with `PF_CCC` 2.2.222 and
    `PFSOC_INIT_MONITOR` 1.0.309.
  - The derived clock constraints are now given to synthesis, place and route and timing.
  - Synthesis gets the whole source list in order, because Libero leaves out `dnn_pkg.sv`.
  - It stops early if the PLL constraint is not `CLK_MHZ`.
  - Timing reports: only the multi-corner ones, which cover all three corners.
- 2026-12-26 06:07: W3 at 16.726 ns **met**: setup slack 1.385 ns, hold slack 0.029 ns.
  Synthesis 6 min, place and route 43 min, timing reports 98 min (another Libero run was
  going on for part of that). No latches, black boxes, undriven nets or combinational loops
  were reported. Synplify gives 200 `FX107` warnings, the first for `axi_sram`: a RAM has no
  check for reading and writing the same address in one cycle.
- 2026-12-26 03:38: Started W3 at 16.726 ns.
- 2026-12-26 03:38: W2 at 8.245 ns **met**: setup slack 0.221 ns, hold slack 0.028 ns. W2 is
  finished after three runs. The fourth would have been at 8.024 ns, below the 8.178 ns
  that failed, so it was not run.
- 2026-12-26 03:27: Started W2 at 8.245 ns.
- 2026-12-26 03:27: W2 at 8.178 ns **not met**: setup slack -0.067 ns, hold slack 0.041 ns.
- 2026-12-26 03:19: Wrote `fit_soc.sv` and added `soc` to `build_fit.tcl`. It compiles and
  elaborates in Vivado's simulator without warnings, and the script runs to the end with
  Libero's commands stubbed out. Not run in Libero yet.
- 2026-12-26 03:16: Started W2 at 8.178 ns.
- 2026-12-26 03:16: W2 at 20 ns **met**: setup slack 11.822 ns, hold slack 0.035 ns.
  Synthesis 2 min, place and route 7 min, timing reports 1 min. No latches, undriven nets,
  combinational loops or RAMs turned into registers were reported.
- 2026-12-26 03:06: Started W2 at 20 ns again. Compiling passed this time.
- 2026-12-26 03:04: W2 at 20 ns **failed** in synthesis, before any area or timing: 13 errors
  like `@E: CG906 accum_mem.sv:34:23:34:29|Reference to unknown variable COLS`. Libero had
  left `dnn_pkg.sv` out, because chilliTPU uses it as `dnn_pkg::NAME` and never imports it.
  `build_fit.tcl` now gives synthesis the whole list in the order of chilliTPU's `files.f`.
  No RTL change is needed. Log: [reports/tpu_20ns_failed1](reports/tpu_20ns_failed1).
- 2026-12-26 03:04: Started W2 at 20 ns.
- 2026-12-26 03:04: W1 at 16.523 ns **not met**: setup slack -0.210 ns, hold slack 0.066 ns.
  W1 is finished after four runs.
- 2026-12-26 02:08: Started W1 at 16.523 ns.
- 2026-12-26 02:08: W1 at 16.726 ns **met**: setup slack 0.203 ns, hold slack 0.064 ns.
- 2026-12-26 00:53: Started W1 at 16.726 ns.
- 2026-12-26 00:52: W1 at 17.677 ns **met**: setup slack 0.951 ns, hold slack 0.061 ns.
  Synthesis 6 min, place and route 21 min, timing reports 28 min.
- 2026-12-26 00:24: Tested the two changed files of Athena `5636539` in a small synthesis run: both work.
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

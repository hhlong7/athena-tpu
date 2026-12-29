# Athena + chilliTPU

A RISC-V processor and a neural-network accelerator in one system-on-chip.
**Athena**, an out-of-order RV32 core, runs a C program that drives
**chilliTPU**, a 12x12 INT8 systolic array, to classify handwritten digits with
LeNet-5.

**It runs on the FPGA of a PolarFire SoC Icicle Kit at 58 MHz: LeNet-5 takes 1.25 ms per
digit, against 31.6 ms on Athena alone, 25 times faster.** Every byte of every layer
matches chilliTPU's Python model.

There are two versions. In the first, Athena moves chilliTPU's data itself. The second adds
`tpu_dma`, an engine that does it. All of these are measured on the kit:

| LeNet-5, one digit | Clock cycles | Time | Against Athena alone |
| --- | --- | --- | --- |
| Athena alone, in C | 1,831,329 | 31.6 ms | 1x |
| Athena + chilliTPU | 180,069 | 3.10 ms | 10.2x |
| Athena + chilliTPU + `tpu_dma` | 72,544 | 1.25 ms | 25x |
| the same, digits overlapped | 54,985 per digit | 0.95 ms | 33x |

```mermaid
flowchart LR
    ATH["Athena<br/>out-of-order RV32<br/>64 KB on-chip memory"] <-->|"cache lines, words"| ARB["mem_arb"]
    ARB <-->|"AXI4"| MEM[("External memory<br/>256 KB")]
    DMA["tpu_dma"] <-->|"loads, stores"| ARB
    ATH <-->|"AXI4-Lite"| TPU["chilliTPU<br/>12x12 INT8 array"]
    DMA <-->|"AXI4-Lite, during a job"| TPU
```

- [Athena](https://github.com/hhlong7/athena-core): Long Ho
- [chilliTPU](https://github.com/hhlong7/chiliTPU): Long Ho, Carter Oates, Phuong
  Nguyen and Andrew Tran. Used unchanged, including its C driver.

This repository holds what joins them: the two bus ports, the top level, the
programs and the tests.

## Run it

Needs Verilator 5, `riscv64-unknown-elf-gcc`, GNU make and Python 3 with NumPy and
PyYAML. The two projects sit next to this folder:

```bash
git clone https://github.com/hhlong7/athena-tpu
git clone -b gchill https://github.com/hhlong7/athena-core RV32IMACZ
git clone https://github.com/hhlong7/chiliTPU chilliTPU
make -C chilliTPU vectors regs fw-vectors
make -C athena-tpu -j4 test
```

Other locations work with `ATHENA=` and `TPU=` (absolute paths). The full test
takes about three minutes.

| Target | What it runs |
| --- | --- |
| `lenet` | LeNet-5 on four MNIST digits, with chilliTPU and again in C on Athena; checks every layer |
| `lenet-dma`, `lenet-dma-delay`, `lenet-dma-sram` | LeNet-5 fed by `tpu_dma`, one digit at a time and overlapped; checks every layer |
| `zybo-lenet`, `zybo-lenet-m2`, `zybo-lenet-paper` | chilliTPU's own Zybo board program (two LeNet-5s at once), unchanged, on chilliTPU's three variants; must print what the Zybo printed |
| `memory` | random loads, stores, atomics, device accesses and interrupts against external memory |
| `matmul` | four single matrix multiplies, both ways |
| `ordering` | loads, stores, atomics and timer interrupts against chilliTPU's bus |
| `lenet-delay`, `memory-delay`, `matmul-delay`, `ordering-delay` | the same with random waits on the buses |
| `matmul-m2`, `matmul-paper` | the matrix multiplies on chilliTPU's other two variants |
| `lenet-sram`, `memory-sram` | the same with the on-chip memory `rtl/axi_sram.sv` as external memory |
| `dma`, `dma-delay`, `dma-sram` | random matrix multiplies and copies through the DMA engine while Athena uses the same memory; every result checked |
| `kernels` | how long a matrix multiply takes on Athena and on chilliTPU through the DMA engine |
| `bridge`, `memory-port`, `sram` | each bus port and the on-chip memory alone, with random accesses |
| `memory-port-sram` | the external memory port against the on-chip memory |
| `icicle` | the whole board design, loaded through a virtual serial port by the real `scripts/icicle_run.py`: loader tests, both LeNet-5 programs, the Zybo program, and programs stopped in the middle of an engine job, with random power-up values |

## On the Icicle Kit

`board/icicle/icicle_top.sv` is the whole system for the kit's FPGA: the SoC, 256 KB of
on-chip memory in place of DDR, and a loader on the USB serial port. Both versions ran on
the kit on 28 December 2026, at 58 MHz, and every program passed:

| Program | Without `tpu_dma` ([build](board/icicle/reports/board_58MHz/summary.txt)) | With `tpu_dma` ([build](board/icicle/reports/dma_58MHz/summary.txt)) |
| --- | --- | --- |
| `lenet`: Athena moves the data | [180,069 cycles a digit](board/icicle/results/lenet.txt), 1,831,329 in C | [179,995](board/icicle/results/dma_58MHz/lenet.txt), 1,824,893 in C |
| `lenet_dma`: the engine moves it | | [72,544, overlapped 54,985](board/icicle/results/dma_58MHz/lenet_dma.txt) |
| `zybo_lenet`: chilliTPU's Zybo program | [all 1,306 result lines equal the Zybo's](board/icicle/results/zybo_lenet.txt) | [the same](board/icicle/results/dma_58MHz/zybo_lenet.txt) |
| `dma`: 48 random jobs and 40 copies while Athena uses the same memory | | [no errors](board/icicle/results/dma_58MHz/dma.txt) |

- No LeNet run had a wrong byte. With chilliTPU, the cycle counts are within 0.1% of the
  simulated board's.
- The count in C is 0.35% lower when `lenet_dma` ran just before. Athena's table of branch
  directions keeps its contents through a restart. The simulation shows the same.
- The engine and `mem_arb` cost 1,682 LUTs (45.5% of the chip is used, before 44.8%), and
  58 MHz is met with 1.9 ns to spare.

To build and run it yourself:

1. Set the clock, one number in `board/icicle/icicle_clock_pkg.sv`.
2. Build the bitstream in Libero with `board/icicle/build_board.tcl` and program it.
3. Load LeNet-5 over USB, run it and get the comparison:

```bash
python scripts/icicle_run.py lenet_dma --port COM5
```

The program is not part of the bitstream, so any program runs without a new build.
`make icicle-programs` updates the ones in `board/icicle/programs`. Details are in
[the build instructions](board/icicle/WINDOWS_AGENT.md#6-the-board-build).

## The Zybo program with Athena in place of the Arm core

chilliTPU's board program ran two LeNet-5s at once on a Zybo Z7-20, controlled by
an Arm core. The same C file, compiled for Athena, gives the same result: every cycle
count, and for the current design every output byte of every layer, equals the Zybo's log.

| chilliTPU variant | chilliTPU's cycles on the Zybo | chilliTPU's cycles in this SoC |
| --- | --- | --- |
| baseline (`m2`) | 42,864 | 42,864 (simulation) |
| paper's scheme | 30,216 | 30,216 (simulation) |
| current design | 15,662 | 15,662 (simulation and Icicle Kit) |

**This does not compare Athena with the Arm core.** The counter is inside chilliTPU
and runs from START to DONE, after the processor has loaded everything, so it is the
same whatever the processor. It shows that chilliTPU works unchanged in this SoC.
The processor's own time was not recorded on the Zybo. The next section measures whole
digits, with Athena preparing each layer.

## LeNet-5 results

### Athena moves the data (measured on the kit)

Cycles per digit, averaged over four digits, at 58 MHz with external data in the on-chip
memory `rtl/axi_sram.sv`:

| Layer | Send input | Run | (array only) | Read back | Pool, next input | Total | In C on Athena | Speedup |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| conv1 | 68,902 | 2,034 | 1,811 | 21,350 | 19,141 | 111,428 | 754,640 | 6.8x |
| conv2 | 42,581 | 2,478 | 2,247 | 6,185 | 6,992 | 58,238 | 871,134 | 15.0x |
| fc1 | 622 | 5,555 | 5,312 | 509 | 208 | 6,895 | 152,767 | 22.2x |
| fc2 | 292 | 1,959 | 1,712 | 366 | 145 | 2,762 | 48,411 | 17.5x |
| fc3 | 220 | 433 | 200 | 79 | 13 | 746 | 4,377 | 5.9x |
| **All** | | | | | | **180,069** | **1,831,329** | **10.2x** |

- **What Athena does:** gathers the 5x5 image patches, sends them, starts each
  layer, reads the result back, and does the max pooling and the final choice of
  digit.
- **Where the time goes:** the array computes for 6% of it. Sending the image
  patches is 63%, one register write at a time.
- **Weights are sent once** (108,711 cycles) and stay in chilliTPU's buffers. The
  speedup leaves this out; counting it, a single digit is 6.3x faster.
- **The C version** is a plain loop unrolled by the compiler, the fastest of the
  three versions tried, on a core with no vector instructions.
- **Slower memory,** in simulation: with 0, 10, 20 and 40 cycles to the first word the
  speedup is 10.0x, 10.6x, 11.2x and 12.4x, because the C version reads its weights from
  external memory on every digit. With random waits on both buses it is 6.7x.

### `tpu_dma` moves the data (measured on the kit)

`rtl/tpu_dma.sv` runs a list of commands from external memory: load the inputs, start
the array, store the result, then an interrupt. Athena is free meanwhile. The engine moves
whole words, and LeNet's patches start at any byte, so Athena first writes the image in a
layout in which every patch is made of whole words (`sw/lenet_dma.c`).

| Step | Who | Cycles per digit |
| --- | --- | --- |
| Arrange the image | Athena | 10,322 |
| conv1: load, run, store | engine | 26,785 (run 1,818) |
| Max pooling, arrange for conv2 | Athena | 11,682 |
| conv2: load, run, store | engine | 13,129 (run 2,590) |
| Max pooling | Athena | 2,315 |
| fc1, fc2, fc3 in one job | engine | 8,311 (run 7,254) |
| **One digit at a time** | | **72,544** |
| **Overlapped, per digit** | both | **54,985** |

Overlapped, Athena pools and arranges one digit while the engine runs another. It raises
the number of digits per second; a single digit does not finish sooner.

With slower memories, in simulation:

| External memory | Athena moves the data | `tpu_dma` | `tpu_dma`, overlapped |
| --- | --- | --- | --- |
| on-chip, as on the kit | 180,025 | 72,528 | 54,987 |
| 10 cycles to the first word | 180,531 | 105,310 | 92,492 |
| random waits, 20 cycles or more | 339,746 | 266,406 | 236,385 |

- **Not all of the gain is the engine's.** The new program pools four bytes at once, which
  saves about 12,500 of the 107,500 cycles and would work without the engine too.
- **The engine gains less when memory is slow:** it reads at most 8 words at a time and
  waits for each burst.
- Sending the weights, once, takes 32,475 cycles instead of 108,711.

In simulation, a 48x48x48 multiply with the engine takes 8,178 cycles, all data
movement included, against 381,277 in C on Athena. More sizes, and the plan to schedule work across processor and
accelerator, are in [docs/gchill_plan.md](docs/gchill_plan.md).

### Single matrix multiplies (simulation)

Here the program packs all its data at run time, so this is the cost of one
isolated multiply:

| Case (M x K x N) | Pack in C | Send | Run | (array only) | Read back | Total | In C | Speedup |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 8x12x12 | 1,973 | 618 | 276 | 63 | 1,193 | 4,060 | 15,053 | 3.7x |
| 7x30x17 | 8,203 | 2,564 | 434 | 225 | 1,678 | 12,879 | 41,290 | 3.2x |
| 10x51x35 | 21,950 | 6,194 | 744 | 527 | 4,202 | 33,090 | 197,630 | 6.0x |
| 1x84x10 (LeNet fc3) | 9,345 | 2,494 | 406 | 200 | 190 | 12,435 | 9,257 | 0.7x |

The last one is slower with the accelerator because each weight is used once, so
moving it costs more than the multiply. With its weights already loaded, as in
LeNet above, the same layer is 5.9x faster.

## Design

| Address | What |
| --- | --- |
| `0x0000_0000` | 64 KB on-chip memory: code, stack, the layer in progress |
| `0x0200_xxxx` | timer, inside Athena |
| `0x1100_xxxx` | console and pass/fail register of the testbench |
| `0x1200_0000` | chilliTPU registers, 4 KB |
| `0x1200_1000` | `tpu_dma` registers |
| `0x8000_0000` | external memory, cached: weights, digits, expected outputs |

- `rtl/axi4_master.sv` is Athena's external memory port: a cache miss is one
  8-word burst, a store is one word. One transaction at a time.
- `rtl/axi_sram.sv` is a 256 KB on-chip memory with an AXI4 port. It takes the
  place of DDR in the first board builds.
- `rtl/tpu_dma.sv` is the engine that moves chilliTPU's data. When a job ends it clears
  Athena's data cache, so that Athena reads the new results.
- `rtl/mem_arb.sv` lets Athena and the engine share the memory port, one request at a time,
  taking turns.
- `rtl/axil_master.sv` turns one device access into one AXI4-Lite transaction. A
  store is finished only when its write response arrives, so a later load cannot
  reach chilliTPU before the store has taken effect.
- `rtl/athena_tpu_soc.sv` connects everything on one clock
  ([drawing](docs/soc_architecture.pdf)).
- `rtl/soc_loader.sv` holds Athena in reset while a computer writes a program into its
  memories over a serial port, then carries what the program prints.
- Athena gained two things for this: `IOBUS_READY`, which lets a device make the
  core wait, and the optional external memory port (`XMEM`). Both are described in
  its [architecture notes](https://github.com/hhlong7/athena-core/blob/gchill/docs/ARCHITECTURE.md).
- Device reads can be speculative, so a device register must not change when it is
  read. chilliTPU's registers do not.

## How it is checked

- Every LeNet output byte, in all five layers for all four digits, is compared
  with chilliTPU's Python model. The program then changes one weight word and
  requires the comparison to fail.
- LeNet is stopped at random moments, some in the middle of an engine job or a memory
  transfer. What is loaded next must arrive unchanged, and LeNet must then run without a
  wrong byte.
- Athena itself is compared with Spike, the RISC-V reference simulator, with its
  data in external memory.
- Bugs put in on purpose were all reported: a store released before memory took
  it, a cache fill counting words that had not arrived, a fence that did not wait,
  an atomic that left an old cache line, a write response ignored, a cancelled
  read not held on the bus, and a device store leaving the core too early.

## Plan

1. Matrix multiply through AXI4-Lite, in simulation. Done.
2. Full LeNet-5 in simulation. Done.
3. Both together on the PolarFire SoC Icicle Kit. Done.
4. LeNet-5 fed by `tpu_dma`, on the kit. Done ([docs/system1_plan.md](docs/system1_plan.md)).
5. The kit's Linux cores schedule work across processor and accelerator. Next
   ([docs/gchill_plan.md](docs/gchill_plan.md)).

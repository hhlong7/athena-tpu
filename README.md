# Athena + chilliTPU

A RISC-V processor and a neural-network accelerator in one system-on-chip.
**Athena**, an out-of-order RV32 core, runs a C program that drives
**chilliTPU**, a 12x12 INT8 systolic array, to classify handwritten digits with
LeNet-5.

**In simulation, LeNet-5 runs 10.6 times faster with chilliTPU than on Athena
alone** (180,531 against 1,922,120 clock cycles per digit), and every byte of
every layer matches chilliTPU's Python model. Nothing here has run on a board yet;
the build for the PolarFire SoC Icicle Kit is [ready to try](#on-the-icicle-kit).

```mermaid
flowchart LR
    MEM[("External memory<br/>256 KB")] <-->|"AXI4, 8-word bursts"| ATH["Athena<br/>out-of-order RV32<br/>64 KB on-chip memory"]
    ATH <-->|"AXI4-Lite"| TPU["chilliTPU<br/>12x12 INT8 array"]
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
takes about a minute.

| Target | What it runs |
| --- | --- |
| `lenet` | LeNet-5 on four MNIST digits, with chilliTPU and again in C on Athena; checks every layer |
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
| `icicle` | the whole board design, loaded through a virtual serial port by the real `scripts/icicle_run.py`: loader tests, LeNet-5 and the Zybo program, with random power-up values |

## On the Icicle Kit

**Simulated only so far.** `board/icicle/icicle_top.sv` is the whole system for the
kit's FPGA: the SoC, 256 KB of on-chip memory in place of DDR, and a loader on the USB
serial port.

1. Set the clock, one number in `board/icicle/icicle_clock_pkg.sv`.
2. Build the bitstream in Libero with `board/icicle/build_board.tcl` and program it.
3. Load LeNet-5 over USB, run it and get the comparison:

```bash
python scripts/icicle_run.py lenet --port COM5
```

The program is not part of the bitstream, so any program runs without a new build.
`make icicle-programs` updates the ones in `board/icicle/programs`. Details are in
[the build instructions](board/icicle/WINDOWS_AGENT.md#6-the-board-build).

## The Zybo program with Athena in place of the Arm core

chilliTPU's board program ran two LeNet-5s at once on a Zybo Z7-20, controlled by
an Arm core. The same C file, compiled for Athena, gives the same result in
simulation: every cycle count, and for the current design every output byte of
every layer, equals the board's log.

| chilliTPU variant | chilliTPU's cycles on the Zybo | chilliTPU's cycles in this SoC (simulation) |
| --- | --- | --- |
| baseline (`m2`) | 42,864 cycles | 42,864 |
| paper's scheme | 30,216 | 30,216 |
| current design | 15,662 | 15,662 |

**This does not compare Athena with the Arm core.** The counter is inside chilliTPU
and runs from START to DONE, after the processor has loaded everything, so it is the
same whatever the processor. It shows that chilliTPU works unchanged in this SoC.
The processor's own time was not recorded on the Zybo. The next section measures whole
digits, with Athena preparing each layer.

## LeNet-5 results

Cycles per digit, averaged over four digits, with external memory that takes 10
cycles to return the first word:

| Layer | Send input | Run | (array only) | Read back | Pool, next input | Total | In C on Athena | Speedup |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| conv1 | 69,397 | 2,033 | 1,811 | 21,348 | 19,099 | 111,879 | 792,986 | 7.1x |
| conv2 | 42,592 | 2,475 | 2,247 | 6,183 | 6,989 | 58,241 | 912,095 | 15.7x |
| fc1 | 622 | 5,555 | 5,312 | 509 | 215 | 6,903 | 161,415 | 23.4x |
| fc2 | 292 | 1,959 | 1,712 | 366 | 144 | 2,762 | 51,019 | 18.5x |
| fc3 | 220 | 433 | 200 | 79 | 13 | 746 | 4,605 | 6.2x |
| **All** | | | | | | **180,531** | **1,922,120** | **10.6x** |

- **What Athena does:** gathers the 5x5 image patches, sends them, starts each
  layer, reads the result back, and does the max pooling and the final choice of
  digit.
- **Where the time goes:** the array computes for 6% of it. Sending the image
  patches is 63%, one register write at a time. A [DMA engine](#dma-engine) now
  exists; LeNet does not use it yet.
- **Weights are sent once** (120,752 cycles) and stay in chilliTPU's buffers. The
  speedup leaves this out; counting it, a single digit is 6.4x faster.
- **Memory speed is an assumption,** not a measured board number. With 0, 20 and 40
  cycles to the first word the speedup is 10.0x, 11.2x and 12.4x: the C version
  reads its weights from external memory on every digit, so slow memory hurts it
  more.
- **With the on-chip memory** that can be built without DDR (`lenet-sram`) it is
  10.2x: 180,025 against 1,831,316 cycles.
- **With random waits on both buses** (`lenet-delay`) it is 6.7x.
- **The C version** is a plain loop unrolled by the compiler, the fastest of the
  three versions tried, on a core with no vector instructions.

### DMA engine

`rtl/tpu_dma.sv` runs a list of commands from external memory: load the inputs, start
the array, store the result, then an interrupt. Athena is free meanwhile. In simulation
a 48x48x48 multiply takes 8,178 cycles this way, all data movement included, against
381,276 in C on Athena. More sizes, and the plan to schedule work across both sides, are
in [docs/gchill_plan.md](docs/gchill_plan.md).

### Single matrix multiplies

Here the program packs all its data at run time, so this is the cost of one
isolated multiply:

| Case (M x K x N) | Pack in C | Send | Run | (array only) | Read back | Total | In C | Speedup |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 8x12x12 | 1,979 | 618 | 279 | 63 | 1,193 | 4,069 | 15,054 | 3.7x |
| 7x30x17 | 8,207 | 2,564 | 437 | 225 | 1,678 | 12,886 | 41,292 | 3.2x |
| 10x51x35 | 21,956 | 6,194 | 747 | 527 | 4,202 | 33,099 | 197,631 | 6.0x |
| 1x84x10 (LeNet fc3) | 9,351 | 2,494 | 409 | 200 | 190 | 12,444 | 9,258 | 0.7x |

The last one is slower with the accelerator because each weight is used once, so
moving it costs more than the multiply. With its weights already loaded, as in
LeNet above, the same layer is 6.2x faster.

## Design

| Address | What |
| --- | --- |
| `0x0000_0000` | 64 KB on-chip memory: code, stack, the layer in progress |
| `0x0200_xxxx` | timer, inside Athena |
| `0x1100_xxxx` | console and pass/fail register of the testbench |
| `0x1200_0000` | chilliTPU registers, 4 KB |
| `0x8000_0000` | external memory, cached: weights, digits, expected outputs |

- `rtl/axi4_master.sv` is Athena's external memory port: a cache miss is one
  8-word burst, a store is one word. One transaction at a time.
- `rtl/axi_sram.sv` is a 256 KB on-chip memory with an AXI4 port. It takes the
  place of DDR in the first board builds.
- `rtl/axil_master.sv` turns one device access into one AXI4-Lite transaction. A
  store is finished only when its write response arrives, so a later load cannot
  reach chilliTPU before the store has taken effect.
- `rtl/athena_tpu_soc.sv` connects everything on one clock
  ([drawing](docs/soc_architecture.pdf)).
- `rtl/soc_loader.sv` holds Athena in reset while a computer writes a program into its
  memories over a serial port, then carries what the program prints.
- Athena gained two things for this: `IOBUS_READY`, which lets a device make the
  core wait, and the optional external memory port (`XMEM`). Both are described in
  its [architecture notes](https://github.com/hhlong7/athena-core/blob/ext-mem/docs/ARCHITECTURE.md).
- Device reads can be speculative, so a device register must not change when it is
  read. chilliTPU's registers do not.

## How it is checked

- Every LeNet output byte, in all five layers for all four digits, is compared
  with chilliTPU's Python model. The program then changes one weight word and
  requires the comparison to fail.
- Athena itself is compared with Spike, the RISC-V reference simulator, with its
  data in external memory.
- Bugs put in on purpose were all reported: a store released before memory took
  it, a cache fill counting words that had not arrived, a fence that did not wait,
  an atomic that left an old cache line, a write response ignored, a cancelled
  read not held on the bus, and a device store leaving the core too early.

## Plan

1. Matrix multiply through AXI4-Lite, in simulation. Done.
2. Full LeNet-5 in simulation. Done.
3. Both together on the PolarFire SoC Icicle Kit. Design and loader done in simulation.

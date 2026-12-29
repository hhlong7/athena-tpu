# gchill on the Icicle Kit: Linux cores, chilliTPU and Athena

One board, three kinds of processor sharing work:

| Part | Runs | Job |
| --- | --- | --- |
| 4 U54 cores (hard, on the chip) | Linux | camera, logging, the task graph, gchill, and the kernels gchill gives to the CPU |
| chilliTPU (FPGA) | layer lists | the accelerator gchill gives kernels to |
| Athena (FPGA) | FreeRTOS | real-time control loop and safe stop, commanded through a mailbox |

gchill was written for a class and tested in a simulator with 4 CPU cores and one
accelerator on one shared memory. The kit has that shape, which Athena alone (one core)
does not. The first version of this plan ran gchill on Athena; the measurements at the
end are from that work.

Nothing here has run on a board yet. The build on branch `icicle` stays as it is and
is the baseline.

## What exists and what is new

| Piece | State |
| --- | --- |
| Athena with FreeRTOS | runs in RTL simulation (FreeRTOS + CoreMark, athena-core) |
| chilliTPU | done, unchanged |
| `tpu_dma` (moves chilliTPU's data) | runs on the kit with Athena; its registers must move from Athena's bus to an AXI4-Lite port for the U54 cores, and its memory port must reach LPDDR4 |
| `mem_arb`, Athena's cache clear | not needed here: Athena no longer shares chilliTPU's memory |
| Processor subsystem in the Libero design | new: clocks, LPDDR4, the ports between the hard cores and the FPGA, interrupts |
| Clock crossings | new: Athena stays at 58 MHz; chilliTPU met 121 MHz on its own, so it can have its own clock |
| Mailbox | new: small dual-port memory with a doorbell interrupt in each direction; not cached on Athena's side |
| Loading Athena | new: the U54 cores write its program through the `load_*` port, in place of the serial loader |
| Control I/O and watchdog | new: motor output, sensor input, and outputs that go to a safe state when Athena stops |
| Linux side | new: access to the engine and the mailbox, memory for the buffers, kernels, gchill, the loop around it |

Athena and chilliTPU with 256 KB of memory use 45% of the 4LUTs and 48% of the LSRAM.

## Open questions, most important first

1. **How fast are the U54 cores on these kernels?** gchill needs a real choice. If a U54
   core took as many cycles as Athena, four at 600 MHz would come close to chilliTPU at
   58 MHz on 48x48x48 (159 against 141 microseconds). That is a guess until measured.
2. **Do the U54 cores see what the engine writes to LPDDR4?** If the path is not coherent,
   buffers have to be uncached or flushed, and that cost belongs in the kernel times.
3. **Memory order.** gchill serves the smallest memory demand first. The chip's own memory
   controller serves the U54 cores, so the FPGA can only slow down the engine. The rule can
   be approximated with a rate limit in `tpu_dma`, and the report has to say so.
4. **Linux shares the four cores.** Camera and logging take time gchill does not know about.

## The claim, and how to test it

The idea to test: a scheduler that knows about memory helps a system that sees and moves.

- **The control loop is protected by isolation, not by gchill.** Its code and data are in
  Athena's own memory. If the loop never touches LPDDR4, no scheduler can disturb it. This
  is good design and should be shown: period jitter with the other parts idle and busy.
- **What gchill can change is the age of the command:** the time from a camera frame to
  the command arriving at Athena, on average and at the worst.
- **Comparison:** gchill, always chilliTPU, first come first served, HEFT and CPU only, on
  the same frames, with task graphs fixed before looking at results. Logging as the
  memory load.
- **Contrast case:** the mailbox in LPDDR4 instead of its own memory. Then the loop does
  share memory, and it can be measured how much each scheduler disturbs it.
- **Prediction:** the class simulator with kernel times measured here, against the board.

Athena has caches, branch prediction and out-of-order execution, so its loop time varies.
Report the measured worst case. "Safe stop" means a watchdog on the outputs, not a
certified safety function.

## Steps

| | Step | Needs the board? | Done when |
| --- | --- | --- | --- |
| 0 | LeNet-5 on the board with today's build | yes | it matches simulation |
| 1 | gchill in C, rules of `policies/gchill.py` at `113559f` | no | same decisions as the Python version on the same graphs |
| 2 | INT8 kernels for the U54 cores: multiply, add, pool, ReLU, requantize; 1 to 4 cores | to measure | results equal chilliTPU's byte for byte; times in gchill's table |
| | **Decide:** is there a real choice between CPU and chilliTPU? If not, change the task graph before building more | | |
| 3 | RTL: engine on AXI for the U54 cores, mailbox, loading of Athena | no | tests in simulation |
| 4 | Bitstream with the processor subsystem | yes | Linux runs one chilliTPU job correctly |
| 5 | gchill on Linux with a vision network from a file | yes | the comparison above, without control |
| 6 | Control loop in FreeRTOS on Athena, first with a simulated motor | no, then yes | period and jitter measured |
| 7 | Camera, commands, motor | yes | frame to motion works, command age measured |
| 8 | Experiments and report | yes | |

Steps 1, 3 and the first half of 6 can be done without the board.

## Kernel times on Athena and chilliTPU (`make kernels`)

`Y = requant(X * W + bias)`, INT8, all data in the 256 KB on-chip memory of the board
build. X is M x K, W is K x N. Words are 32-bit words moved.

| M x K x N | Athena, cycles | words | chilliTPU, cycles | words | chilliTPU, W already there | Athena / chilliTPU |
| --- | --- | --- | --- | --- | --- | --- |
| 1x12x12 | 1,165 | 76 | 391 | 134 | 231 | 3.0 |
| 4x12x12 | 3,172 | 120 | 472 | 152 | 312 | 6.7 |
| 12x12x12 | 8,659 | 256 | 696 | 200 | 536 | 12.4 |
| 12x24x24 | 28,928 | 1,544 | 1,442 | 392 | 968 | 20.1 |
| 24x24x24 | 55,448 | 2,264 | 2,138 | 536 | 1,664 | 25.9 |
| 1x96x96 | 76,592 | 19,296 | 8,322 | 2,528 | 1,932 | 9.2 |
| 48x48x48 | 381,276 | 13,920 | 8,178 | 1,856 | 6,500 | 46.6 |
| 96x48x48 | 750,376 | 23,136 | 14,130 | 3,008 | 12,452 | 53.1 |
| 48x96x96 | 1,510,625 | 50,880 | 21,482 | 4,784 | 15,092 | 70.3 |

The C loop on Athena is the fastest of three tried (about 3.4 cycles per multiply-add
on the large kernels). One row at a time (1x96x96) it is not the best choice.

chilliTPU is faster than Athena at every size measured, 3 to 70 times. On Athena alone,
gchill would nearly always choose chilliTPU for a multiply. That is one reason for the move
to the U54 cores.

Limits: INT8 only, so the Cholesky and LU graphs of the class project do not carry over.

Credits: gchill by Long Ho; the class simulator and its other policies were written
with a class partner. chilliTPU by Long Ho, Carter Oates, Phuong Nguyen and Andrew Tran.
The U54 cores and LPDDR4 are Microchip's.

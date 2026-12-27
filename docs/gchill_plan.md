# gchill on Athena + chilliTPU

gchill is a scheduler: given a graph of matrix kernels, it decides what runs next, on
the processor or on the accelerator. It was written for a class and tested in a
simulator. The goal here is to run it on this SoC, on real kernels, and to see how
close the simulator's predictions come.

Everything below is RTL simulation. Nothing has run on a board.

## Why the SoC needed new hardware

gchill assumes that the processor and the accelerator work at the same time on data in
one shared memory. Before, Athena moved every word into chilliTPU itself, so while
chilliTPU was being fed Athena could do nothing else. For one LeNet-5 digit that was
63% of the time.

| Part | What it does |
| --- | --- |
| `rtl/tpu_dma.sv` | runs a list of commands from memory: load X, W and bias, run, store Y; then an interrupt |
| `rtl/mem_arb.sv` | Athena and the engine take turns on the external memory |
| Athena, `XMEM_INVAL` | clears the data cache when a job ends, so Athena sees the new results |
| `sw/tpu_job.h` | writes the command list for one matrix multiply |

chilliTPU itself is unchanged. Programs that do not use the engine take exactly as
many cycles as before.

These blocks are enough to run gchill, which is software on Athena
([drawing](soc_architecture.pdf)). Hardware that could follow, only if a measurement
asks for it:

| Part | Why | How to decide |
| --- | --- | --- |
| Priority in `mem_arb` | gchill serves the smaller memory demand first; `mem_arb` takes turns | the engine's `CPU_WAIT` counter |
| Larger data cache in Athena | 512 bytes; Athena's own kernels move 1.3 to 11 times the words chilliTPU does, from 12x12x12 up | words moved and time per kernel |
| Loading the next job during a run | the engine finishes one job before it starts the next | time chilliTPU's array stands still |
| DDR controller (board) | 256 KB of external memory on the board now | size of the graphs |

## Kernel times (`make kernels`)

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

## What this says about gchill

- **chilliTPU is faster at every size measured,** 3 to 70 times. gchill's planned
  resource for a multiply is therefore always chilliTPU.
- **gchill moves a kernel to the other side only if it ends sooner there and moves no
  more bytes.** Of these sizes only the two smallest move fewer words on Athena. So a
  graph of large multiplies will give the same schedule as "always use chilliTPU",
  and no gain. gchill's simulated platform was more even: four fast cores.
- **Two of its rules have nothing to do here:** Athena is one core, so there are no
  extra cores to hand out.
- **Where it can matter:** graphs with many small kernels, or with kernels that only
  Athena can run (pooling, additions, activation functions) next to independent
  multiplies. There the order of the work decides whether both sides stay busy.
- The comparison between prediction and measurement is worth having either way.

## Steps

1. **Engine, cache clear, interrupt, counters, kernel times.** Done in simulation.
2. **Kernels.** Pick the types: multiply, add, max pool, ReLU, requantize. Measure
   each on the sides that can run it, over a set of sizes, alone.
3. **Runtime in C on Athena.** Load a graph, keep the ready list, start jobs, take
   the engine's interrupt while Athena runs a kernel of its own.
4. **gchill in C.** The rules of `policies/gchill.py` as they are (commit `113559f`),
   with the same decisions as the Python version on the same graphs as the test. The
   order in which memory requests are served is the one rule that would need hardware;
   `mem_arb` takes turns.
5. **Compare** with "always chilliTPU", first come first served and HEFT, on graphs
   fixed before looking at the results. Count the cycles of the decisions too.
6. **Predict and measure.** Put the measured kernel times into the class simulator,
   predict each graph's total time, and report the error.
7. **On the board.** A new bitstream with the same script, pins and loader.

Limits to keep in mind: one external memory port that serves one transaction at a
time; 256 KB of it on the board; INT8 only, so the Cholesky and LU graphs of the class
project do not carry over.

Credits: gchill by Long Ho; the class simulator and its other policies were written
with a class partner. chilliTPU by Long Ho, Carter Oates, Phuong Nguyen and Andrew Tran.

# Plan: finish System 1 (Athena + chilliTPU + tpu_dma)

System 1 is the SoC in which Athena controls chilliTPU. System 2, with the kit's Linux
cores and gchill, is in [gchill_plan.md](gchill_plan.md) and starts after this.

**Finished means:** LeNet-5 runs on the Icicle Kit twice, without and with `tpu_dma`,
every output byte is correct, and both cycle counts are in the README.

## Where it stands (2026-12-28)

| Part | State |
| --- | --- |
| Build A, without `tpu_dma` | **runs on the kit at 58 MHz**: 180,069 cycles per digit, 10.2 times as fast as Athena alone, no wrong bytes |
| Build B, with `tpu_dma` (branch `gchill`) | **runs on the kit at 58 MHz**: 72,544 cycles per digit, 54,985 with digits overlapped, no wrong bytes |

| LeNet, cycles per digit | On the kit | Board simulation |
| --- | --- | --- |
| Build A | 180,069 | 180,069 |
| Build B, one digit at a time | 72,544 | 72,530 |
| Build B, digits overlapped | 54,985 | 54,984 |

## Steps

| | Step | Who | State | Done when |
| --- | --- | --- | --- | --- |
| 1 | Build A on the board | Long, Windows agent | **done** | `lenet` and `zybo_lenet` end with PASS; output saved in `board/icicle/results/` |
| 2 | LeNet with `tpu_dma` | Mac agent | **done** | all bytes correct on 4 digits; cycles per layer measured |
| 3 | Overlap the work | Mac agent | **done** | Athena pools one digit while the engine runs the next; measured |
| 4 | Full test of build B | Mac agent | **done** | `make test` passes, with the board design and the real loading script |
| 5 | Build B in Libero | Windows agent | **done** | timing met at a named clock, bitstream made |
| 6 | Build B on the board | Long, Windows agent | **done** | PASS; cycles compared with simulation and with build A |
| 7 | Write it up | Mac agent | README has the board numbers; the merge waits for Long's yes | merge to `main` |

The first three Libero runs of the board design took about one to two and a quarter hours
each, the one of build B about one hour.

### 1. Build A on the board (done)

This is the "before" number. It also shows that clock, reset, loader and memory work, so
that a problem in build B can only come from what is new there. The way back to it is
`build/jobs/board_58MHz.job` on the Windows computer.

### 2. LeNet with `tpu_dma` (done)

The engine moves whole 32-bit words, and LeNet's 5x5 patches start at any byte. So Athena
writes the image in a layout in which every patch is made of whole words, and the weights
are reordered to match (`scripts/make_lenet.py`, `sw/lenet_dma.c`).

- **conv1:** two maps with one word per pixel: four pixels downwards, and four pixels to
  the right in the fifth row. A patch is then 9 words, the same size in chilliTPU as today
  (1,728 words for all patches).
- **conv2:** the feature map twice, the second copy shifted by 2 bytes. 15 tiles per patch.
- **fc1, fc2, fc3:** one job. Each result is the next input without a copy.
- Weights take 3,960 of 4,096 words.
- Pooling handles four bytes at once. This saves about 12,500 cycles and has nothing to do
  with the engine; say so when reporting the gain.

This layout replaced the one first planned here, which needed 2,880 words for conv1.
A mode in `tpu_dma` for unaligned bytes is not needed.

### 3. Overlap the work (done)

A fixed order: for digit i the engine runs conv1(i), the fully connected layers of i-1,
then conv2(i). Beside it Athena pools i-1, pools i and arranges i+1. No interrupt is used.
It raises digits per second, not the speed of one digit.

### 4. Full test of build B (done)

- LeNet with the engine on all three memory models and on the board design.
- One weight changed on purpose is found in all five layers.
- Loading a new program in the middle of an engine job: 16 stops at random moments, 9 of
  them inside a job and 8 with a memory transfer under way. No RTL change was needed.
  The test fails, as it should, when the memory port is reset in the middle of a transfer.
- Everything that passed before still passes.

### 5. Build B in Libero (done)

- Instructions: section 9 of `board/icicle/WINDOWS_AGENT.md`. The build is called
  `dma_58MHz`. Athena comes from its branch `gchill`.
- 58 MHz met at the first try, 1.881 ns to spare. Build A had 0.823 ns.
- The fear was that `mem_arb` would slow the port of Athena's store buffer. None of the five
  worst paths goes through `mem_arb` or `tpu_dma`; all are inside Athena.
- Cost: 1,682 LUTs, 1,019 flip-flops, 6 uSRAM.

### 6. Build B on the board (done)

`lenet_dma`, `lenet`, `zybo_lenet` and `dma` pass. Cycles had to equal simulation to about
0.1%. Two did not, and both are explained and reproduced in simulation:

- **`dma`, 4,871,340 cycles against 3,623,940.** The count includes most of the printing.
  A bit on the serial port takes 503 clocks on the board and 8 in simulation, and the
  program waits for 252 characters of 10 bits: 252 x 10 x 495 = 1,247,400, the whole
  difference. Everything else it prints is equal.
- **`lenet` in C, 1,824,893 cycles against 1,831,329.** Athena's branch direction table is
  not cleared by a restart, so the count depends on the program before. After `lenet_dma`
  the simulation gives 1,825,886, and with the table cleared 1,831,308.

### 7. Write it up

- README with the board's numbers: done.
- Merge into `main` in both repositories, with Long's yes.
- Resume line, with the board's numbers.

## Not part of System 1

gchill, the Linux cores, LPDDR4, the mailbox, FreeRTOS control, a camera, and a wider path
into chilliTPU. They belong to System 2 or later.

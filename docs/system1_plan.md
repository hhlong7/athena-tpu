# Plan: finish System 1 (Athena + chilliTPU + tpu_dma)

System 1 is the SoC in which Athena controls chilliTPU. System 2, with the kit's Linux
cores and gchill, is in [gchill_plan.md](gchill_plan.md) and starts after this.

**Finished means:** LeNet-5 runs on the Icicle Kit twice, without and with `tpu_dma`,
every output byte is correct, and both cycle counts are in the README.

## Where it stands (2026-12-28)

| Part | State |
| --- | --- |
| Build A, without `tpu_dma` | **runs on the kit at 58 MHz**: 180,069 cycles per digit, 10.2 times as fast as Athena alone, no wrong bytes |
| Build B, with `tpu_dma` (branch `gchill`) | LeNet uses the engine; everything passes in simulation; not in Libero yet |

| LeNet, cycles per digit, memory as on the kit | Cycles |
| --- | --- |
| Build A, on the kit | 180,069 |
| Build B, one digit at a time, simulation | 72,528 |
| Build B, digits overlapped, simulation | 54,987 |

## Steps

| | Step | Who | State | Done when |
| --- | --- | --- | --- | --- |
| 1 | Build A on the board | Long, Windows agent | **done** | `lenet` and `zybo_lenet` end with PASS; output saved in `board/icicle/results/` |
| 2 | LeNet with `tpu_dma` | Mac agent | **done** | all bytes correct on 4 digits; cycles per layer measured |
| 3 | Overlap the work | Mac agent | **done** | Athena pools one digit while the engine runs the next; measured |
| 4 | Full test of build B | Mac agent | **done** | `make test` passes, with the board design and the real loading script |
| 5 | Build B in Libero | Windows agent | next | timing met at a named clock, bitstream made |
| 6 | Build B on the board | Long, Windows agent | needs step 5 | PASS; cycles compared with simulation and with build A |
| 7 | Write it up | Mac agent | README and drawing ready but for the board numbers | merge to `main` |

The three Libero runs of the board design so far
took about one to two and a quarter hours each.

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

### 5. Build B in Libero

- Instructions: section 9 of `board/icicle/WINDOWS_AGENT.md`. The build is called
  `dma_58MHz`. Athena comes from its branch `gchill`.
- Start at 58 MHz. **Risk:** build A had 0.823 ns to spare there, its slowest paths start in Athena's
  store buffer and depend on whether memory accepts a store, and `mem_arb` now sits on that port. If 58 is
  not met, go to 55, then 50, or add a register stage in `mem_arb`.
- Compare designs in cycles and in time: a slower clock can eat part of the gain.

### 6. Build B on the board

- `lenet_dma`, `lenet`, `zybo_lenet`, and `dma` as a stress test.
- Memory is on the FPGA and shares the clock, so cycles should equal simulation
  to about 0.1% (they depend a little on the random state at power-up). If they differ
  more, find out why before writing any number down.

### 7. Write it up

- README: replace "simulation only" by the board's numbers.
- Merge into `main` in both repositories, with Long's yes.
- Resume line, with board numbers only after step 6.

## Not part of System 1

gchill, the Linux cores, LPDDR4, the mailbox, FreeRTOS control, a camera, and a wider path
into chilliTPU. They belong to System 2 or later.

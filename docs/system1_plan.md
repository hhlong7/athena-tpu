# Plan: finish System 1 (Athena + chilliTPU + tpu_dma)

System 1 is the SoC in which Athena controls chilliTPU. System 2, with the kit's Linux
cores and gchill, is in [gchill_plan.md](gchill_plan.md) and starts after this.

**Finished means:** LeNet-5 runs on the Icicle Kit twice, without and with `tpu_dma`,
every output byte is correct, and both cycle counts are in the README.

## Where it stands

| Part | State |
| --- | --- |
| Build A, without `tpu_dma` (branch `icicle`) | bitstream made, 58 MHz met; not on the board yet |
| Build B, with `tpu_dma` (branch `gchill`) | RTL tested in simulation; LeNet does not use the engine; not in Libero yet |
| Power adapter for the kit | expected Monday 2026-12-28 |

LeNet today, in simulation: 180,531 cycles per digit. Sending 63%, reading back 16%,
pooling 15%, running 7%.

## Steps

| | Step | Who | Needs | Done when |
| --- | --- | --- | --- | --- |
| 1 | Build A on the board | Long, Windows agent | adapter | `lenet` and `zybo_lenet` end with PASS; output saved in `board/icicle/results/` |
| 2 | LeNet with `tpu_dma` | Mac agent | nothing | all bytes correct on 4 digits; cycles per layer measured |
| 3 | Overlap the work | Mac agent | step 2 | Athena pools one digit while the engine runs the next; measured |
| 4 | Full test of build B | Mac agent | steps 2, 3 | `make test` passes, with the board design and the real loading script |
| 5 | Build B in Libero | Windows agent | steps 1, 4 | timing met at a named clock, bitstream made |
| 6 | Build B on the board | Long, Windows agent | step 5 | PASS; cycles compared with simulation and with build A |
| 7 | Write it up | Mac agent | step 6 | README, drawing, merge to `main` |

Steps 1 and 2 do not wait for each other. The three Libero runs of the board design so
far took about one to two and a quarter hours each.

### 1. Build A on the board

- Long: check the adapter's polarity against J29, connect the kit, say yes to programming.
- J33 to program, then J11 for the serial port. `icicle_run.py lenet`, then `zybo_lenet`.
- This is the "before" number. It also shows that clock, reset, loader and memory work, so
  that a problem in build B can only come from what is new there.
- Keep the bitstream and its commit: tag it `system1-build-a`.

### 2. LeNet with `tpu_dma`

The engine moves whole 32-bit words from external memory. LeNet's 5x5 patches start at any
byte, so it cannot collect them as they are laid out now.

**Way 1, software only, tried first.** Give each row of a patch its own group of 12 bytes,
and keep copies of the image shifted by 0 to 3 bytes (0 and 2 for conv2). Then every patch
row starts on a word, and the engine can fetch it. The weights are reordered to match in
`make_lenet.py`; unused places get weight 0.

| | Today | Way 1 | Room |
| --- | --- | --- | --- |
| Input words in chilliTPU, conv1 | 1,728 | 2,880 | 4,096 |
| Input words in chilliTPU, conv2 | 832 | 960 | 4,096 |
| Weight words, all layers | 3,912 | 3,984 | 4,096 |

- Feature maps, layer outputs and command lists move to external memory, where the engine
  can reach them. Pooling then reads through Athena's 512-byte cache, which may cost time.
- Weights still go in once, now through the engine.
- Keep today's version in the same program: it is the comparison and the way back.

**Way 2, only if way 1 disappoints:** a mode in `tpu_dma` that collects unaligned bytes.
This is new RTL with its own random tests.

**Expected:** the engine needed about 4 cycles per word in the kernel tests. That gives
roughly 83,000 to 91,000 cycles per digit, **about twice as fast as today**. It is an
estimate, not a target to report. The limit if all moving were free is 4.5 times.

### 3. Overlap the work

Athena sleeps or polls while the engine works. Instead: two digits in progress, the engine
on one and Athena pooling the other, with the engine's interrupt in between. A rough
estimate is three times today's digits per second. Report both numbers, time for one digit
and digits per second: overlapping improves only the second.

### 4. Full test of build B

- LeNet with the engine on all memory models: `lenet`, `lenet-delay`, `lenet-sram`, and
  the board design with random power-up values.
- One weight changed on purpose must still be found.
- Loading a new program while the engine is in the middle of a job. Not tested so far.
- `dma`, `dma-delay`, `dma-sram` and everything that passes today must still pass.

### 5. Build B in Libero

- After step 1 only, so that the board's state is never in doubt. The Mac agent then brings
  `gchill` into `icicle`, updates the Windows instructions and names the Athena branch
  (`gchill`). Both need Long's yes to push.
- Start at 58 MHz. **Risk:** the slowest path of the 65 MHz build already ran from Athena's store
  buffer towards the external memory port, and `mem_arb` now sits on that port. If 58 is
  not met, go to 55, then 50, or add a register stage in `mem_arb`.
- Compare designs in cycles and in time: a slower clock can eat part of the gain.

### 6. Build B on the board

- `lenet`, the new LeNet, `zybo_lenet`, and `dma` as a stress test.
- Memory is on the FPGA and shares the clock, so cycles should equal simulation. If they
  differ, find out why before writing any number down.

### 7. Write it up

- README: one table, before and after, simulation and board, cycles and microseconds. Fix
  the few stale numbers in the matrix multiply table.
- `soc_architecture.pdf`: add `tpu_dma` and `mem_arb` (an earlier version is in commit
  `2e76ad5`).
- Merge into `main` in both repositories, with Long's yes.
- Resume line, with board numbers only after step 6.

## Not part of System 1

gchill, the Linux cores, LPDDR4, the mailbox, FreeRTOS control, a camera, and a wider path
into chilliTPU. They belong to System 2 or later.

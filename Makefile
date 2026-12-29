# Athena (RISC-V core) + chilliTPU (systolic array) in one SoC.
# Both are used from their own folders; nothing is copied.
ATHENA ?= $(abspath ../RV32IMACZ)
TPU    ?= $(abspath ../chilliTPU)

BUILD := build
CC := riscv64-unknown-elf-gcc
OBJCOPY := riscv64-unknown-elf-objcopy
CFLAGS := -march=rv32imac_zicsr_zifencei -mabi=ilp32 -O2 -ffreestanding -fno-builtin -ffunction-sections \
  -fdata-sections -Wall -Wextra -msmall-data-limit=0 -DDNN_BASEADDR=0x12000000u -I$(TPU)/fw/src -I$(BUILD) -Isw
LDFLAGS := -nostartfiles -Wl,--gc-sections -T sw/link.ld -Wl,--no-warn-rwx-segments

ATHENA_RTL := $(addprefix $(ATHENA)/,$(shell grep '^rtl/' $(ATHENA)/rtl.f))
TPU_RTL    := $(addprefix $(TPU)/,$(shell grep '^rtl/' $(TPU)/tb/mt_top/files.f))
SOC_RTL    := rtl/axil_master.sv rtl/axi4_master.sv rtl/axi_sram.sv rtl/mem_arb.sv rtl/tpu_dma.sv rtl/athena_tpu_soc.sv
RTL        := $(ATHENA_RTL) $(TPU_RTL) $(SOC_RTL)
TB         := tb/axil_delay.sv tb/axi_ram.sv tb/tb_soc.sv
VFLAGS     := --binary --timing -O3 -j 4 -Wno-fatal -Wno-lint -Wno-style --quiet --x-initial unique

.PHONY: all test bridge memory-port memory-port-sram sram lenet-sram memory-sram lenet lenet-delay memory memory-delay matmul ordering ordering-delay matmul-delay matmul-m2 matmul-paper dma dma-delay dma-sram kernels lenet-dma lenet-dma-delay lenet-dma-sram zybo-lenet zybo-lenet-m2 zybo-lenet-paper icicle icicle-ram icicle-xram icicle-control icicle-reload icicle-lenet icicle-lenet_dma icicle-zybo_lenet icicle-dma icicle-programs lint clean
all: test
test: dma dma-delay dma-sram kernels lenet-dma lenet-dma-delay lenet-dma-sram bridge memory-port memory-port-sram sram lenet-sram memory-sram lenet memory lenet-delay memory-delay matmul ordering matmul-delay ordering-delay matmul-m2 matmul-paper zybo-lenet zybo-lenet-m2 zybo-lenet-paper icicle

# ---- simulators: <default>, _delay (random AXI waits), _sram (on-chip external memory),
#      _m2 and _paper (other TPU variants)
SIM_FLAGS_delay := +define+SIM_AXI_DELAY
SIM_FLAGS_sram  := +define+ONCHIP_RAM
SIM_FLAGS_m2    := -GTPU_VARIANT=0
SIM_FLAGS_paper := -GTPU_VARIANT=1
$(BUILD)/soc_%/sim: $(RTL) $(TB)
	@mkdir -p $(@D)
	verilator $(VFLAGS) $(SIM_FLAGS_$*) --top-module tb_soc -Mdir $(@D) $^ -o sim > $(@D)/build.log 2>&1 || { tail -30 $(@D)/build.log; exit 1; }
.PRECIOUS: $(BUILD)/soc_%/sim $(BUILD)/%.elf $(BUILD)/%.mem

$(BUILD)/bridge/sim: rtl/axil_master.sv tb/tb_axil_master.sv
	@mkdir -p $(@D)
	verilator $(VFLAGS) --top-module tb_axil_master -Mdir $(@D) $^ -o sim > $(@D)/build.log 2>&1 || { tail -30 $(@D)/build.log; exit 1; }

$(BUILD)/memory-port/sim: rtl/axi4_master.sv tb/axi_ram.sv tb/tb_axi4_master.sv
	@mkdir -p $(@D)
	verilator $(VFLAGS) --top-module tb_axi4_master -Mdir $(@D) $^ -o sim > $(@D)/build.log 2>&1 || { tail -30 $(@D)/build.log; exit 1; }

$(BUILD)/memory-port-sram/sim: rtl/axi4_master.sv rtl/axi_sram.sv tb/tb_axi4_master.sv
	@mkdir -p $(@D)
	verilator $(VFLAGS) +define+ONCHIP_RAM --top-module tb_axi4_master -Mdir $(@D) $^ -o sim > $(@D)/build.log 2>&1 || { tail -30 $(@D)/build.log; exit 1; }

$(BUILD)/sram/sim: rtl/axi_sram.sv tb/tb_axi_sram.sv
	@mkdir -p $(@D)
	verilator $(VFLAGS) --top-module tb_axi_sram -Mdir $(@D) $^ -o sim > $(@D)/build.log 2>&1 || { tail -30 $(@D)/build.log; exit 1; }

# The Icicle Kit board, built with the macros of the real build (build_board.tcl):
# memories without contents, and no power-up values.
ICICLE_RTL := $(ATHENA)/board/uart.sv board/icicle/icicle_clock_pkg.sv rtl/soc_loader.sv board/icicle/icicle_top.sv
$(BUILD)/icicle/sim: $(RTL) $(ICICLE_RTL) tb/tb_icicle.sv tb/uart_pty.cpp
	@mkdir -p $(@D)
	verilator $(VFLAGS) +define+SYNTHESIS +define+OTTER_ASIC_SYNTH +define+OTTER_NO_MEM_INIT --top-module tb_icicle -Mdir $(@D) $(abspath $^) -o sim > $(@D)/build.log 2>&1 || { tail -30 $(@D)/build.log; exit 1; }
icicle: icicle-ram icicle-xram icicle-control icicle-reload icicle-lenet icicle-lenet_dma icicle-zybo_lenet icicle-dma
icicle-reload: board/icicle/programs/lenet_dma.bin
icicle-ram icicle-xram icicle-control icicle-reload: icicle-%: $(BUILD)/icicle/sim
	@python3 tb/test_icicle.py $< $*
icicle-lenet icicle-lenet_dma icicle-zybo_lenet icicle-dma: icicle-%: $(BUILD)/icicle/sim board/icicle/programs/%.bin
	@python3 tb/test_icicle.py $< $*
# What scripts/icicle_run.py loads. Kept in the repository, so that the computer at
# the board needs no compiler.
icicle-programs: $(foreach p,lenet lenet_dma zybo_lenet dma,board/icicle/programs/$(p).bin)
board/icicle/programs/%.bin: $(BUILD)/%.mem
	@mkdir -p $(@D)
	cp $(BUILD)/$*.bin $@ && cp $(BUILD)/$*.xbin $(@D)/$*.xbin && chmod 644 $@ $(@D)/$*.xbin

# ---- programs
$(BUILD)/lenet_data.h: scripts/make_lenet.py
	@mkdir -p $(@D)
	python3 scripts/make_lenet.py $(TPU) $@
$(BUILD)/lenet.elf: $(BUILD)/lenet_data.h
$(BUILD)/lenet_dma_data.h: scripts/make_lenet.py
	@mkdir -p $(@D)
	python3 scripts/make_lenet.py $(TPU) $@ dma
$(BUILD)/lenet_dma.elf: $(BUILD)/lenet_dma_data.h
$(BUILD)/dma.elf: CFLAGS += -fno-strict-aliasing
$(BUILD)/memory.elf: CFLAGS += -fno-strict-aliasing   # reads one array at several sizes
# chilliTPU's own board program; `make regs fw-vectors` there makes its headers.
$(BUILD)/zybo_lenet.elf: $(TPU)/fw/src/main.c $(TPU)/fw/src/vectors_lenet.h
$(BUILD)/vectors.h: scripts/make_vectors.py
	@mkdir -p $(@D)
	python3 scripts/make_vectors.py $(TPU)/vectors $@
$(BUILD)/%.elf: sw/%.c sw/console.h sw/tpu_job.h sw/link.ld $(BUILD)/vectors.h $(TPU)/fw/src/dnn_driver.c
	$(CC) $(CFLAGS) $(LDFLAGS) $(ATHENA)/software/freertos_coremark/startup.S sw/$*.c $(TPU)/fw/src/dnn_driver.c -lgcc -o $@
$(BUILD)/%.mem: $(BUILD)/%.elf
	$(OBJCOPY) -O binary -R .xmem $< $(BUILD)/$*.bin
	$(OBJCOPY) -O binary -j .xmem $< $(BUILD)/$*.xbin
	python3 $(ATHENA)/tools/elf_to_mem.py $(BUILD)/$*.bin $@
	python3 -c "import sys, struct; d = open(sys.argv[1], 'rb').read(); d += bytes(-len(d) % 4); open(sys.argv[2], 'w').write(''.join('%08x\n' % w for w in struct.unpack('<%dI' % (len(d) // 4), d)))" $(BUILD)/$*.xbin $(BUILD)/$*.xmem

# ---- runs: $(call run,<simulator>,<program>)
define run
@mkdir -p $(BUILD)/run_$@ && cp $(BUILD)/$(2).mem $(BUILD)/run_$@/Test_All.mem && cp $(BUILD)/$(2).xmem $(BUILD)/run_$@/XMem.mem
@cd $(BUILD)/run_$@ && ../$(1)/sim $(3) $(SIM_ARGS) > log.txt 2>&1; echo "== $@"; grep -vE '^(- |DUMP |Y )' log.txt; grep -q 'TB PASS' log.txt
endef
# The run must print what the Zybo printed (results/board/<design>.log): cycles and
# every layer's output bytes (the older m2 and paper logs have only the cycles).
BOARD_LINES = tr -d '\r' < $(1) | grep -E '^($(2)) '
define same_as_board
@$(call BOARD_LINES,$(TPU)/results/board/$(1).log,$(2)) > $(BUILD)/run_$@/board.txt; \
 $(call BOARD_LINES,$(BUILD)/run_$@/log.txt,$(2)) > $(BUILD)/run_$@/soc.txt; \
 test -s $(BUILD)/run_$@/board.txt && diff $(BUILD)/run_$@/board.txt $(BUILD)/run_$@/soc.txt > $(BUILD)/run_$@/diff.txt \
 && echo "same as the Zybo log $(1).log: $$(grep -c . $(BUILD)/run_$@/board.txt) lines" \
 || { echo "DIFFERS from the Zybo log $(1).log:"; head $(BUILD)/run_$@/diff.txt; exit 1; }
endef
bridge: $(BUILD)/bridge/sim
	@$< $(SIM_ARGS) > $(BUILD)/bridge/log.txt; echo "== $@"; grep -v '^- ' $(BUILD)/bridge/log.txt; grep -q '^PASS' $(BUILD)/bridge/log.txt
memory-port: $(BUILD)/memory-port/sim
	@$< $(SIM_ARGS) > $(BUILD)/memory-port/log.txt; echo "== $@"; grep -v '^- ' $(BUILD)/memory-port/log.txt; grep -q '^PASS' $(BUILD)/memory-port/log.txt
memory-port-sram sram: %: $(BUILD)/%/sim
	@$< $(SIM_ARGS) > $(BUILD)/$@/log.txt; echo "== $@"; grep -v '^- ' $(BUILD)/$@/log.txt; grep -q '^PASS' $(BUILD)/$@/log.txt
lenet-sram: $(BUILD)/soc_sram/sim $(BUILD)/lenet.mem
	$(call run,soc_sram,lenet)
memory-sram: $(BUILD)/soc_sram/sim $(BUILD)/memory.mem
	$(call run,soc_sram,memory)
lenet: $(BUILD)/soc_std/sim $(BUILD)/lenet.mem
	$(call run,soc_std,lenet)
lenet-delay: $(BUILD)/soc_delay/sim $(BUILD)/lenet.mem
	$(call run,soc_delay,lenet,+MEM_LATENCY=20 +MEM_JITTER=4)
lenet-dma: $(BUILD)/soc_std/sim $(BUILD)/lenet_dma.mem
	$(call run,soc_std,lenet_dma)
lenet-dma-delay: $(BUILD)/soc_delay/sim $(BUILD)/lenet_dma.mem
	$(call run,soc_delay,lenet_dma,+MEM_LATENCY=20 +MEM_JITTER=4)
lenet-dma-sram: $(BUILD)/soc_sram/sim $(BUILD)/lenet_dma.mem
	$(call run,soc_sram,lenet_dma)
zybo-lenet: $(BUILD)/soc_sram/sim $(BUILD)/zybo_lenet.mem
	$(call run,soc_sram,zybo_lenet)
	$(call same_as_board,ours,RESULT|DUMP|Y|PASS|FAIL)
zybo-lenet-m2: $(BUILD)/soc_m2/sim $(BUILD)/zybo_lenet.mem
	$(call run,soc_m2,zybo_lenet)
	$(call same_as_board,m2,RESULT|PASS|FAIL)
zybo-lenet-paper: $(BUILD)/soc_paper/sim $(BUILD)/zybo_lenet.mem
	$(call run,soc_paper,zybo_lenet)
	$(call same_as_board,paper,RESULT|PASS|FAIL)
memory: $(BUILD)/soc_std/sim $(BUILD)/memory.mem
	$(call run,soc_std,memory)
memory-delay: $(BUILD)/soc_delay/sim $(BUILD)/memory.mem
	$(call run,soc_delay,memory,+MEM_LATENCY=3 +MEM_JITTER=6)
matmul: $(BUILD)/soc_std/sim $(BUILD)/matmul.mem
	$(call run,soc_std,matmul)
ordering: $(BUILD)/soc_std/sim $(BUILD)/ordering.mem
	$(call run,soc_std,ordering)
matmul-delay: $(BUILD)/soc_delay/sim $(BUILD)/matmul.mem
	$(call run,soc_delay,matmul)
ordering-delay: $(BUILD)/soc_delay/sim $(BUILD)/ordering.mem
	$(call run,soc_delay,ordering)
matmul-m2: $(BUILD)/soc_m2/sim $(BUILD)/matmul.mem
	$(call run,soc_m2,matmul)
matmul-paper: $(BUILD)/soc_paper/sim $(BUILD)/matmul.mem
	$(call run,soc_paper,matmul)

dma: $(BUILD)/soc_std/sim $(BUILD)/dma.mem
	$(call run,soc_std,dma)
dma-delay: $(BUILD)/soc_delay/sim $(BUILD)/dma.mem
	$(call run,soc_delay,dma,+MEM_LATENCY=6 +MEM_JITTER=5)
dma-sram: $(BUILD)/soc_sram/sim $(BUILD)/dma.mem
	$(call run,soc_sram,dma)
kernels: $(BUILD)/soc_sram/sim $(BUILD)/kernels.mem
	$(call run,soc_sram,kernels)

lint:
	verilator --lint-only -Wall -Wno-fatal --top-module athena_tpu_soc $(RTL) 2>&1 | grep -A3 -E 'rtl/(axil_master|axi4_master|mem_arb|tpu_dma|athena_tpu_soc)' || true
clean:
	rm -rf $(BUILD)

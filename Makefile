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
SOC_RTL    := rtl/axil_master.sv rtl/axi4_master.sv rtl/axi_sram.sv rtl/athena_tpu_soc.sv
RTL        := $(ATHENA_RTL) $(TPU_RTL) $(SOC_RTL)
TB         := tb/axil_delay.sv tb/axi_ram.sv tb/tb_soc.sv
VFLAGS     := --binary --timing -O3 -j 4 -Wno-fatal -Wno-lint -Wno-style --quiet --x-initial unique

.PHONY: all test bridge memory-port memory-port-sram sram lenet-sram memory-sram lenet lenet-delay memory memory-delay matmul ordering ordering-delay matmul-delay matmul-m2 matmul-paper lint clean
all: test
test: bridge memory-port memory-port-sram sram lenet-sram memory-sram lenet memory lenet-delay memory-delay matmul ordering matmul-delay ordering-delay matmul-m2 matmul-paper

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

# ---- programs
$(BUILD)/lenet_data.h: scripts/make_lenet.py
	@mkdir -p $(@D)
	python3 scripts/make_lenet.py $(TPU) $@
$(BUILD)/lenet.elf: $(BUILD)/lenet_data.h
$(BUILD)/memory.elf: CFLAGS += -fno-strict-aliasing   # reads one array at several sizes
$(BUILD)/vectors.h: scripts/make_vectors.py
	@mkdir -p $(@D)
	python3 scripts/make_vectors.py $(TPU)/vectors $@
$(BUILD)/%.elf: sw/%.c sw/console.h sw/link.ld $(BUILD)/vectors.h $(TPU)/fw/src/dnn_driver.c
	$(CC) $(CFLAGS) $(LDFLAGS) $(ATHENA)/software/freertos_coremark/startup.S sw/$*.c $(TPU)/fw/src/dnn_driver.c -lgcc -o $@
$(BUILD)/%.mem: $(BUILD)/%.elf
	$(OBJCOPY) -O binary -R .xmem $< $(BUILD)/$*.bin
	$(OBJCOPY) -O binary -j .xmem $< $(BUILD)/$*.xbin
	python3 $(ATHENA)/tools/elf_to_mem.py $(BUILD)/$*.bin $@
	python3 -c "import sys, struct; d = open(sys.argv[1], 'rb').read(); d += bytes(-len(d) % 4); open(sys.argv[2], 'w').write(''.join('%08x\n' % w for w in struct.unpack('<%dI' % (len(d) // 4), d)))" $(BUILD)/$*.xbin $(BUILD)/$*.xmem

# ---- runs: $(call run,<simulator>,<program>)
define run
@mkdir -p $(BUILD)/run_$@ && cp $(BUILD)/$(2).mem $(BUILD)/run_$@/Test_All.mem && cp $(BUILD)/$(2).xmem $(BUILD)/run_$@/XMem.mem
@cd $(BUILD)/run_$@ && ../$(1)/sim $(3) $(SIM_ARGS) > log.txt 2>&1; echo "== $@"; grep -v '^- ' log.txt; grep -q 'TB PASS' log.txt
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

lint:
	verilator --lint-only -Wall -Wno-fatal --top-module athena_tpu_soc $(RTL) 2>&1 | grep -A3 -E 'rtl/(axil_master|athena_tpu_soc)' || true
clean:
	rm -rf $(BUILD)

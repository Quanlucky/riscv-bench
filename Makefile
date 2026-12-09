# ==============================================================================
# riscv-bench 统一多核评测平台主 Makefile
# 用法示例：
#   make run CORE=picorv32 BENCH=smoke            # 跑 PicoRV32 冒烟基准（默认 -O2）
#   make run CORE=ibex     BENCH=smoke            # 跑 Ibex 冒烟基准（同一份 firmware.hex！）
#   make run CORE=picorv32 BENCH=smoke VCD=1      # 导出波形 results/picorv32_smoke.vcd
#   make clean                                    # 清理构建产物
# ==============================================================================

CORE       ?= ibex
CORES      ?= ibex picorv32
BENCH      ?= smoke
MARCH      ?= rv32i
MABI       ?= ilp32
OPT        ?= -O2
FREQ_MHZ   ?= 100
MAX_CYCLES ?= 5000000
VCD        ?= 0

CROSS      ?= riscv64-unknown-elf-
CC          = $(CROSS)gcc
OBJCOPY     = $(CROSS)objcopy
OBJDUMP     = $(CROSS)objdump
SIZE        = $(CROSS)size
VERILATOR  ?= verilator

BUILD_DIR   = build
BENCH_DIR   = $(BUILD_DIR)/bench/$(BENCH)_$(MARCH)_$(subst -,,$(OPT))
SIM_OBJ_DIR = $(BUILD_DIR)/sim_$(CORE)
SIM_BIN     = $(SIM_OBJ_DIR)/Vsoc_top

CFLAGS      = -march=$(MARCH) -mabi=$(MABI) $(OPT) -g -Wall -Wextra \
              -ffreestanding -nostdlib -fno-builtin -fno-tree-loop-distribute-patterns \
              -Ibench/common
LDFLAGS     = -T bench/common/linker.ld -nostdlib -Wl,--no-warn-rwx-segments
LIBGCC      = $(shell $(CC) -march=$(MARCH) -mabi=$(MABI) -print-libgcc-file-name)

VERILATOR_FLAGS = --cc --exe --build -j 0 --trace --timing --timescale 1ns/1ps \
                  -Wno-WIDTH -Wno-UNUSED -Wno-UNDRIVEN -Wno-PINMISSING \
                  -Wno-CASEINCOMPLETE -Wno-CASEOVERLAP -Wno-LITENDIAN \
                  -Wno-MULTIDRIVEN -Wno-SYNCASYNCNET -Wno-BLKANDNBLK \
                  -Wno-CMPCONST -Wno-UNSIGNED -Wno-DECLFILENAME \
                  -Wno-TIMESCALEMOD -Wno-UNOPTFLAT \
                  --top-module soc_top

PLATFORM_RTL = platform/rtl/axi_ram_mmio.sv platform/rtl/soc_top.sv
CORE_FILELIST = cores/$(CORE)/filelist.f

.PHONY: all build-core build-bench run compare report clean

all: run

# 1. 编译待测核 Verilator 仿真器（每核只需编译一次，换基准免重编译！）
build-core: $(SIM_BIN)

$(SIM_BIN): $(CORE_FILELIST) $(PLATFORM_RTL) platform/sim/tb_top.cpp
	@mkdir -p $(BUILD_DIR)
	$(VERILATOR) $(VERILATOR_FLAGS) \
		--Mdir $(SIM_OBJ_DIR) \
		-f $(CORE_FILELIST) \
		$(PLATFORM_RTL) \
		$(CURDIR)/platform/sim/tb_top.cpp

# 2. 编译裸机基准（所有核共享同一份 ELF / HEX！）
build-bench: $(BENCH_DIR)/firmware.hex $(BENCH_DIR)/firmware.dis

$(BENCH_DIR)/firmware.elf: bench/common/start.S bench/common/linker.ld bench/common/mmio.h bench/$(BENCH)/main.c
	@mkdir -p $(BENCH_DIR)
	$(CC) $(CFLAGS) $(LDFLAGS) bench/common/start.S bench/$(BENCH)/main.c $(LIBGCC) -o $@
	$(SIZE) $@ > $(BENCH_DIR)/size.txt
	@cat $(BENCH_DIR)/size.txt

$(BENCH_DIR)/firmware.dis: $(BENCH_DIR)/firmware.elf
	$(OBJDUMP) -d -S $< > $@

$(BENCH_DIR)/firmware.bin: $(BENCH_DIR)/firmware.elf
	$(OBJCOPY) -O binary $< $@

$(BENCH_DIR)/firmware.hex: $(BENCH_DIR)/firmware.bin bench/common/bin2hex.py
	python3 bench/common/bin2hex.py $< $@

# 3. 运行评测并打印全部 6 项指标
run: build-core build-bench
	@mkdir -p results
	@CODE_BYTES=$$(awk 'NR==2 {print $$1}' $(BENCH_DIR)/size.txt); \
	VCD_ARG=""; \
	if [ "$(VCD)" = "1" ]; then VCD_ARG="+VCD=results/$(CORE)_$(BENCH).vcd"; fi; \
	bash -o pipefail -c "$(SIM_BIN) \
		+CORE=$(CORE) \
		+BENCH=$(BENCH) \
		+HEX=$(BENCH_DIR)/firmware.hex \
		+CODE_BYTES=$$CODE_BYTES \
		+FREQ_MHZ=$(FREQ_MHZ) \
		+MAX_CYCLES=$(MAX_CYCLES) \
		$$VCD_ARG | tee results/$(CORE)_$(BENCH).log"

# 4. 一键多核同台对比（便于本地复测与 B 线 CI 自动汇总）
compare:
	@for c in $(CORES); do \
		$(MAKE) --no-print-directory run CORE=$$c BENCH=$(BENCH) OPT=$(OPT) MARCH=$(MARCH) FREQ_MHZ=$(FREQ_MHZ) VCD=$(VCD); \
	done
	@echo ""
	@echo "================ MULTI-CORE COMPARISON ($(BENCH), $(MARCH) $(OPT)) ================"
	@grep -h '^\[METRIC\]' $(foreach c,$(CORES),results/$(c)_$(BENCH).log) || true

# 5. 一键运行全量 7 项基准并导出 results/results.json 与 results/summary.csv
report:
	python3 scripts/run_bench.py \
		--cores="$(CORES)" \
		--isa=$(MARCH) --opt=$(OPT) --freq-mhz=$(FREQ_MHZ) --max-cycles=$(MAX_CYCLES) \
		$(if $(filter 1,$(VCD)),--vcd,)

clean:
	rm -rf $(BUILD_DIR) results/*.log results/*.vcd results/*.json results/*.csv

# ==============================================================================
# riscv-bench 统一多核评测平台主 Makefile
# 用法示例：
#   make run CORE=picorv32 BENCH=smoke            # 跑 PicoRV32 冒烟基准（默认 -O2）
#   make run CORE=ibex     BENCH=smoke            # 跑 Ibex 冒烟基准（同一份 firmware.hex！）
#   make run CORE=picorv32 BENCH=smoke VCD=1      # 导出波形 results/picorv32_smoke.vcd
#   make clean                                    # 清理构建产物
# ==============================================================================

CORE       ?= ibex
CORES      ?= ibex picorv32 vexriscv
BENCH      ?= smoke
SUITE      ?= all
MARCH      ?= rv32i
MABI       ?= ilp32
OPT        ?= -O2
FREQ_MHZ   ?= 100
MAX_CYCLES ?= 5000000
VCD        ?= 0
CONFIG_TAG ?= $(MARCH)
CORE_DEFINES ?=

# 自动按 MARCH 推导硬件扩展宏（仅解析 _ 前的标准单字母扩展，避免误匹配 _zicsr 等后缀）
ISA_BASE    := $(firstword $(subst _, ,$(MARCH)))
ISA_EXTS    := $(patsubst rv32%,%,$(ISA_BASE))
ISA_DEFINES := $(if $(findstring m,$(ISA_EXTS)),+define+CORE_ISA_M) \
               $(if $(findstring c,$(ISA_EXTS)),+define+CORE_ISA_C)

CROSS      ?= riscv64-unknown-elf-
CC          = $(CROSS)gcc
AR          = $(CROSS)ar
OBJCOPY     = $(CROSS)objcopy
OBJDUMP     = $(CROSS)objdump
SIZE        = $(CROSS)size
VERILATOR  ?= verilator

BUILD_DIR   = build
COMMON_DIR  = $(BUILD_DIR)/common/$(MARCH)_$(subst -,,$(OPT))
LIBMEM      = $(COMMON_DIR)/libmem.a
LIBC_SRCS   = $(wildcard bench/common/libc/*.c)
LIBC_HDRS   = $(wildcard bench/common/libc/*.h)
LIBC_OBJS   = $(patsubst bench/common/libc/%.c,$(COMMON_DIR)/%.o,$(LIBC_SRCS))
BENCH_ID    = $(subst /,_,$(BENCH))
BENCH_DIR   = $(BUILD_DIR)/bench/$(BENCH_ID)_$(MARCH)_$(subst -,,$(OPT))
SIM_OBJ_DIR = $(BUILD_DIR)/sim_$(CORE)_$(CONFIG_TAG)
SIM_BIN     = $(SIM_OBJ_DIR)/Vsoc_top

# 支持单文件或多文件外部 C 测试集（如 CoreMark / Embench-IoT）：
# 默认自动收集 bench/$(BENCH)/*.c，若存在 bench/$(BENCH)/bench.mk 可追加公共源码与宏定义
BENCH_CRT0   = bench/common/start.S
BENCH_SRCS   = $(wildcard bench/$(BENCH)/*.c)
BENCH_HDRS   = $(wildcard bench/$(BENCH)/*.h)
BENCH_CFLAGS = -Ibench/$(BENCH)
BENCH_MK     = $(wildcard bench/$(BENCH)/bench.mk)
-include $(BENCH_MK)

CFLAGS      = -march=$(MARCH) -mabi=$(MABI) $(OPT) -g -Wall -Wextra \
              -ffreestanding -nostdlib -fno-builtin -fno-tree-loop-distribute-patterns \
              -Ibench/common -Ibench/common/libc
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
CORE_RTL = $(shell awk '!/^[[:space:]]*(#|$$|[-+])/' $(CORE_FILELIST) 2>/dev/null)
SIM_FLAGS_FILE = $(SIM_OBJ_DIR)/.build_flags
SIM_FLAGS_STR  = $(strip $(ISA_DEFINES) $(CORE_DEFINES))

# 仅在编译/运行目标下比对宏指纹：内容未变则不触碰时间戳，内容变化则自动触发重编
ifneq ($(filter all build-core run,$(or $(MAKECMDGOALS),all)),)
_SYNC_SIM_FLAGS := $(shell mkdir -p $(SIM_OBJ_DIR); printf '%s\n' '$(SIM_FLAGS_STR)' | cmp -s - $(SIM_FLAGS_FILE) 2>/dev/null || printf '%s\n' '$(SIM_FLAGS_STR)' > $(SIM_FLAGS_FILE))
endif

.PHONY: all build-core build-bench run compare report clean

all: run

# 1. 编译待测核 Verilator 仿真器（每核/配置只需编译一次；若 ISA_DEFINES / CORE_DEFINES 变化则自动重编）
build-core: $(SIM_BIN)

$(SIM_BIN): $(CORE_FILELIST) $(CORE_RTL) $(PLATFORM_RTL) platform/sim/tb_top.cpp $(SIM_FLAGS_FILE)
	@mkdir -p $(BUILD_DIR)
	$(VERILATOR) $(VERILATOR_FLAGS) \
		$(ISA_DEFINES) $(CORE_DEFINES) \
		--Mdir $(SIM_OBJ_DIR) \
		-f $(CORE_FILELIST) \
		$(PLATFORM_RTL) \
		$(CURDIR)/platform/sim/tb_top.cpp
	@touch $@

# 2. 编译裸机基准（所有核共享同一份 ELF / HEX！）
build-bench: $(BENCH_DIR)/firmware.hex $(BENCH_DIR)/firmware.dis $(BENCH_DIR)/size.txt

$(COMMON_DIR)/%.o: bench/common/libc/%.c $(LIBC_HDRS)
	@mkdir -p $(COMMON_DIR)
	$(CC) $(CFLAGS) -c $< -o $@

$(LIBMEM): $(LIBC_OBJS)
	$(AR) rcs $@ $^

$(BENCH_DIR)/firmware.elf: $(BENCH_CRT0) bench/common/linker.ld bench/common/mmio.h $(LIBC_HDRS) $(BENCH_SRCS) $(BENCH_HDRS) $(BENCH_MK) $(LIBMEM)
	@test -n "$(strip $(BENCH_SRCS))" || { echo "[ERROR] No .c sources found for BENCH=$(BENCH) (expected bench/$(BENCH)/*.c or bench.mk)"; exit 1; }
	@mkdir -p $(BENCH_DIR)
	$(CC) $(CFLAGS) $(BENCH_CFLAGS) $(LDFLAGS) $(BENCH_CRT0) $(BENCH_SRCS) $(LIBMEM) $(LIBGCC) -o $@

$(BENCH_DIR)/size.txt: $(BENCH_DIR)/firmware.elf
	$(SIZE) $< > $@
	@cat $@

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
	if [ "$(VCD)" = "1" ]; then VCD_ARG="+VCD=results/$(CORE)_$(BENCH_ID).vcd"; fi; \
	bash -o pipefail -c "$(SIM_BIN) \
		+CORE=$(CORE) \
		+BENCH=$(BENCH) \
		+HEX=$(BENCH_DIR)/firmware.hex \
		+CODE_BYTES=$$CODE_BYTES \
		+FREQ_MHZ=$(FREQ_MHZ) \
		+MAX_CYCLES=$(MAX_CYCLES) \
		$$VCD_ARG 2>&1 | tee results/$(CORE)_$(BENCH_ID).log"

# 4. 一键多核同台对比（便于本地复测与 B 线 CI 自动汇总）
compare:
	@set -e; for c in $(CORES); do \
		$(MAKE) --no-print-directory run CORE=$$c BENCH=$(BENCH) OPT=$(OPT) MARCH=$(MARCH) CONFIG_TAG=$(CONFIG_TAG) CORE_DEFINES="$(CORE_DEFINES)" FREQ_MHZ=$(FREQ_MHZ) MAX_CYCLES=$(MAX_CYCLES) VCD=$(VCD); \
	done
	@echo ""
	@echo "================ MULTI-CORE COMPARISON ($(BENCH), $(MARCH) $(OPT)) ================"
	@grep -h '^\[METRIC\]' $(foreach c,$(CORES),results/$(c)_$(BENCH_ID).log) || true

# 5. 一键批量评测并导出 results/results.json 与 results/summary.csv
#    默认 SUITE=all（全量）；可按测试集点选，如 SUITE=embench / SUITE=coremark / SUITE=sanity,microbench,coremark
report:
	python3 scripts/run_bench.py \
		--cores="$(CORES)" \
		--suite="$(SUITE)" \
		--isa=$(MARCH) --opt=$(OPT) --config-tag=$(CONFIG_TAG) --core-defines="$(CORE_DEFINES)" \
		--freq-mhz=$(FREQ_MHZ) \
		$(if $(filter file default undefined,$(origin MAX_CYCLES)),,--max-cycles=$(MAX_CYCLES)) \
		$(if $(filter 1,$(VCD)),--vcd,)

clean:
	rm -rf $(BUILD_DIR) results/*.log results/*.vcd results/*.json results/*.csv

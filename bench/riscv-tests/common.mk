# riscv-tests (rv32ui / rv32um) 共用汇编编译配置（由各子题 bench.mk 显式 include）
RISCV_TESTS_DIR := bench/riscv-tests

# 官方汇编测试自带 _start（位于 env/riscv_test.h），不链接 C 启动汇编 start.S
BENCH_CRT0   :=
BENCH_HDRS   += $(RISCV_TESTS_DIR)/env/riscv_test.h \
                $(RISCV_TESTS_DIR)/isa/macros/scalar/test_macros.h \
                $(wildcard $(RISCV_TESTS_DIR)/isa/rv64ui/*.S)
BENCH_MK     += $(RISCV_TESTS_DIR)/common.mk
BENCH_CFLAGS += -I$(RISCV_TESTS_DIR)/env \
                -I$(RISCV_TESTS_DIR)/isa/macros/scalar

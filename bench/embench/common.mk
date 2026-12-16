# Embench-IoT 16 项纯整数基准共用编译配置（由各子题 bench.mk 统一 include）
EMBENCH_SUP := bench/embench/support
EMBENCH_GSF ?= 1

BENCH_SRCS   += $(EMBENCH_SUP)/main.c \
                $(EMBENCH_SUP)/beebsc.c \
                $(EMBENCH_SUP)/boardsupport.c
BENCH_HDRS   += $(wildcard $(EMBENCH_SUP)/*.h)
BENCH_MK     += bench/embench/common.mk
BENCH_CFLAGS += -I$(EMBENCH_SUP) \
                -DHAVE_BOARDSUPPORT_H \
                -DGLOBAL_SCALE_FACTOR=$(EMBENCH_GSF) \
                -Wno-unused-parameter -Wno-unused-variable -Wno-unused-but-set-variable \
                -Wno-sign-compare -Wno-implicit-fallthrough -Wno-misleading-indentation \
                -Wno-maybe-uninitialized -Wno-unused-value -Wno-parentheses

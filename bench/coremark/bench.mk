COREMARK_ITERS ?= 1
BENCH_CFLAGS += -DITERATIONS=$(COREMARK_ITERS) -DMEM_METHOD=MEM_STATIC -DPERFORMANCE_RUN=1 -Wno-unused-parameter -Wno-unused-variable -Wno-sign-compare -Wno-maybe-uninitialized

/* ============================================================================
 * 裸机最小 <stdlib.h> 头文件 (bench/common/libc/stdlib.h)
 * 说明：提供 abs/labs/llabs 内联实现，以及写 0x1000_0000 退出寄存器的 exit/abort。
 * ============================================================================ */
#ifndef RISCV_BENCH_LIBC_STDLIB_H
#define RISCV_BENCH_LIBC_STDLIB_H

#include <stddef.h>
#include <stdint.h>

#define EXIT_SUCCESS 0
#define EXIT_FAILURE 1

static inline int abs(int x) {
    return x < 0 ? -x : x;
}

static inline long labs(long x) {
    return x < 0 ? -x : x;
}

static inline long long llabs(long long x) {
    return x < 0 ? -x : x;
}

static inline __attribute__((noreturn)) void exit(int status) {
    *(volatile uint32_t *)0x10000000UL = (uint32_t)status;
    while (1) {
    }
}

static inline __attribute__((noreturn)) void abort(void) {
    exit(2);
}

#endif /* RISCV_BENCH_LIBC_STDLIB_H */

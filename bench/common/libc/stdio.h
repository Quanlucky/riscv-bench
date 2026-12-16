/* ============================================================================
 * 裸机最小 <stdio.h> 头文件 (bench/common/libc/stdio.h)
 * 说明：极简空桩，供外部基准源码中的 #include <stdio.h> 与调试分支过编；
 *       实际串口输出请直接使用 bench/common/mmio.h 的 sim_puts / sim_putu32。
 * ============================================================================ */
#ifndef RISCV_BENCH_LIBC_STDIO_H
#define RISCV_BENCH_LIBC_STDIO_H

#include <stddef.h>

#ifndef EOF
#define EOF (-1)
#endif

static inline int printf(const char *fmt, ...) {
    (void)fmt;
    return 0;
}

static inline int puts(const char *s) {
    (void)s;
    return 0;
}

static inline int putchar(int c) {
    return c;
}

#endif /* RISCV_BENCH_LIBC_STDIO_H */

/* ============================================================================
 * 裸机最小 <assert.h> 头文件 (bench/common/libc/assert.h)
 * 说明：未定义 NDEBUG 时断言失败会向 0x1000_0000 写非零退出码立即终止仿真；
 *       定义 NDEBUG 时展开为空操作，零额外周期开销。
 * ============================================================================ */
#ifndef RISCV_BENCH_LIBC_ASSERT_H
#define RISCV_BENCH_LIBC_ASSERT_H

#ifdef NDEBUG
#define assert(expr) ((void)0)
#else
#define assert(expr) do { \
    if (!(expr)) { \
        *(volatile unsigned int *)0x10000000UL = 3U; \
        while (1) { } \
    } \
} while (0)
#endif

#endif /* RISCV_BENCH_LIBC_ASSERT_H */

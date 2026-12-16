/* ============================================================================
 * 裸机最小 <math.h> 占位头文件 (bench/common/libc/math.h)
 * 说明：部分纯整数基准（如 Embench-IoT 的 huffbench）源码顶部包含 #include <math.h>
 *       但实际未调用任何浮点数学函数；本占位头用于满足纯 RV32I 零 libm 依赖编译。
 * ============================================================================ */
#ifndef RISCV_BENCH_LIBC_MATH_H
#define RISCV_BENCH_LIBC_MATH_H

#endif /* RISCV_BENCH_LIBC_MATH_H */

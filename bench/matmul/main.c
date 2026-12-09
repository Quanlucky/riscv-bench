/* ============================================================================
 * 自编微测试 1：8x8 整数矩阵乘法 (bench/matmul/main.c)
 * 侧重考核：嵌套循环乘加计算 (MAC)、二维数组跨步访存、RV32I 软乘 vs RV32IM 硬乘对比
 * ============================================================================ */
#include <stdint.h>
#include "mmio.h"

#define N 8

static int32_t mat_a[N][N];
static int32_t mat_b[N][N];
static int32_t mat_c[N][N];
static volatile int32_t g_seed = 3;

__attribute__((noinline))
static void matmul_kernel(const int32_t a[N][N], const int32_t b[N][N], int32_t c[N][N]) {
    for (int i = 0; i < N; ++i) {
        for (int j = 0; j < N; ++j) {
            int32_t acc = 0;
            for (int k = 0; k < N; ++k) {
                acc += a[i][k] * b[k][j];
            }
            c[i][j] = acc;
        }
    }
}

int main(void) {
    int32_t seed = g_seed;
    for (int i = 0; i < N; ++i) {
        for (int j = 0; j < N; ++j) {
            mat_a[i][j] = (((i * 7 + j * 3 + seed) & 0xF) - 8);
            mat_b[i][j] = (((i * 5 + j * 11 + seed) & 0xF) - 7);
            mat_c[i][j] = 0;
        }
    }

    matmul_kernel(mat_a, mat_b, mat_c);

    int32_t sum = 0;
    int32_t hash = 0;
    for (int i = 0; i < N; ++i) {
        for (int j = 0; j < N; ++j) {
            int32_t v = mat_c[i][j];
            sum  += v;
            hash += (i * N + j + 1) * v;
        }
    }

    if (sum != -384 || hash != -8448) {
        sim_puts("FAIL: matmul mismatch\n");
        return 1;
    }

    sim_puts("PASS: matmul 8x8 OK\n");
    return 0;
}

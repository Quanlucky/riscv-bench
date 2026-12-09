/* ============================================================================
 * 自编微测试 3：16 阶定点 FIR 数字滤波器 (bench/fir/main.c)
 * 侧重考核：嵌入式 DSP 滑动窗口双数组访存 + 乘加累加器 (MAC) 循环
 * ============================================================================ */
#include <stdint.h>
#include "mmio.h"

#define TAPS 16
#define SIG_LEN 64

static const int32_t fir_coeff[TAPS] = {
    1, 2, 4, 7, 11, 15, 18, 20,
    20, 18, 15, 11, 7, 4, 2, 1
};

static int32_t sig_x[SIG_LEN + TAPS - 1];
static int32_t sig_y[SIG_LEN];
static volatile int32_t g_bias = 7;

__attribute__((noinline))
static void fir_filter(const int32_t *x, const int32_t *h, int32_t *y, int len) {
    for (int n = 0; n < len; ++n) {
        int32_t acc = 0;
        for (int k = 0; k < TAPS; ++k) {
            acc += h[k] * x[n + TAPS - 1 - k];
        }
        y[n] = acc;
    }
}

int main(void) {
    int32_t bias = g_bias;
    for (int i = 0; i < SIG_LEN + TAPS - 1; ++i) {
        sig_x[i] = (((i * 29 + bias) & 0x3F) - 31);
    }

    fir_filter(sig_x, fir_coeff, sig_y, SIG_LEN);

    int32_t sum = 0;
    int32_t wsum = 0;
    for (int n = 0; n < SIG_LEN; ++n) {
        sum  += sig_y[n];
        wsum += (n + 1) * sig_y[n];
    }

    if (sum != 4992 || wsum != 153536) {
        sim_puts("FAIL: fir mismatch\n");
        return 1;
    }

    sim_puts("PASS: fir 16-tap x 64 OK\n");
    return 0;
}

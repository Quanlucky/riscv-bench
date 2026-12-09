/* ============================================================================
 * 自编微测试 5：128 元素递归快速排序 (bench/qsort/main.c)
 * 侧重考核：函数递归调用与栈帧压栈/出栈 (sp/ra/s0)、数据相关分支与原地交换访存
 * ============================================================================ */
#include <stdint.h>
#include "mmio.h"

#define ARR_LEN 128

static int32_t qbuf[ARR_LEN];
static volatile uint32_t g_prng_init = 0x9E3779B9U;

__attribute__((noinline))
static int partition(int32_t *a, int lo, int hi) {
    int32_t pivot = a[hi];
    int i = lo - 1;
    for (int j = lo; j < hi; ++j) {
        if (a[j] <= pivot) {
            i++;
            int32_t tmp = a[i];
            a[i] = a[j];
            a[j] = tmp;
        }
    }
    int32_t tmp = a[i + 1];
    a[i + 1] = a[hi];
    a[hi] = tmp;
    return i + 1;
}

__attribute__((noinline))
static void quicksort(int32_t *a, int lo, int hi) {
    if (lo < hi) {
        int p = partition(a, lo, hi);
        quicksort(a, lo, p - 1);
        quicksort(a, p + 1, hi);
    }
}

int main(void) {
    uint32_t st = g_prng_init;
    for (int i = 0; i < ARR_LEN; ++i) {
        st ^= st << 13;
        st ^= st >> 17;
        st ^= st << 5;
        qbuf[i] = (int32_t)(st & 0xFFFU) - 2048;
    }

    quicksort(qbuf, 0, ARR_LEN - 1);

    int32_t sum = 0;
    uint32_t xhash = 0;
    for (int i = 0; i < ARR_LEN; ++i) {
        if (i > 0 && qbuf[i] < qbuf[i - 1]) {
            sim_puts("FAIL: qsort order\n");
            return 1;
        }
        sum += qbuf[i];
        xhash ^= (uint32_t)qbuf[i];
    }

    if (sum != 2610 || xhash != 0x000000C0U || qbuf[0] != -1877 || qbuf[ARR_LEN - 1] != 1979) {
        sim_puts("FAIL: qsort checksum\n");
        return 2;
    }

    sim_puts("PASS: qsort 128 elems OK\n");
    return 0;
}

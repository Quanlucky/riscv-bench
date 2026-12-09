/* ============================================================================
 * 自编微测试 4：高频二分查找 (bench/bsearch/main.c)
 * 侧重考核：不可预测数据相关条件分支 -> 专门放大流水线分支冲刷 (flush_events) 瓶颈！
 * 特点：查询生成采用纯 xorshift32（零乘除法），确保 100% 聚焦分支与随机数组读取
 * ============================================================================ */
#include <stdint.h>
#include "mmio.h"

#define TABLE_SIZE 256
#define NUM_QUERIES 512

static int32_t sorted_tbl[TABLE_SIZE];
static volatile uint32_t g_prng_init = 0x12345678U;

__attribute__((noinline))
static int32_t binary_search(const int32_t *arr, int32_t n, int32_t key) {
    int32_t lo = 0;
    int32_t hi = n - 1;
    while (lo <= hi) {
        int32_t mid = (lo + hi) >> 1;
        int32_t val = arr[mid];
        if (val == key) {
            return mid;
        } else if (val < key) {
            lo = mid + 1;
        } else {
            hi = mid - 1;
        }
    }
    return -1;
}

int main(void) {
    for (int32_t i = 0; i < TABLE_SIZE; ++i) {
        sorted_tbl[i] = (i << 2) - 100;
    }

    uint32_t st = g_prng_init;
    int32_t hits = 0;
    int32_t idx_sum = 0;

    for (int q = 0; q < NUM_QUERIES; ++q) {
        st ^= st << 13;
        st ^= st >> 17;
        st ^= st << 5;
        int32_t key = (int32_t)(st & 0x3FFU) - 100;
        int32_t pos = binary_search(sorted_tbl, TABLE_SIZE, key);
        if (pos >= 0) {
            hits++;
            idx_sum += pos;
        }
    }

    if (hits != 131 || idx_sum != 17173) {
        sim_puts("FAIL: bsearch mismatch\n");
        return 1;
    }

    sim_puts("PASS: bsearch 512 queries hits=");
    sim_putu32((uint32_t)hits);
    sim_puts("\n");
    return 0;
}

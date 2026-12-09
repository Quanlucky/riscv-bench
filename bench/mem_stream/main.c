/* ============================================================================
 * 自编微测试 6：访存与 Load-Use 数据相关专项 (bench/mem_stream/main.c)
 * 侧重考核：
 *   - Phase A（指针追逐 Pointer Chasing）：每次 Load 地址强依赖上一拍 Load 结果，
 *     专门放大流水线 Load-Use 数据相关停顿 (stall_cycles) 与单/双总线延迟差异；
 *   - Phase B（顺序搬运与 4 路展开累加）：专门考核哈佛双总线取指与访存并发吞吐！
 * ============================================================================ */
#include <stdint.h>
#include "mmio.h"

#define WORDS 256
#define CHASE_STEPS 1024

static uint32_t next_idx[WORDS];
static uint32_t src_buf[WORDS];
static uint32_t dst_buf[WORDS];
static volatile uint32_t g_start_idx = 0;
static volatile uint32_t g_mask      = 0x0000A5A5U;

__attribute__((noinline))
static uint32_t pointer_chase(const uint32_t *nxt, uint32_t start, uint32_t steps, uint32_t *final_out) {
    uint32_t cur = start;
    uint32_t sum = 0;
    for (uint32_t s = 0; s < steps; ++s) {
        cur = nxt[cur];   /* 强 Load-Use 链：下一次访存地址完全依赖本次 Load 返回值 */
        sum += cur;
    }
    *final_out = cur;
    return sum;
}

__attribute__((noinline))
static uint32_t stream_copy_acc(const uint32_t *src, uint32_t *dst, uint32_t n, uint32_t mask) {
    for (uint32_t i = 0; i < n; ++i) {
        dst[i] = (src[i] ^ mask) + i;
    }
    uint32_t acc = 0;
    for (uint32_t i = 0; i < n; i += 4) {
        acc += dst[i] + dst[i + 1] + dst[i + 2] + dst[i + 3];
    }
    return acc;
}

int main(void) {
    for (uint32_t i = 0; i < WORDS; ++i) {
        /* 全周期单环置换：next[i] = (5*i + 17) mod 256，严格覆盖全部 256 个槽位 */
        next_idx[i] = ((i * 5U) + 17U) & 0xFFU;
        src_buf[i]  = ((i * 0x01010101U) ^ 0x13579BDFU);
    }

    uint32_t final_idx = 999U;
    uint32_t chase_sum = pointer_chase(next_idx, g_start_idx, CHASE_STEPS, &final_idx);
    if (chase_sum != 130560U || final_idx != 0U) {
        sim_puts("FAIL: pointer chase mismatch\n");
        return 1;
    }

    uint32_t acc = stream_copy_acc(src_buf, dst_buf, WORDS, g_mask);
    if (acc != 0x00007F00U) {
        sim_puts("FAIL: stream acc mismatch\n");
        return 2;
    }

    sim_puts("PASS: mem_stream chase+copy OK\n");
    return 0;
}

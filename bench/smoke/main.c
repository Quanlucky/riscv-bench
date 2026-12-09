/* ============================================================================
 * 统一裸机冒烟与自检基准 (bench/smoke/main.c)
 * 覆盖：串口 MMIO、整数累加、条件分支、数组排序、字节/半字访存校验与 .bss 清零校验
 * 所有待测核运行完全相同的 firmware.hex，校验全部通过返回 0！
 * ============================================================================ */
#include <stdint.h>
#include "mmio.h"

/* 落在 .bss 段，验证 start.S 清零逻辑是否正常 */
static uint32_t bss_guard[4];

static void insertion_sort(int32_t *arr, int n) {
    for (int i = 1; i < n; ++i) {
        int32_t key = arr[i];
        int j = i - 1;
        while (j >= 0 && arr[j] > key) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }
}

int main(void) {
    /* 1. 验证 .bss 清零 */
    for (int i = 0; i < 4; ++i) {
        if (bss_guard[i] != 0) {
            sim_puts("FAIL: bss not zero\n");
            return 1;
        }
    }

    /* 2. 整数累加 1..100 == 5050 */
    uint32_t sum = 0;
    for (uint32_t i = 1; i <= 100; ++i) {
        sum += i;
    }
    if (sum != 5050U) {
        sim_puts("FAIL: sum mismatch\n");
        return 2;
    }

    /* 3. 16 元素含负数排序 + 字节/半字访存混合校验 */
    int32_t data[16] = {
        42, -7, 19, 0, 105, -33, 8, 8,
        -1, 64, 15, -100, 27, 3, 91, -12
    };
    insertion_sort(data, 16);

    int32_t checksum = 0;
    for (int i = 0; i < 16; ++i) {
        if (i > 0 && data[i] < data[i - 1]) {
            sim_puts("FAIL: sort order\n");
            return 3;
        }
        checksum += data[i];
    }
    /* 所有元素之和恒等于 229 (正数和 382 - 负数和 153) */
    if (checksum != 229) {
        sim_puts("FAIL: checksum mismatch\n");
        return 4;
    }

    /* 4. 字节/半字访存验证 (sb/lbu/sh/lh) */
    volatile uint8_t  bytes[4] = {0x12, 0x34, 0xAB, 0xCD};
    volatile int16_t  hvals[2] = {-1234, 5678};
    if (bytes[2] != 0xAB || hvals[0] != -1234 || hvals[1] != 5678) {
        sim_puts("FAIL: subword load/store\n");
        return 5;
    }

    sim_puts("PASS: smoke sum=");
    sim_putu32(sum);
    sim_puts(", sort+mem OK\n");
    return 0;
}

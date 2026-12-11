#ifndef RISCV_BENCH_MMIO_H
#define RISCV_BENCH_MMIO_H

#include <stdint.h>

/* 统一 MMIO 虚拟串口、退出码与 ROI 计时触发地址（与 platform/rtl/axi_ram_mmio.sv 严格一致） */
#define SIM_EXIT_ADDR  0x10000000UL
#define SIM_UART_ADDR  0x10000004UL
#define SIM_TIMER_ADDR 0x10000008UL

/* 统一核心区（ROI）计时开关：供 CoreMark start/stop_time、Embench start/stop_trigger 直接调用 */
static inline void sim_timer_start(void) {
    *(volatile uint32_t *)SIM_TIMER_ADDR = 1U;
}

static inline void sim_timer_stop(void) {
    *(volatile uint32_t *)SIM_TIMER_ADDR = 0U;
}

static inline void sim_putc(char c) {
    *(volatile uint32_t *)SIM_UART_ADDR = (uint32_t)(uint8_t)c;
}

static inline void sim_puts(const char *s) {
    while (*s) {
        sim_putc(*s++);
    }
}

/* 无硬件除法十进制无符号整数打印（同时兼容纯 RV32I 与 RV32IM） */
static inline void sim_putu32(uint32_t v) {
    static const uint32_t pow10[10] = {
        1000000000U, 100000000U, 10000000U, 1000000U, 100000U,
        10000U, 1000U, 100U, 10U, 1U
    };
    int started = 0;
    for (int i = 0; i < 10; ++i) {
        uint32_t d = 0;
        while (v >= pow10[i]) {
            v -= pow10[i];
            d++;
        }
        if (d || started || i == 9) {
            sim_putc((char)('0' + d));
            started = 1;
        }
    }
}

#endif

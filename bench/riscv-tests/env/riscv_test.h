/* ============================================================================
 * riscv-tests 统一双口 AXI4-Lite 底座适配头 (bench/riscv-tests/env/riscv_test.h)
 * 说明：替代官方指向 Spike/QEMU (0x8000_0000 + tohost) 的 riscv-test-env，
 *       将官方 rv32ui / rv32um 汇编测试无缝接到本平台：
 *         - 0x0000_0000 : PicoRV32 / VexRiscv 复位入口 -> j _reset_entry
 *         - 0x0000_0080 : Ibex 复位入口 (boot_addr=0)  -> j _reset_entry
 *         - 0x1000_0000 : 统一 MMIO 退出码寄存器（PASS 写 0，FAIL 写非零用例号）
 * ============================================================================ */
#ifndef _ENV_RISCV_BENCH_TEST_H
#define _ENV_RISCV_BENCH_TEST_H

#define TESTNUM gp

#define RVTEST_RV32U
#define RVTEST_RV64U

#define RVTEST_CODE_BEGIN                                               \
        .section .text.vectors, "ax";                                   \
        .global _start;                                                 \
        .option push;                                                   \
        .option norvc;                                                  \
_start:                                                                 \
        j _reset_entry;                                                 \
        .org 0x80;                                                      \
_ibex_reset:                                                            \
        j _reset_entry;                                                 \
        .org 0x84;                                                      \
        .option pop;                                                    \
        .text;                                                          \
        .align 2;                                                       \
_reset_entry:                                                           \
        li TESTNUM, 0;

#define RVTEST_CODE_END                                                 \
        RVTEST_FAIL

#define RVTEST_PASS                                                     \
        lui t0, 0x10000;                                                \
        sw zero, 0(t0);                                                 \
1:      j 1b;

#define RVTEST_FAIL                                                     \
        beqz TESTNUM, 1f;                                               \
        j 2f;                                                           \
1:      li TESTNUM, 1;                                                  \
2:      lui t0, 0x10000;                                                \
        sw TESTNUM, 0(t0);                                              \
3:      j 3b;

#define RVTEST_DATA_BEGIN                                               \
        .align 4;                                                       \
        .global begin_signature;                                        \
begin_signature:

#define RVTEST_DATA_END                                                 \
        .align 4;                                                       \
        .global end_signature;                                          \
end_signature:

#endif /* _ENV_RISCV_BENCH_TEST_H */

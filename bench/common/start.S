/* ============================================================================
 * 多核统一裸机启动汇编 (bench/common/start.S)
 * 兼容全部 3 颗目标核（同一份 firmware.hex 一字不改直接跑！）：
 *   - 0x0000_0000 : PicoRV32 / VexRiscv 复位入口 -> j _reset_entry
 *   - 0x0000_0080 : Ibex 复位入口 (boot_addr=0 -> 0x80) -> j _reset_entry
 *   两者都只多走完全相同的 1 条跳转指令进入 _reset_entry，保证指令数绝对公平！
 * ============================================================================ */
    .section .text.vectors, "ax"
    .global _start
    .option norvc

_start:
    /* 0x00: PicoRV32 / VexRiscv 复位入口 */
    j _reset_entry

    /* 0x04 ~ 0x7C: 预留异常/中断向量占位（对齐 Ibex mtvec 256B 向量表） */
    .org 0x80
_ibex_reset:
    /* 0x80: Ibex 复位入口 (boot_addr_i = 0x0000_0000 -> 自动从 0x80 启动) */
    j _reset_entry

    .org 0x84
_reset_entry:
    /* 1. 初始化栈指针 sp = 256 KB SRAM 顶部 (0x0004_0000) */
    la   sp, _stack_top

    /* 2. 清零 .bss 未初始化全局变量区 */
    la   t0, __bss_start
    la   t1, __bss_end
1:
    bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:
    /* 3. 调用 C 入口 main()，返回值落在 a0 */
    call main

    /* 4. 将返回值写入统一 MMIO 退出寄存器 0x1000_0000，通知测试台停机验卷 */
    lui  t0, 0x10000
    sw   a0, 0(t0)

    /* 5. 原地安全停机循环（兼容无独立 trap 引脚的核） */
3:
    j    3b

/* 多核统一裸机链接脚本：256 KB 片上 SRAM (0x0000_0000 ~ 0x0004_0000) */
OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY {
    RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 256K
}

SECTIONS {
    .text : {
        KEEP(*(.text.vectors))
        *(.text*)
    } > RAM

    .rodata : {
        . = ALIGN(4);
        *(.rodata*)
        *(.srodata*)
    } > RAM

    .data : {
        . = ALIGN(4);
        *(.data*)
        *(.sdata*)
    } > RAM

    .bss : {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss*)
        *(.sbss*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > RAM

    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}

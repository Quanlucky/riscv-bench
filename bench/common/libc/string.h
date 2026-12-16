/* ============================================================================
 * 裸机最小 <string.h> 头文件 (bench/common/libc/string.h)
 * 说明：函数实体位于同目录 memops.c（编译进 libmem.a 按需链接，未引用 0 开销）。
 * ============================================================================ */
#ifndef RISCV_BENCH_LIBC_STRING_H
#define RISCV_BENCH_LIBC_STRING_H

#include <stddef.h>

void *memcpy(void *dst, const void *src, size_t n);
void *memmove(void *dst, const void *src, size_t n);
void *memset(void *dst, int c, size_t n);
int memcmp(const void *s1, const void *s2, size_t n);

size_t strlen(const char *s);
int strcmp(const char *s1, const char *s2);
int strncmp(const char *s1, const char *s2, size_t n);
char *strcpy(char *dst, const char *src);
char *strncpy(char *dst, const char *src, size_t n);
char *strchr(const char *s, int c);

#endif /* RISCV_BENCH_LIBC_STRING_H */

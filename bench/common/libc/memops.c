/* ============================================================================
 * 裸机 freestanding 最小内存与字符串操作库 (bench/common/memops.c)
 * 说明：GCC 在 -ffreestanding -nostdlib 下仍可能对结构体/局部数组初始化隐式发出
 *       memcpy / memmove / memset / memcmp 调用，CoreMark / Embench-IoT 等外部
 *       裸机基准也可能调用常见字符串基础函数（strlen / strcmp / strcpy 等）。
 *       本文件由 Makefile 编译为静态库 libmem.a 按需链接：未引用时 0 字节开销。
 * ============================================================================ */
#include <stddef.h>
#include <stdint.h>

void *memcpy(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    while (n--) {
        *d++ = *s++;
    }
    return dst;
}

void *memmove(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    if (d < s) {
        while (n--) {
            *d++ = *s++;
        }
    } else if (d > s) {
        d += n;
        s += n;
        while (n--) {
            *--d = *--s;
        }
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    uint8_t v = (uint8_t)c;
    while (n--) {
        *d++ = v;
    }
    return dst;
}

int memcmp(const void *s1, const void *s2, size_t n) {
    const uint8_t *a = (const uint8_t *)s1;
    const uint8_t *b = (const uint8_t *)s2;
    while (n--) {
        if (*a != *b) {
            return (int)*a - (int)*b;
        }
        ++a;
        ++b;
    }
    return 0;
}

size_t strlen(const char *s) {
    const char *p = s;
    while (*p) {
        ++p;
    }
    return (size_t)(p - s);
}

int strcmp(const char *s1, const char *s2) {
    while (*s1 && (*s1 == *s2)) {
        ++s1;
        ++s2;
    }
    return (int)(unsigned char)*s1 - (int)(unsigned char)*s2;
}

int strncmp(const char *s1, const char *s2, size_t n) {
    while (n--) {
        unsigned char a = (unsigned char)*s1++;
        unsigned char b = (unsigned char)*s2++;
        if (a != b || a == '\0') {
            return (int)a - (int)b;
        }
    }
    return 0;
}

char *strcpy(char *dst, const char *src) {
    char *p = dst;
    while ((*p++ = *src++) != '\0') {
    }
    return dst;
}

char *strncpy(char *dst, const char *src, size_t n) {
    char *p = dst;
    while (n && (*src != '\0')) {
        *p++ = *src++;
        --n;
    }
    while (n--) {
        *p++ = '\0';
    }
    return dst;
}

char *strchr(const char *s, int c) {
    unsigned char target = (unsigned char)c;
    while (1) {
        if ((unsigned char)*s == target) {
            return (char *)s;
        }
        if (*s == '\0') {
            return (char *)0;
        }
        ++s;
    }
}

/* ============================================================================
 * 自编微测试 2：IEEE 802.3 CRC32 校验 (bench/crc32/main.c)
 * 侧重考核：密集移位/异或位运算、数据相关条件分支与半字节查表访存
 * 校验向量：标准 ASCII "123456789" -> 0xCBF43926 + 128B 确定性载荷 -> 0x9608AC73
 * ============================================================================ */
#include <stdint.h>
#include "mmio.h"

#define PAYLOAD_LEN 128

static uint8_t payload[PAYLOAD_LEN];
static volatile uint32_t g_step = 37;
static volatile uint32_t g_bias = 13;

/* 16 项半字节查表（小体积、低 SRAM 占用，适合对比纯按位分支版） */
static const uint32_t crc32_nib_tbl[16] = {
    0x00000000U, 0x1DB71064U, 0x3B6E20C8U, 0x26D930ACU,
    0x76DC4190U, 0x6B6B51F4U, 0x4DB26158U, 0x5005713CU,
    0xEDB88320U, 0xF00F9344U, 0xD6D6A3E8U, 0xCB61B38CU,
    0x9B64C2B0U, 0x86D3D2D4U, 0xA00AE278U, 0xBDBDF21CU
};

__attribute__((noinline))
static uint32_t crc32_bitwise(const uint8_t *buf, uint32_t len) {
    uint32_t crc = 0xFFFFFFFFU;
    for (uint32_t i = 0; i < len; ++i) {
        crc ^= (uint32_t)buf[i];
        for (int b = 0; b < 8; ++b) {
            if (crc & 1U) {
                crc = (crc >> 1) ^ 0xEDB88320U;
            } else {
                crc >>= 1;
            }
        }
    }
    return ~crc;
}

__attribute__((noinline))
static uint32_t crc32_nibble(const uint8_t *buf, uint32_t len) {
    uint32_t crc = 0xFFFFFFFFU;
    for (uint32_t i = 0; i < len; ++i) {
        crc ^= (uint32_t)buf[i];
        crc = (crc >> 4) ^ crc32_nib_tbl[crc & 0xFU];
        crc = (crc >> 4) ^ crc32_nib_tbl[crc & 0xFU];
    }
    return ~crc;
}

int main(void) {
    static const uint8_t std_vec[9] = {
        '1', '2', '3', '4', '5', '6', '7', '8', '9'
    };

    uint32_t step = g_step;
    uint32_t bias = g_bias;
    for (uint32_t i = 0; i < PAYLOAD_LEN; ++i) {
        payload[i] = (uint8_t)((i * step + bias) & 0xFFU);
    }

    uint32_t c_std_bit = crc32_bitwise(std_vec, 9);
    uint32_t c_std_nib = crc32_nibble(std_vec, 9);
    if (c_std_bit != 0xCBF43926U || c_std_nib != 0xCBF43926U) {
        sim_puts("FAIL: crc32 std vector\n");
        return 1;
    }

    uint32_t c_pay_bit = crc32_bitwise(payload, PAYLOAD_LEN);
    uint32_t c_pay_nib = crc32_nibble(payload, PAYLOAD_LEN);
    if (c_pay_bit != 0x9608AC73U || c_pay_nib != 0x9608AC73U) {
        sim_puts("FAIL: crc32 payload\n");
        return 2;
    }

    sim_puts("PASS: crc32 bitwise+nibble OK\n");
    return 0;
}

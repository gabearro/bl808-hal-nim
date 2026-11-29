/* Compact RFC 1321 compression for Wi-Fi interoperability.
 * Mbed TLS owns the MD5 streaming and padding APIs. */
#include "../../../vendor/mbedtls/library/common.h"
#include <mbedtls/md5.h>
#include <mbedtls/platform_util.h>

static inline uint32_t rotate_left(uint32_t value, unsigned shift)
{
    return (value << shift) | (value >> (32 - shift));
}

int mbedtls_internal_md5_process(mbedtls_md5_context *ctx,
                                 const unsigned char data[64])
{
    static const uint8_t shifts[] = {
        7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21
    };
    static const uint32_t constants[] = {
        0xD76AA478, 0xE8C7B756, 0x242070DB, 0xC1BDCEEE,
        0xF57C0FAF, 0x4787C62A, 0xA8304613, 0xFD469501,
        0x698098D8, 0x8B44F7AF, 0xFFFF5BB1, 0x895CD7BE,
        0x6B901122, 0xFD987193, 0xA679438E, 0x49B40821,
        0xF61E2562, 0xC040B340, 0x265E5A51, 0xE9B6C7AA,
        0xD62F105D, 0x02441453, 0xD8A1E681, 0xE7D3FBC8,
        0x21E1CDE6, 0xC33707D6, 0xF4D50D87, 0x455A14ED,
        0xA9E3E905, 0xFCEFA3F8, 0x676F02D9, 0x8D2A4C8A,
        0xFFFA3942, 0x8771F681, 0x6D9D6122, 0xFDE5380C,
        0xA4BEEA44, 0x4BDECFA9, 0xF6BB4B60, 0xBEBFBC70,
        0x289B7EC6, 0xEAA127FA, 0xD4EF3085, 0x04881D05,
        0xD9D4D039, 0xE6DB99E5, 0x1FA27CF8, 0xC4AC5665,
        0xF4292244, 0x432AFF97, 0xAB9423A7, 0xFC93A039,
        0x655B59C3, 0x8F0CCC92, 0xFFEFF47D, 0x85845DD1,
        0x6FA87E4F, 0xFE2CE6E0, 0xA3014314, 0x4E0811A1,
        0xF7537E82, 0xBD3AF235, 0x2AD7D2BB, 0xEB86D391,
    };
    struct {
        uint32_t words[16], a, b, c, d, mix;
    } block;

    for (unsigned i = 0; i < 16; ++i) {
        block.words[i] = MBEDTLS_GET_UINT32_LE(data, 4 * i);
    }
    block.a = ctx->state[0];
    block.b = ctx->state[1];
    block.c = ctx->state[2];
    block.d = ctx->state[3];

    for (unsigned i = 0; i < 64; ++i) {
        unsigned slot;
        if (i < 16) {
            block.mix = block.d ^ (block.b & (block.c ^ block.d));
            slot = i;
        } else if (i < 32) {
            block.mix = block.c ^ (block.d & (block.b ^ block.c));
            slot = 5 * i + 1;
        } else if (i < 48) {
            block.mix = block.b ^ block.c ^ block.d;
            slot = 3 * i + 5;
        } else {
            block.mix = block.c ^ (block.b | ~block.d);
            slot = 7 * i;
        }
        block.mix += block.a + constants[i] + block.words[slot & 15];
        block.a = block.d;
        block.d = block.c;
        block.c = block.b;
        block.b += rotate_left(block.mix, shifts[(i / 16) * 4 + i % 4]);
    }

    ctx->state[0] += block.a;
    ctx->state[1] += block.b;
    ctx->state[2] += block.c;
    ctx->state[3] += block.d;
    mbedtls_platform_zeroize(&block, sizeof(block));
    return 0;
}

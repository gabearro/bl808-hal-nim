/* SHA-1 compression for Wi-Fi key derivation.
 * Mbed TLS supplies streaming, padding, HMAC, and PBKDF2. */
#include "../../../vendor/mbedtls/library/common.h"
#include <mbedtls/platform_util.h>
#include <mbedtls/sha1.h>

#ifndef BL808_SHA1_FUNC
#define BL808_SHA1_FUNC mbedtls_internal_sha1_process
#endif

static inline uint32_t sha1_rotl(uint32_t word, unsigned int bits)
{
    return (word << bits) | (word >> (32u - bits));
}

#define SHA1_CHOOSE(b, c, d) ((d) ^ ((b) & ((c) ^ (d))))
#define SHA1_PARITY(b, c, d) ((b) ^ (c) ^ (d))
#define SHA1_MAJORITY(b, c, d) (((b) & (c)) | ((d) & ((b) | (c))))

#define SHA1_ROUND(mix, constant, input) do {                              \
    uint32_t next = sha1_rotl(a, 5) + mix(b, c, d) +                       \
                 e + (constant) + (input);                                 \
    e = d;                                                                 \
    d = c;                                                                 \
    c = sha1_rotl(b, 30);                                                  \
    b = a;                                                                 \
    a = next;                                                              \
} while (0)

/* Four rounds share address calculations for the 16-word schedule.
 * The round-3 recurrence reads word 0 after this group has updated it. */
#define SHA1_EXPAND(i, minus14, minus3)                                    \
    (current[i] = sha1_rotl(current[i] ^ (minus14) ^                       \
                            opposite[i] ^ (minus3), 1))
#define SHA1_GROUP(round, mix, constant) do {                              \
    uint32_t *current = schedule + ((round) & 15u);                        \
    const uint32_t *following = schedule + (((round) + 4) & 15u);          \
    const uint32_t *opposite = schedule + (((round) + 8) & 15u);           \
    const uint32_t *previous = schedule + (((round) + 12) & 15u);          \
    SHA1_ROUND(mix, constant, SHA1_EXPAND(0, current[2], previous[1]));    \
    SHA1_ROUND(mix, constant, SHA1_EXPAND(1, current[3], previous[2]));    \
    SHA1_ROUND(mix, constant, SHA1_EXPAND(2, following[0], previous[3]));  \
    SHA1_ROUND(mix, constant, SHA1_EXPAND(3, following[1], current[0]));   \
} while (0)

int BL808_SHA1_FUNC(mbedtls_sha1_context *ctx, const unsigned char data[64])
{
    uint32_t schedule[16];
    uint32_t a = ctx->state[0];
    uint32_t b = ctx->state[1];
    uint32_t c = ctx->state[2];
    uint32_t d = ctx->state[3];
    uint32_t e = ctx->state[4];

    for (unsigned int i = 0; i < 16; i += 4) {
        uint32_t *words = schedule + i;
        const unsigned char *input = data + 4 * i;
        words[0] = MBEDTLS_GET_UINT32_BE(input, 0);
        words[1] = MBEDTLS_GET_UINT32_BE(input, 4);
        words[2] = MBEDTLS_GET_UINT32_BE(input, 8);
        words[3] = MBEDTLS_GET_UINT32_BE(input, 12);
        SHA1_ROUND(SHA1_CHOOSE, 0x5A827999u, words[0]);
        SHA1_ROUND(SHA1_CHOOSE, 0x5A827999u, words[1]);
        SHA1_ROUND(SHA1_CHOOSE, 0x5A827999u, words[2]);
        SHA1_ROUND(SHA1_CHOOSE, 0x5A827999u, words[3]);
    }
    SHA1_GROUP(16, SHA1_CHOOSE, 0x5A827999u);
    for (unsigned int i = 20; i < 40; i += 4) {
        SHA1_GROUP(i, SHA1_PARITY, 0x6ED9EBA1u);
    }
    for (unsigned int i = 40; i < 60; i += 4) {
        SHA1_GROUP(i, SHA1_MAJORITY, 0x8F1BBCDCu);
    }
    for (unsigned int i = 60; i < 80; i += 4) {
        SHA1_GROUP(i, SHA1_PARITY, 0xCA62C1D6u);
    }

    ctx->state[0] += a;
    ctx->state[1] += b;
    ctx->state[2] += c;
    ctx->state[3] += d;
    ctx->state[4] += e;
    mbedtls_platform_zeroize(schedule, sizeof(schedule));
    return 0;
}

/* WPA AES modes over the shared Mbed TLS block provider. The SDK APIs return
 * a status for the whole operation, including failures partway through. */
#include <stdint.h>
#include <string.h>
#include <mbedtls/platform_util.h>
#include "wpa_cmac.h"

enum { AES_BLOCK_BYTES = 16, KW_WORD_BYTES = 8, KW_ROUNDS = 6 };

static void xor_counter(unsigned char word[KW_WORD_BYTES], size_t counter)
{
    for (size_t i = KW_WORD_BYTES; counter != 0; counter >>= 8) {
        word[--i] ^= (unsigned char) counter;
    }
}

/* RFC 3394 with the 128-bit KEK used by the supplicant. The SDK also
 * accepts a single 64-bit data word for its legacy key-data callers. */
static int aes_key_wrap(const unsigned char *key, int n,
                        const unsigned char *input, unsigned char *output,
                        int mode)
{
    if (n <= 0 || (size_t) n >= SIZE_MAX / KW_WORD_BYTES ||
        key == NULL || input == NULL || output == NULL) {
        return -1;
    }
    size_t blocks = (size_t) n;
    size_t bytes = blocks * KW_WORD_BYTES;
    const int encrypt = mode == MBEDTLS_AES_ENCRYPT;
    mbedtls_aes_context ctx;
    mbedtls_aes_init(&ctx);
    int status = encrypt ? mbedtls_aes_setkey_enc(&ctx, key, 128) :
                           mbedtls_aes_setkey_dec(&ctx, key, 128);
    if (status != 0) {
        mbedtls_aes_free(&ctx);
        return status;
    }

    unsigned char block[AES_BLOCK_BYTES];
    unsigned char *data = output;
    if (encrypt) {
        data += KW_WORD_BYTES;
        memmove(data, input, bytes);
        memset(block, 0xa6, KW_WORD_BYTES);
    } else {
        memcpy(block, input, KW_WORD_BYTES);
        memmove(data, input + KW_WORD_BYTES, bytes);
    }

    size_t count = KW_ROUNDS * blocks;
    size_t index = encrypt ? 0 : blocks - 1;
    for (size_t step = 0; step < count; ++step) {
        size_t counter = step + 1;
        if (!encrypt) {
            counter = count - step;
            xor_counter(block, counter);
        }
        unsigned char *word = data + index * KW_WORD_BYTES;
        memcpy(block + KW_WORD_BYTES, word, KW_WORD_BYTES);
        status = mbedtls_aes_crypt_ecb(&ctx, mode, block, block);
        if (status != 0) {
            break;
        }
        if (encrypt) {
            xor_counter(block, counter);
            if (++index == blocks) {
                index = 0;
            }
        } else {
            index = index == 0 ? blocks - 1 : index - 1;
        }
        memcpy(word, block + KW_WORD_BYTES, KW_WORD_BYTES);
    }

    if (status == 0 && !encrypt) {
        unsigned int diff = 0;
        for (size_t i = 0; i < KW_WORD_BYTES; ++i) {
            diff |= block[i] ^ 0xa6u;
        }
        if (diff != 0) {
            status = -1;
        }
    }
    if (status != 0) {
        mbedtls_platform_zeroize(output, bytes + (encrypt ? KW_WORD_BYTES : 0));
    } else if (encrypt) {
        memcpy(output, block, KW_WORD_BYTES);
    }
    mbedtls_platform_zeroize(block, sizeof(block));
    mbedtls_aes_free(&ctx);
    return status;
}

int aes_wrap(const unsigned char *key, int n, const unsigned char *plain,
             unsigned char *cipher)
{
    return aes_key_wrap(key, n, plain, cipher, MBEDTLS_AES_ENCRYPT);
}

int aes_unwrap(const unsigned char *key, int n, const unsigned char *cipher,
               unsigned char *plain)
{
    return aes_key_wrap(key, n, cipher, plain, MBEDTLS_AES_DECRYPT);
}

static void cmac_double(unsigned char block[AES_BLOCK_BYTES])
{
    unsigned int carry = block[0] >> 7;
    for (size_t i = 0; i < AES_BLOCK_BYTES - 1; ++i) {
        block[i] = (unsigned char) ((block[i] << 1) | (block[i + 1] >> 7));
    }
    block[AES_BLOCK_BYTES - 1] =
        (unsigned char) ((block[AES_BLOCK_BYTES - 1] << 1) ^ ((0u - carry) & 0x87u));
}

int bl808_wifi_cmac_start(bl808_wifi_cmac_context *ctx, const unsigned char *key,
                          unsigned int key_bits)
{
    mbedtls_aes_init(&ctx->aes);
    memset(ctx->state, 0, sizeof(ctx->state));
    ctx->used = 0;
    return mbedtls_aes_setkey_enc(&ctx->aes, key, key_bits);
}

int bl808_wifi_cmac_update(bl808_wifi_cmac_context *ctx, const unsigned char *data, size_t len)
{
    if (data == NULL && len != 0) {
        return -1;
    }
    for (size_t i = 0; i < len; ++i) {
        /* A full block is final until there is another input byte. */
        if (ctx->used == AES_BLOCK_BYTES) {
            int status = mbedtls_aes_crypt_ecb(&ctx->aes, MBEDTLS_AES_ENCRYPT,
                                              ctx->state, ctx->state);
            if (status != 0) {
                return status;
            }
            ctx->used = 0;
        }
        ctx->state[ctx->used++] ^= data[i];
    }
    return 0;
}

int bl808_wifi_cmac_finish(bl808_wifi_cmac_context *ctx, unsigned char tag[AES_BLOCK_BYTES])
{
    unsigned char subkey[AES_BLOCK_BYTES] = { 0 };
    int status = mbedtls_aes_crypt_ecb(&ctx->aes, MBEDTLS_AES_ENCRYPT, subkey, subkey);
    if (status == 0) {
        cmac_double(subkey);
        if (ctx->used != AES_BLOCK_BYTES) {
            ctx->state[ctx->used] ^= 0x80;
            cmac_double(subkey);
        }
        for (size_t i = 0; i < AES_BLOCK_BYTES; ++i) {
            ctx->state[i] ^= subkey[i];
        }
        status = mbedtls_aes_crypt_ecb(&ctx->aes, MBEDTLS_AES_ENCRYPT, ctx->state, ctx->state);
        if (status == 0) {
            memcpy(tag, ctx->state, AES_BLOCK_BYTES);
        }
    }
    mbedtls_platform_zeroize(subkey, sizeof(subkey));
    return status;
}

void bl808_wifi_cmac_free(bl808_wifi_cmac_context *ctx)
{
    mbedtls_platform_zeroize(ctx, sizeof(*ctx));
}

int omac1_aes_vector(const unsigned char *key, size_t key_len,
                     size_t num_elem, const unsigned char *data[],
                     const size_t *len, unsigned char *mac)
{
    if (key == NULL || mac == NULL || (num_elem != 0 && (data == NULL || len == NULL)) ||
        (key_len != 16 && key_len != 24 && key_len != 32)) {
        return -1;
    }
    bl808_wifi_cmac_context ctx;
    int status = bl808_wifi_cmac_start(&ctx, key, (unsigned int) key_len * 8);
    for (size_t i = 0; status == 0 && i < num_elem; ++i) {
        status = bl808_wifi_cmac_update(&ctx, data[i], len[i]);
    }
    if (status == 0) {
        status = bl808_wifi_cmac_finish(&ctx, mac);
    }
    bl808_wifi_cmac_free(&ctx);
    return status;
}

int omac1_aes_128_vector(const unsigned char *key, size_t num_elem,
                         const unsigned char *data[], const size_t *len,
                         unsigned char *mac)
{
    return omac1_aes_vector(key, 16, num_elem, data, len, mac);
}

int omac1_aes_128(const unsigned char *key, const unsigned char *data,
                  size_t len, unsigned char *mac)
{
    return omac1_aes_128_vector(key, 1, &data, &len, mac);
}

int omac1_aes_256(const unsigned char *key, const unsigned char *data,
                  size_t len, unsigned char *mac)
{
    return omac1_aes_vector(key, 32, 1, &data, &len, mac);
}

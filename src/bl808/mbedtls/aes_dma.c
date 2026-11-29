/* SEC_ENG expands the raw key for either direction. Mbed TLS owns modes
 * of operation and the lifetime of the key in mbedtls_aes_context. */
#include <string.h>
#include <mbedtls/aes.h>
#include <mbedtls/platform_util.h>

_Static_assert(sizeof(((mbedtls_aes_context *) 0)->MBEDTLS_PRIVATE(buf)) == 32,
               "SEC_ENG AES context holds the raw key");

int mbedtls_aes_setkey_enc(mbedtls_aes_context *ctx, const unsigned char *key,
                           unsigned int keybits)
{
    if (keybits != 128 && keybits != 192 && keybits != 256) {
        return MBEDTLS_ERR_AES_INVALID_KEY_LENGTH;
    }
    if (ctx == NULL || key == NULL) {
        return MBEDTLS_ERR_AES_BAD_INPUT_DATA;
    }
    unsigned char *stored = (unsigned char *) ctx->MBEDTLS_PRIVATE(buf);
    size_t bytes = keybits / 8;
    memmove(stored, key, bytes);
    mbedtls_platform_zeroize(stored + bytes, sizeof(ctx->MBEDTLS_PRIVATE(buf)) - bytes);
    ctx->MBEDTLS_PRIVATE(rk_offset) = 0;
    ctx->MBEDTLS_PRIVATE(nr) = (int) (keybits / 32) + 6;
    return 0;
}

int mbedtls_aes_setkey_dec(mbedtls_aes_context *ctx, const unsigned char *key,
                           unsigned int keybits)
{
    return mbedtls_aes_setkey_enc(ctx, key, keybits);
}

extern int bl808_mbedtls_aes_encrypt(mbedtls_aes_context *ctx,
                                     const unsigned char *input, unsigned char *output);
extern int bl808_mbedtls_aes_decrypt(mbedtls_aes_context *ctx,
                                     const unsigned char *input, unsigned char *output);

int mbedtls_internal_aes_encrypt(mbedtls_aes_context *ctx,
                                 const unsigned char input[16], unsigned char output[16])
{
    return bl808_mbedtls_aes_encrypt(ctx, input, output);
}

int mbedtls_internal_aes_decrypt(mbedtls_aes_context *ctx,
                                 const unsigned char input[16], unsigned char output[16])
{
    return bl808_mbedtls_aes_decrypt(ctx, input, output);
}

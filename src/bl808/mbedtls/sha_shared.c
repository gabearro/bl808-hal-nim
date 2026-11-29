/* Keep Mbed TLS's const input ABI at the Nim driver boundary. */
#if defined(BL808_MBEDTLS_HW_MD5)
#include <mbedtls/md5.h>

extern int bl808_mbedtls_md5_process(mbedtls_md5_context *ctx,
                                   const unsigned char *data);

int mbedtls_internal_md5_process(mbedtls_md5_context *ctx,
                                const unsigned char data[64])
{
    return bl808_mbedtls_md5_process(ctx, data);
}
#endif

#if defined(MBEDTLS_SHA1_PROCESS_ALT)
#include <mbedtls/sha1.h>

extern int bl808_mbedtls_sha1_process(mbedtls_sha1_context *ctx,
                                    const unsigned char *data);

int mbedtls_internal_sha1_process(mbedtls_sha1_context *ctx,
                                 const unsigned char data[64])
{
    return bl808_mbedtls_sha1_process(ctx, data);
}
#endif

#if defined(BL808_MBEDTLS_HW_SHA256)
#include <mbedtls/sha256.h>

extern int bl808_mbedtls_sha256_process(mbedtls_sha256_context *ctx,
                                      const unsigned char *data);

int mbedtls_internal_sha256_process(mbedtls_sha256_context *ctx,
                                   const unsigned char data[64])
{
    return bl808_mbedtls_sha256_process(ctx, data);
}
#endif

#if defined(BL808_MBEDTLS_HW_SHA512)
#include <mbedtls/sha512.h>

extern int bl808_mbedtls_sha512_process(mbedtls_sha512_context *ctx,
                                      const unsigned char *data);

int mbedtls_internal_sha512_process(mbedtls_sha512_context *ctx,
                                   const unsigned char data[128])
{
    return bl808_mbedtls_sha512_process(ctx, data);
}
#endif

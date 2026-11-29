/* Keep the public Mbed TLS block entry point on the hardware provider. */
#define BL808_SHA1_FUNC bl808_software_sha1_process
#include "mbedtls_sha1_block.c"

#ifdef BL808_WIFI_MBEDTLS_HOT_OCRAM
__attribute__((section(".ramfunc.mbedtls.block")))
#endif
int mbedtls_internal_sha1_process(mbedtls_sha1_context *ctx,
                                  const unsigned char data[64]);

extern int bl808_mbedtls_sha1_process(mbedtls_sha1_context *ctx,
                                    const unsigned char *data);

int mbedtls_internal_sha1_process(mbedtls_sha1_context *ctx,
                                  const unsigned char data[64])
{
    return bl808_mbedtls_sha1_process(ctx, data);
}

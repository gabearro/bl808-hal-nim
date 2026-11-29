#ifndef BL808_WIFI_WPA_CMAC_H
#define BL808_WIFI_WPA_CMAC_H

#include <mbedtls/aes.h>

typedef struct {
    mbedtls_aes_context aes;
    unsigned char state[16];
    size_t used;
} bl808_wifi_cmac_context;

int bl808_wifi_cmac_start(bl808_wifi_cmac_context *ctx, const unsigned char *key,
                          unsigned int key_bits);
int bl808_wifi_cmac_update(bl808_wifi_cmac_context *ctx, const unsigned char *data, size_t len);
int bl808_wifi_cmac_finish(bl808_wifi_cmac_context *ctx, unsigned char tag[16]);
void bl808_wifi_cmac_free(bl808_wifi_cmac_context *ctx);

#endif

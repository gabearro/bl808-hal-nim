/* The SDK enums and byte pointers belong at the C boundary. Keep the Nim
 * implementation's integer and untyped buffer parameters behind it. */
#include "supplicant_api.h"

extern int bl808_nim_wifi_set_appie(uint8_t, int, void *, uint16_t, bool);
extern int bl808_nim_wifi_unset_appie(uint8_t, int);
extern int bl808_nim_wifi_set_ap_key(uint8_t, uint8_t, uint32_t, int32_t,
                                     void *, size_t, bool);
extern int bl808_nim_wifi_set_sta_key(uint8_t, uint8_t, uint32_t, int32_t,
                                      int32_t, void *, size_t, void *, size_t, bool);

int bl_wifi_set_appie_internal(uint8_t vif, wifi_appie_t type, uint8_t *ie,
                               uint16_t len, bool sta)
{
    return bl808_nim_wifi_set_appie(vif, (int) type, ie, len, sta);
}

int bl_wifi_unset_appie_internal(uint8_t vif, wifi_appie_t type)
{
    return bl808_nim_wifi_unset_appie(vif, (int) type);
}

int bl_wifi_set_ap_key_internal(uint8_t vif, uint8_t sta, wpa_alg_t alg,
                                int index, uint8_t *key, size_t len, bool pairwise)
{
    return bl808_nim_wifi_set_ap_key(vif, sta, (uint32_t) alg, index, key, len, pairwise);
}

int bl_wifi_set_sta_key_internal(uint8_t vif, uint8_t sta, wpa_alg_t alg,
                                 int index, int set_tx, uint8_t *seq, size_t seq_len,
                                 uint8_t *key, size_t len, bool pairwise)
{
    return bl808_nim_wifi_set_sta_key(vif, sta, (uint32_t) alg, index, set_tx,
                                     seq, seq_len, key, len, pairwise);
}

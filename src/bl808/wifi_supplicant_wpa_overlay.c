/*
 * BL808 vendor supplicant overlay.
 *
 * Keep the vendor wpa.c translation unit intact, but replace wpa_set_bss with
 * the PMF-capable behavior the WiFi manager requests for default connects.
 * The SDK implementation only sets pmf_cfg when PMF is required; WPA3
 * transition APs also need WPA2 clients to advertise MFPC.
 */
#define wpa_set_bss bl808_vendor_wpa_set_bss
#define aes_unwrap bl808_wpa_aes_unwrap_bounded
#include "../../build/bl_iot_sdk_b773b3f/components/security/wpa_supplicant/src/rsn_supp/wpa.c"
#undef aes_unwrap
#undef wpa_set_bss

#ifndef BL808_WPA_STORAGE_PRESENT
#error "Apply tools/bl808_wifi_wpa_storage.patch to the pinned BL808 SDK"
#endif
#ifndef BL808_WPA_KEY_RESULT_PRESENT
#error "Apply tools/bl808_wifi_wpa_key_result.patch to the pinned BL808 SDK"
#endif
#if defined(BL808_MBEDTLS_DMA_AES) && !defined(BL808_WPA_AES_RESULT_PRESENT)
#error "Apply tools/bl808_wifi_wpa_aes_result.patch to the pinned BL808 SDK"
#endif

uint32_t bl808_wpa_current_state(void)
{
    return (uint32_t)gWpaSm.wpa_state;
}

extern void wpa_sta_connect(wifi_connect_parm_t *parm);

void bl808_wpa_wipe(u8 *buf, size_t len)
{
    volatile u8 *dst = buf;
    while (len-- != 0)
        *dst++ = 0;
}

int bl808_wpa_derive_pmk(const struct wifi_ssid *ssid, const char *passphrase,
                         size_t capacity, size_t min_len, u8 pmk[PMK_LEN])
{
    size_t len = 0;
    if ((size_t)ssid->len > sizeof ssid->ssid)
        return -1;
    while (len < capacity && passphrase[len] != '\0')
        len++;
    if (len == capacity || len < min_len || len > 64)
        return -1;
    if (len == 64)
        return hexstr2bin(passphrase, pmk, PMK_LEN);
    return pbkdf2_sha1(passphrase, (const char *)ssid->ssid, ssid->len,
                       4096, pmk, PMK_LEN);
}

int bl808_wpa_sta_connect_result(void *callback, void *params)
{
    void (*start)(wifi_connect_parm_t *) = callback;
    wifi_connect_parm_t *parm = params;
    struct wpa_sm *sm = &gWpaSm;

    if (start == NULL || parm == NULL)
        return -1;
    if (start != wpa_sta_connect) {
        start(parm);
        return 0;
    }

    /* The SDK's void callback ignores this result. Keep the same inputs and
     * Mbed TLS call, but publish join state only after key setup succeeds. */
    if (sm->key_mgmt != WPA_KEY_MGMT_SAE &&
        sm->key_mgmt != WPA_KEY_MGMT_IEEE8021X) {
        u8 pmk[PMK_LEN];
        int rc = bl808_wpa_derive_pmk(&parm->ssid, parm->passphrase,
                                      sizeof parm->passphrase, 0, pmk);
        if (rc == 0) {
            memcpy(sm->pmk, pmk, sizeof pmk);
            sm->pmk_len = sizeof pmk;
        } else {
            bl808_wpa_wipe(sm->pmk, sizeof sm->pmk);
            sm->pmk_len = 0;
        }
        bl808_wpa_wipe(pmk, sizeof pmk);
        if (rc != 0)
            return rc;
    }

    sm->vif_idx = parm->vif_idx;
    sm->sta_idx = parm->sta_idx;
    wpa_sm_set_state(WPA_AUTHENTICATING);
    wpa_set_4way_handshake_timer(parm->quick_conn);
    return 0;
}

extern volatile uint32_t nimfw_dbg_keydata_decrypt_calls;
extern volatile uint32_t nimfw_dbg_keydata_decrypt_len;
extern volatile uint32_t nimfw_dbg_keydata_decrypt_out_len;
extern volatile uint32_t nimfw_dbg_keydata_decrypt_ok;
extern volatile uint32_t nimfw_dbg_keydata_decrypt_fail;

int bl808_wpa_aes_unwrap_bounded(const u8 *kek, int n,
                                    const u8 *cipher, u8 *plain)
{
    enum { MAX_KEY_DATA_BLOCKS = 32 };
    size_t out_len;
    int rc;

    nimfw_dbg_keydata_decrypt_calls++;
    if (n <= 0 || n > MAX_KEY_DATA_BLOCKS) {
        nimfw_dbg_keydata_decrypt_fail++;
        return -1;
    }
    out_len = (size_t)n * 8;
    nimfw_dbg_keydata_decrypt_len = (uint32_t)((n + 1) * 8);
    nimfw_dbg_keydata_decrypt_out_len = (uint32_t)out_len;
    rc = aes_unwrap(kek, n, cipher, plain);
    if (rc != 0) {
        nimfw_dbg_keydata_decrypt_fail++;
        return rc;
    }
    nimfw_dbg_keydata_decrypt_ok++;
    return 0;
}

static u16 bl808_mgmt_group_cipher_to_supp(u8 mgmt_group_cipher)
{
    u16 mapped = cipher_type_map_public_to_supp(mgmt_group_cipher);

    return mapped;
}

int wpa_set_bss(u8 vif_idx, u8 sta_idx, char *macddr, char *bssid,
                u8 pairwise_cipher, u8 group_cipher, bool pmf_required,
                u8 mgmt_group_cipher)
{
    int res = 0;
    struct wpa_sm *sm = &gWpaSm;

    sm->vif_idx = vif_idx;
    sm->sta_idx = sta_idx;

    sm->pairwise_cipher = cipher_type_map_public_to_supp(pairwise_cipher);
    sm->group_cipher = cipher_type_map_public_to_supp(group_cipher);
    sm->rx_replay_counter_set = false;
    memset(sm->rx_replay_counter, 0, WPA_REPLAY_COUNTER_LEN);
#ifdef CONFIG_SUPPLICANT_REKEY_WHEN_TIMEDOUT
    sm->wpa_ptk_rekey = 0;
#endif
    sm->renew_snonce = true;
    memcpy(sm->own_addr, macddr, ETH_ALEN);
    memcpy(sm->bssid, bssid, ETH_ALEN);
    sm->ap_notify_completed_rsne = bl_wifi_sta_is_ap_notify_completed_rsne_internal();

    if (sm->key_mgmt == WPA_KEY_MGMT_SAE ||
        is_wpa2_enterprise_connection()) {
        if (!bl_wifi_skip_supp_pmkcaching()) {
#ifdef CONFIG_PMKSA_CACHE
            pmksa_cache_set_current(sm, NULL, (const u8 *)bssid, 0, 0);
#endif
            wpa_sm_set_pmk_from_pmksa(sm);
        } else {
#ifdef CONFIG_PMKSA_CACHE
            struct rsn_pmksa_cache_entry *entry = NULL;

            if (sm->pmksa) {
                entry = pmksa_cache_get(sm->pmksa, (const u8 *)bssid, NULL, NULL);
            }
            if (entry) {
                pmksa_cache_flush(sm->pmksa, NULL, entry->pmk, entry->pmk_len);
            }
#endif
        }
    }

#ifdef CONFIG_IEEE80211W
    u16 mapped_mgmt_group_cipher =
        bl808_mgmt_group_cipher_to_supp(mgmt_group_cipher);
    if (pmf_required && mapped_mgmt_group_cipher == WPA_CIPHER_NONE) {
        mapped_mgmt_group_cipher = WPA_CIPHER_AES_128_CMAC;
    }

    if (pmf_required ||
        mapped_mgmt_group_cipher == WPA_CIPHER_AES_128_CMAC) {
        sm->pmf_cfg.capable = true;
        sm->pmf_cfg.required = pmf_required;
        sm->mgmt_group_cipher = mapped_mgmt_group_cipher;
    } else {
        memset(&sm->pmf_cfg, 0, sizeof(sm->pmf_cfg));
        sm->mgmt_group_cipher = WPA_CIPHER_NONE;
    }
#ifdef BL808_WIFI_VERBOSE_CONNECT
    printf("[WPA] bss pmf required=%u mgmt=%u mapped=0x%X capable=%u\r\n",
           pmf_required ? 1 : 0, mgmt_group_cipher,
           (unsigned int)sm->mgmt_group_cipher,
           sm->pmf_cfg.capable ? 1 : 0);
#endif
#endif

    sm->assoc_wpa_ie_len = sizeof(sm->assoc_wpa_ie);
    res = wpa_gen_wpa_ie(sm, sm->assoc_wpa_ie, sm->assoc_wpa_ie_len);
    if (res < 0)
        return -1;
#ifdef BL808_MBEDTLS_SAE
    extern bool bl808_sae_uses_h2e(void);
    if (sm->key_mgmt == WPA_KEY_MGMT_SAE && bl808_sae_uses_h2e()) {
        static const u8 rsnxe[] = { 244, 1, 0x20 };
        /* BIP-CMAC-128 is the default RSNE group management cipher. */
        if (sizeof(sm->assoc_wpa_ie) - (size_t)res < sizeof(rsnxe)) {
            static const u8 bip_cmac[] = { 0x00, 0x0f, 0xac, 0x06 };
            if (res < 6 || sm->assoc_wpa_ie[0] != 48 ||
                sm->assoc_wpa_ie[1] + 2 != res ||
                os_memcmp(sm->assoc_wpa_ie + res - sizeof(bip_cmac),
                          bip_cmac, sizeof(bip_cmac)))
                return -1;
            res -= sizeof(bip_cmac);
            sm->assoc_wpa_ie[1] -= sizeof(bip_cmac);
        }
        os_memcpy(sm->assoc_wpa_ie + res, rsnxe, sizeof(rsnxe));
        res += sizeof(rsnxe);
    }
#endif
    sm->assoc_wpa_ie_len = res;
    wpa_config_assoc_ie(sm->vif_idx, sm->proto, sm->assoc_wpa_ie,
                        sm->assoc_wpa_ie_len);
    return 0;
}

/* Station-only callback table for the pinned WPA supplicant. Include its
 * implementation once so its file-local station disconnect callback remains
 * the same function used by the general AP/STA build. The original callback
 * table and AP handlers have no references from this build and LTO removes
 * them. This is an ABI adapter; WPA handshake code remains in the SDK source.
 */
#include <bl_supplicant/bl_wpa_main.c>

static const struct wpa_funcs station_wpa_cb = {
    .wpa_sta_init              = wpa_attach,
    .wpa_sta_deinit            = wpa_deattach,
    .wpa_sta_rx_eapol          = wpa_sm_rx_eapol,
    .wpa_sta_config            = wpa_sta_config,
    .wpa_sta_connect           = wpa_sta_connect,
    .wpa_sta_disconnected_cb   = wpa_sta_disconnected_cb,
    .wpa_parse_wpa_ie          = wpa_parse_wpa_ie_wrapper,
    .wpa_reg_diag_tlv_cb       = wpa_reg_diag_tlv_cb,
#ifdef CONFIG_WPA3_SAE
    .wpa3_build_sae_msg        = wpa3_build_sae_msg,
    .wpa3_parse_sae_msg        = wpa3_parse_sae_msg,
    .wpa3_clear_sae            = bl_wpa3_free_sae_data,
#endif
};

int bl808_station_supplicant_init(void)
{
    bl_wifi_register_wpa_cb_internal(&station_wpa_cb);
#if CONFIG_WPA_WAPI_PSK
    return esp_wifi_internal_wapi_init();
#else
    return 0;
#endif
}

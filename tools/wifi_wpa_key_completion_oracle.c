/* Host substitutes for the driver, timers, and crypto. The WPA state machine
 * and SDK callback are linked unchanged. */
#include <bl_supplicant/bl_wifi_driver.h>
#include "utils/includes.h"
#include "utils/common.h"
#include "rsn_supp/wpa.h"
#include "rsn_supp/wpa_i.h"
#include "common/wpa_common.h"
#include "crypto/sha1.h"
#include "supplicant_api.h"
#include "ap/hostapd.h"
#include "ap/wpa_auth.h"
#include "ap/wpa_auth_i.h"
#include "bl_supplicant/bl_hostap.h"

extern struct wpa_sm gWpaSm;
/* The SDK declares the callback type in its table, not the symbol itself. */
extern __typeof__(*(((struct wpa_funcs *)0)->wpa_sta_connect)) wpa_sta_connect;
extern int bl808_wpa_sta_connect_result(void *callback, void *params);
extern int wpa_supplicant_verify_eapol_key_mic(struct wpa_sm *, struct wpa_eapol_key *,
                                              u16, const u8 *, size_t);
extern int wpa_supplicant_decrypt_key_data(struct wpa_sm *, struct wpa_eapol_key *, u16);

volatile uint32_t nimfw_dbg_eapol_tx_cb, nimfw_dbg_send_4of4_cb;
volatile uint32_t nimfw_dbg_install_ptk, nimfw_dbg_wpa_ptk_installed, nimfw_dbg_wpa_deauth;
volatile uint32_t nimfw_dbg_keydata_decrypt_calls, nimfw_dbg_keydata_decrypt_len;
volatile uint32_t nimfw_dbg_keydata_decrypt_out_len, nimfw_dbg_keydata_decrypt_ok;
volatile uint32_t nimfw_dbg_keydata_decrypt_fail;

enum key_fault { NO_FAULT, REJECT_PTK, REJECT_GTK };
static enum key_fault fault;
static unsigned ptk_writes, gtk_writes, successes, failures, disarms;
static unsigned arms, pbkdf2_calls, custom_calls;
static bool reject_pbkdf2, published_during_pbkdf2;
static int mic_status;
static const uint8_t sta_index = 2;
static const uint8_t vif_index = 0;
static const uint8_t old_sta_index = 3;
static const uint8_t old_vif_index = 1;
static const char test_ssid[] = "host-test-ssid";
static const char test_phrase[] = "host-test-phrase";
static const uint8_t derived_byte = 0x3c;
static wifi_connect_parm_t connect_params;
static unsigned allocation_attempts, fail_allocation, live_allocations, ap_ie_sets, ap_ie_clears;
static unsigned unwrap_calls;
static bool reject_unwrap;
static uint8_t ap_ie[] = { 0x30, 2, 1, 0 };

void *wpa_supplicant_zalloc(size_t count, size_t size)
{
    if (++allocation_attempts == fail_allocation)
        return NULL;
    void *allocation = calloc(count, size);
    if (allocation == NULL)
        abort();
    live_allocations++;
    return allocation;
}

void wpa_supplicant_free(void *allocation)
{
    if (allocation != NULL) {
        if (live_allocations == 0)
            abort();
        live_allocations--;
        free(allocation);
    }
}

struct wpa_authenticator *wpa_init(uint8_t vif, const u8 *addr,
                                  struct wpa_auth_config *config,
                                  struct wpa_auth_callbacks *callbacks)
{
    if (vif != old_vif_index || callbacks != NULL || config->wpa != WPA_PROTO_RSN ||
        config->wpa_key_mgmt != WPA_KEY_MGMT_PSK || config->wpa_group != WPA_CIPHER_CCMP)
        abort();
    struct wpa_authenticator *auth = wpa_supplicant_zalloc(1, sizeof *auth);
    if (auth == NULL)
        return NULL;
    auth->group = wpa_supplicant_zalloc(1, sizeof *auth->group);
    if (auth->group == NULL) {
        wpa_supplicant_free(auth);
        return NULL;
    }
    auth->wpa_ie = ap_ie;
    auth->wpa_ie_len = sizeof ap_ie;
    return auth;
}

int bl_wifi_set_appie_internal(uint8_t vif, wifi_appie_t kind, uint8_t *ie,
                              uint16_t len, bool sta)
{
    if (vif != old_vif_index || kind != WIFI_APPIE_WPA_RSN ||
        ie != ap_ie || len != sizeof ap_ie || sta)
        abort();
    ap_ie_sets++;
    return 0;
}

int bl_wifi_unset_appie_internal(uint8_t vif, wifi_appie_t kind)
{
    if (vif != old_vif_index || kind != WIFI_APPIE_WPA_RSN)
        abort();
    ap_ie_clears++;
    return 0;
}

int aes_unwrap(const u8 *kek, int n, const u8 *cipher, u8 *plain)
{
    if (cipher != plain || n != 2)
        abort();
    unwrap_calls++;
    memset(plain, reject_unwrap ? 0 : derived_byte, (size_t)n * 8);
    return reject_unwrap ? -0x0070 : 0;
}

int rc4_skip(const u8 *key, size_t keylen, size_t skip, u8 *data, size_t len)
{
    abort(); /* These tests select AES key data. */
}

bool bl_wifi_sta_is_running_internal(void)
{
    return true;
}

int bl_wifi_set_sta_key_internal(uint8_t vif, uint8_t sta, wpa_alg_t alg,
                                int index, int tx, uint8_t *seq, size_t seq_len,
                                uint8_t *key, size_t len, bool pairwise)
{
    if (vif != vif_index || sta != sta_index || len != 16)
        abort();
    if (pairwise)
        ptk_writes++;
    else
        gtk_writes++;
    return fault == (pairwise ? REJECT_PTK : REJECT_GTK) ? -1 : 0;
}

bool bl_wifi_auth_done_internal(uint8_t sta, uint16_t reason)
{
    if (sta != sta_index)
        abort();
    successes += reason == 0;
    failures += reason != 0;
    return true;
}

int bl_wifi_get_sta_gtk(uint8_t vif, uint8_t *buf, uint8_t *len)
{
    return -1;
}

void bl_wifi_timer_disarm(bl_wifi_timer_t *timer)
{
    if (timer != &gWpaSm.fourway_hs_timer)
        abort();
    disarms++;
}

void bl_wifi_timer_setfn(bl_wifi_timer_t *timer, bl_wifi_timer_func_t *fn, void *arg)
{
    if (timer != &gWpaSm.fourway_hs_timer || fn == NULL)
        abort();
}

void bl_wifi_timer_arm(bl_wifi_timer_t *timer, uint32_t time_ms, bool repeat)
{
    if (timer != &gWpaSm.fourway_hs_timer || time_ms == 0 || repeat)
        abort();
    arms++;
}

int pbkdf2_sha1(const char *passphrase, const char *ssid, size_t ssid_len,
                int iterations, u8 *buf, size_t buflen)
{
    if (strcmp(passphrase, test_phrase) != 0 || ssid_len != sizeof test_ssid - 1
        || memcmp(ssid, test_ssid, ssid_len) != 0 || iterations != 4096
        || buflen != PMK_LEN)
        abort();
    pbkdf2_calls++;
    published_during_pbkdf2 |= gWpaSm.vif_idx != old_vif_index
        || gWpaSm.sta_idx != old_sta_index || gWpaSm.wpa_state != WPA_DISCONNECTED;
    /* A failing implementation can still overwrite part of its output. */
    memset(buf, derived_byte, reject_pbkdf2 ? 7 : buflen);
    return reject_pbkdf2 ? -1 : 0;
}

int wpa_eapol_key_mic(const u8 *key, int ver, const u8 *buf, size_t len, u8 *mic)
{
    memset(mic, 0, 16);
    return mic_status;
}

static void custom_connect(wifi_connect_parm_t *params)
{
    if (params != &connect_params)
        abort();
    custom_calls++;
}

static bool pmk_is_filled(uint8_t byte)
{
    for (size_t i = 0; i < sizeof gWpaSm.pmk; i++) {
        if (gWpaSm.pmk[i] != byte)
            return false;
    }
    return true;
}

static bool run_connect_cases(void)
{
    struct wpa_sm *sm = &gWpaSm;
    memset(sm, 0, sizeof *sm);
    sm->vif_idx = old_vif_index;
    sm->sta_idx = old_sta_index;
    sm->wpa_state = WPA_DISCONNECTED;
    sm->key_mgmt = WPA_KEY_MGMT_PSK;
    sm->pmk_len = PMK_LEN;
    memset(sm->pmk, 0xa5, sizeof sm->pmk);

    connect_params.vif_idx = vif_index;
    connect_params.sta_idx = sta_index;
    connect_params.proto = SEC_PROTO_WPA2;
    connect_params.key_mgmt = WPA_KEY_MGMT_PSK;
    connect_params.ssid.len = sizeof test_ssid - 1;
    memcpy(connect_params.ssid.ssid, test_ssid, connect_params.ssid.len);
    memcpy(connect_params.passphrase, test_phrase, sizeof test_phrase);

    reject_pbkdf2 = true;
    int rc = bl808_wpa_sta_connect_result((void *)wpa_sta_connect, &connect_params);
    bool cleared = sm->pmk_len == 0 && pmk_is_filled(0);
    bool unpublished = !published_during_pbkdf2 && sm->vif_idx == old_vif_index
        && sm->sta_idx == old_sta_index && sm->wpa_state == WPA_DISCONNECTED;
    bool rejected = rc != 0 && pbkdf2_calls == 1 && cleared && unpublished && arms == 0;
    printf("%s partial PBKDF2 failure: rc=%d calls=%u PMK cleared=%u unpublished=%u timer-arms=%u\n",
           rejected ? "PASS" : "FAIL", rc, pbkdf2_calls, (unsigned)cleared,
           (unsigned)unpublished, arms);

    reject_pbkdf2 = false;
    rc = bl808_wpa_sta_connect_result((void *)wpa_sta_connect, &connect_params);
    bool derived = sm->pmk_len == PMK_LEN && pmk_is_filled(derived_byte);
    bool published = sm->vif_idx == vif_index && sm->sta_idx == sta_index
        && sm->wpa_state == WPA_AUTHENTICATING;
    bool retried = rc == 0 && pbkdf2_calls == 2 && derived && published && arms == 1;
    printf("%s PBKDF2 retry: rc=%d calls=%u PMK installed=%u authenticating=%u timer-arms=%u\n",
           retried ? "PASS" : "FAIL", rc, pbkdf2_calls, (unsigned)derived,
           (unsigned)published, arms);

    unsigned previous_calls = pbkdf2_calls, previous_arms = arms;
    rc = bl808_wpa_sta_connect_result((void *)custom_connect, &connect_params);
    bool forwarded = rc == 0 && custom_calls == 1 && pbkdf2_calls == previous_calls
        && arms == previous_arms;
    printf("%s custom void callback: rc=%d calls=%u\n",
           forwarded ? "PASS" : "FAIL", rc, custom_calls);

    const char raw_hex[] = "000102030405060708090a0b0c0d0e0f"
                           "101112131415161718191a1b1c1d1e1f";
    memcpy(connect_params.passphrase, raw_hex, sizeof raw_hex);
    rc = bl808_wpa_sta_connect_result((void *)wpa_sta_connect, &connect_params);
    bool raw_matches = sm->pmk_len == PMK_LEN;
    for (size_t i = 0; i < sizeof sm->pmk; i++)
        raw_matches &= sm->pmk[i] == i;
    bool raw = rc == 0 && raw_matches && pbkdf2_calls == previous_calls
        && arms == previous_arms + 1;
    printf("%s raw hex PMK: rc=%d PMK installed=%u PBKDF2 calls=%u timer-arms=%u\n",
           raw ? "PASS" : "FAIL", rc, (unsigned)raw_matches, pbkdf2_calls, arms);

    const int supplied_key_modes[] = { WPA_KEY_MGMT_SAE, WPA_KEY_MGMT_IEEE8021X };
    bool supplied = true;
    for (size_t i = 0; i < sizeof supplied_key_modes / sizeof supplied_key_modes[0]; i++) {
        sm->key_mgmt = supplied_key_modes[i];
        sm->wpa_state = WPA_DISCONNECTED;
        memset(sm->pmk, 0x5a, sizeof sm->pmk);
        sm->pmk_len = PMK_LEN;
        memset(connect_params.passphrase, 0, sizeof connect_params.passphrase);
        previous_arms = arms;
        rc = bl808_wpa_sta_connect_result((void *)wpa_sta_connect, &connect_params);
        supplied &= rc == 0 && sm->pmk_len == PMK_LEN && pmk_is_filled(0x5a)
            && pbkdf2_calls == previous_calls && arms == previous_arms + 1
            && sm->wpa_state == WPA_AUTHENTICATING;
    }
    printf("%s supplied key modes preserve the existing PMK\n", supplied ? "PASS" : "FAIL");

    return rejected && retried && forwarded && raw && supplied;
}

static bool run_case(const char *name, enum key_fault injected_fault)
{
    struct wpa_sm *sm = &gWpaSm;
    memset(sm, 0, sizeof *sm);
    fault = injected_fault;
    ptk_writes = gtk_writes = successes = failures = disarms = 0;
    sm->vif_idx = vif_index;
    sm->sta_idx = sta_index;
    sm->wpa_state = WPA_LAST_HALF_4WAY_HANDSHAKE;
    sm->pairwise_cipher = WPA_CIPHER_CCMP;
    sm->key_install = true;
    sm->key_info = WPA_KEY_INFO_INSTALL | WPA_KEY_INFO_SECURE;
    sm->gd.gtk_len = 16;
    sm->gd.alg = WIFI_WPA_ALG_CCMP;
    sm->gd.keyidx = 1;
    /* Private BL808 SDK flag set after submitting message 4. */
    sm->txcb_flags = 1u << 13;

    eapol_txcb(NULL);
    eapol_txcb(NULL); /* A duplicate completion must not emit a second result. */

    bool completed = sm->wpa_state == WPA_COMPLETED;
    bool success = fault == NO_FAULT;
    bool pass = ptk_writes == 1 && gtk_writes == (unsigned)(fault != REJECT_PTK)
        && completed == success && successes == (unsigned)success
        && failures == (unsigned)!success && disarms == 1;
    printf("%s %s: PTK=%u GTK=%u complete=%u success=%u failure=%u timer-disarms=%u\n",
           pass ? "PASS" : "FAIL", name, ptk_writes, gtk_writes, (unsigned)completed,
           successes, failures, disarms);
    return pass;
}

static bool run_mic_failure(bool temporary_key)
{
    struct wpa_sm *sm = &gWpaSm;
    struct wpa_eapol_key key = {0};
    memset(sm, 0, sizeof *sm);
    memset(key.replay_counter, 0x31, sizeof key.replay_counter);
    sm->tptk_set = temporary_key;
    sm->ptk_set = !temporary_key;
    mic_status = -0x0070;
    /* The failed provider leaves the zero MIC matching the input. Its status
     * must prevent both key promotion and replay-counter publication. */
    const int version = WPA_KEY_INFO_TYPE_AES_128_CMAC;
    int result = wpa_supplicant_verify_eapol_key_mic(sm, &key, version,
                                                    (const u8 *) &key, sizeof key);
    bool rejected = result != 0 && !sm->rx_replay_counter_set
        && sm->tptk_set == temporary_key && sm->ptk_set == !temporary_key;
    mic_status = 0;
    result = wpa_supplicant_verify_eapol_key_mic(sm, &key, version,
                                                 (const u8 *) &key, sizeof key);
    bool recovered = result == 0 && sm->rx_replay_counter_set
        && memcmp(sm->rx_replay_counter, key.replay_counter, sizeof key.replay_counter) == 0
        && sm->ptk_set && !sm->tptk_set;
    printf("%s %s MIC fault and retry\n", rejected && recovered ? "PASS" : "FAIL",
           temporary_key ? "temporary PTK" : "installed PTK");
    return rejected && recovered;
}

static bool bytes_are(const void *p, size_t size, uint8_t expected)
{
    const uint8_t *bytes = p;
    for (size_t i = 0; i < size; ++i) {
        if (bytes[i] != expected)
            return false;
    }
    return true;
}

static bool run_ap_cases(void)
{
    wifi_ap_parm_t parameters = {
        .vif_idx = old_vif_index,
        .ssid = { .len = sizeof test_ssid - 1 },
        .auth_mode = WIFI_AUTH_WPA2_PSK,
        .pairwise_cipher = WIFI_CIPHER_TYPE_CCMP,
    };
    memcpy(parameters.ssid.ssid, test_ssid, sizeof test_ssid - 1);
    bool pass = hostap_init(NULL) == NULL;
    for (unsigned fault_at = 0; fault_at <= 5; ++fault_at) {
        allocation_attempts = ap_ie_sets = ap_ie_clears = 0;
        fail_allocation = fault_at <= 4 ? fault_at : 0;
        reject_pbkdf2 = fault_at == 5;
        memcpy(parameters.passphrase, test_phrase, sizeof test_phrase);
        struct hostapd_data *hostap = hostap_init(&parameters);
        pass &= bytes_are(parameters.passphrase, sizeof parameters.passphrase, 0);
        if (fault_at == 0 && hostap != NULL) {
            const struct hostapd_ssid *ssid = &hostap->conf->ssid;
            pass &= ssid->wpa_passphrase == NULL && ssid->wpa_psk->group == 1 &&
                ssid->wpa_psk->next == NULL && live_allocations == 3 && ap_ie_sets == 1 &&
                bytes_are(ssid->wpa_psk->psk, PMK_LEN, derived_byte);
            pass &= hostap_deinit(hostap) && ap_ie_clears == 1;
        } else {
            pass &= fault_at != 0 && hostap == NULL && ap_ie_sets == 0;
        }
        pass &= live_allocations == 0;
    }
    reject_pbkdf2 = false;
    memcpy(parameters.passphrase,
           "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f", 65);
    unsigned prior_calls = pbkdf2_calls;
    struct hostapd_data *hostap = hostap_init(&parameters);
    pass &= hostap != NULL && pbkdf2_calls == prior_calls;
    if (hostap != NULL) {
        for (unsigned i = 0; i < PMK_LEN; ++i)
            pass &= hostap->conf->ssid.wpa_psk->psk[i] == i;
        pass &= hostap_deinit(hostap) && live_allocations == 0;
    }
    printf("%s AP retains one binary key and cleans up after setup failures\n",
           pass ? "PASS" : "FAIL");
    return pass;
}

static bool run_unwrap_cases(void)
{
    struct wpa_sm *sm = &gWpaSm;
    memset(sm, 0, sizeof *sm);
    sm->ptk_set = true;
    bool pass = true;
    for (unsigned i = 0; i < 2; ++i) {
        struct {
            struct wpa_eapol_key key;
            u8 data[24];
        } frame;
        memset(&frame, 0x5a, sizeof frame);
        reject_unwrap = i != 0;
        WPA_PUT_BE16(frame.key.key_data_length, sizeof frame.data);
        int status = wpa_supplicant_decrypt_key_data(
            sm, &frame.key, WPA_KEY_INFO_TYPE_HMAC_SHA1_AES);
        pass &= (status == 0) == !reject_unwrap &&
            WPA_GET_BE16(frame.key.key_data_length) == (reject_unwrap ? 24 : 16) &&
            bytes_are(frame.data, 16, reject_unwrap ? 0 : derived_byte) &&
            bytes_are(frame.data + 16, 8, 0x5a);
    }
    const unsigned invalid_sizes[] = { 0, 8, 9, 272 };
    for (unsigned i = 0; i < sizeof invalid_sizes / sizeof invalid_sizes[0]; ++i) {
        struct wpa_eapol_key key = { 0 };
        WPA_PUT_BE16(key.key_data_length, invalid_sizes[i]);
        pass &= wpa_supplicant_decrypt_key_data(sm, &key, WPA_KEY_INFO_TYPE_HMAC_SHA1_AES) != 0;
        pass &= WPA_GET_BE16(key.key_data_length) == invalid_sizes[i];
    }
    pass &= unwrap_calls == 2 && nimfw_dbg_keydata_decrypt_ok == 1 &&
        nimfw_dbg_keydata_decrypt_fail == 4;
    printf("%s EAPOL unwrap aliases its input and publishes length only on success\n",
           pass ? "PASS" : "FAIL");
    return pass;
}

int main(void)
{
    bool success = run_case("key writes succeed", NO_FAULT);
    bool ptk = run_case("pairwise key rejected", REJECT_PTK);
    bool gtk = run_case("group key rejected", REJECT_GTK);
    bool connect = run_connect_cases();
    bool tptk_mic = run_mic_failure(true);
    bool ptk_mic = run_mic_failure(false);
    bool ap = run_ap_cases();
    bool unwrap = run_unwrap_cases();
    return success && ptk && gtk && connect && tptk_mic && ptk_mic && ap && unwrap ? 0 : 1;
}

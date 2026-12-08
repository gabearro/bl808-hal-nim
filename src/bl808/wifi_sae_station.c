/* Native station SAE. Reuse the pinned SAE group's validation and key math. */
#include <mbedtls/platform_util.h>
#include <stdbool.h>
#include "../../build/bl_iot_sdk_b773b3f/components/security/wpa_supplicant/src/common/sae.c"

enum {
    SAE_GROUP = 19,
    SAE_STATUS_TOKEN = 76,
    SAE_STATUS_GROUP_UNSUPPORTED = 77,
    SAE_STATUS_H2E = 126,
    SAE_EXT_REJECTED_GROUPS = 92,
    SAE_EXT_TOKEN = 93,
    SAE_P256_COMMIT_LEN = 98,
    SAE_P256_CONFIRM_LEN = 34,
    SAE_MAX_TOKEN_LEN = 256,
    SAE_SYNC_LIMIT = 4,
    SAE_RETRY_COMMIT = 1,
    SAE_REPLY_CONFIRM = 2,
    SAE_REJECT_GROUP = 3,
    SAE_IGNORE = -8
};

static struct sae_data exchange;
static u8 peer[ETH_ALEN], local[ETH_ALEN];
static u8 ssid[32], token[SAE_MAX_TOKEN_LEN];
static u8 message[SAE_P256_COMMIT_LEN + SAE_MAX_TOKEN_LEN + 3];
static size_t ssid_len, token_len;
static unsigned int token_requests;
static bool h2e;
static int groups[] = { SAE_GROUP, 0 };

extern volatile uint32_t nimfw_dbg_sae_build, nimfw_dbg_sae_parse;
extern void wpa_set_pmk(u8 *pmk, const u8 *pmkid, bool cache_pmksa);
extern struct crypto_ec_point *bl808_sae_p256_h2e(
    struct crypto_ec *ec, const u8 *ssid, size_t ssid_len,
    const u8 *password, size_t password_len, const u8 *local, const u8 *peer);

void bl_wpa3_free_sae_data(void)
{
    sae_clear_data(&exchange);
    token_len = 0;
    token_requests = 0;
}

void bl808_sae_start(const u8 *name, size_t len, bool use_h2e)
{
    bl_wpa3_free_sae_data();
    ssid_len = len <= sizeof(ssid) ? len : 0;
    if (ssid_len)
        os_memcpy(ssid, name, ssid_len);
    h2e = use_h2e && ssid_len != 0;
}

bool bl808_sae_uses_h2e(void)
{
    return h2e;
}

static int prepare_commit(const u8 *bssid, const u8 *mac, const u8 *password)
{
    if (!password || sae_set_group(&exchange, SAE_GROUP))
        return -1;
    size_t len = os_strlen((const char *)password);
    int ret;
    if (h2e) {
        exchange.tmp->pwe_ecc = bl808_sae_p256_h2e(
            exchange.tmp->ec, ssid, ssid_len, password, len, mac, bssid);
        ret = exchange.tmp->pwe_ecc ? sae_derive_commit(&exchange) : -1;
    } else {
        ret = sae_prepare_commit(mac, bssid, password, len, NULL, &exchange);
    }
    if (ret) {
        bl_wpa3_free_sae_data();
        return -1;
    }
    os_memcpy(peer, bssid, ETH_ALEN);
    os_memcpy(local, mac, ETH_ALEN);
    exchange.state = SAE_COMMITTED;
    return 0;
}

u8 *wpa3_build_sae_msg(u8 *bssid, u8 *mac, u8 *password, u32 type,
                      size_t *out_len)
{
    nimfw_dbg_sae_build++;
    struct wpabuf out = { 0 };
    wpabuf_set(&out, message, sizeof(message));
    out.used = 0;

    if (exchange.state != SAE_NOTHING &&
        (os_memcmp(peer, bssid, ETH_ALEN) || os_memcmp(local, mac, ETH_ALEN)))
        return NULL;
    if (type == SAE_MSG_COMMIT) {
        if (exchange.state == SAE_NOTHING && prepare_commit(bssid, mac, password))
            return NULL;
        if (exchange.state != SAE_COMMITTED)
            return NULL;
        struct wpabuf legacy_token = { 0 };
        wpabuf_set(&legacy_token, token, token_len);
        if (sae_write_commit(&exchange, &out, token_len && !h2e ? &legacy_token : NULL,
                             NULL))
            return NULL;
        if (h2e && token_len) {
            wpabuf_put_u8(&out, 255);
            wpabuf_put_u8(&out, token_len + 1);
            wpabuf_put_u8(&out, SAE_EXT_TOKEN);
            wpabuf_put_data(&out, token, token_len);
        }
    } else if (type == SAE_MSG_CONFIRM) {
        if (exchange.state != SAE_CONFIRMED && exchange.state != SAE_ACCEPTED)
            return NULL;
        /* The pinned encoder increments after writing the counter. */
        if (exchange.state == SAE_ACCEPTED)
            exchange.send_confirm = 0xffff;
        else if (exchange.send_confirm == 0)
            exchange.send_confirm = 1;
        if (sae_write_confirm(&exchange, &out))
            return NULL;
    } else {
        return NULL;
    }
    *out_len = wpabuf_len(&out);
    return message;
}

static int accept_token(const u8 *body, size_t len)
{
    if (len <= 2 || WPA_GET_LE16(body) != SAE_GROUP)
        return SAE_IGNORE;
    body += 2;
    len -= 2;
    if (h2e) {
        if (len < 4 || body[0] != 255 || body[1] < 2 ||
            (size_t)body[1] + 2 != len || body[2] != SAE_EXT_TOKEN)
            return SAE_IGNORE;
        body += 3;
        len -= 3;
    }
    if (len > sizeof(token) || token_requests >= SAE_SYNC_LIMIT)
        return SAE_IGNORE;
    os_memcpy(token, body, len);
    token_len = len;
    token_requests++;
    return SAE_RETRY_COMMIT;
}

/* With one supported group, only the peer can contribute rejected groups. */
static int h2e_keys(const u8 *body, size_t len)
{
    const u8 zero[SHA256_MAC_LEN] = { 0 };
    const u8 *salt = zero;
    size_t salt_len = sizeof(zero);
    while (len) {
        if (len < 3 || body[0] != 255 || body[1] < 1 ||
            (size_t)body[1] + 2 > len)
            return -1;
        size_t element_len = body[1] + 2;
        if (body[2] == SAE_EXT_REJECTED_GROUPS) {
            if (salt != zero || element_len < 5 || (element_len - 3) % 2)
                return -1;
            salt = body + 3;
            salt_len = element_len - 3;
            for (size_t i = 0; i < salt_len; i += 2)
                if (WPA_GET_LE16(salt + i) == SAE_GROUP)
                    return -1;
        } else {
            /* Password identifiers and unsolicited token containers are unsupported. */
            return -1;
        }
        len -= element_len;
        body += element_len;
    }
    if (salt == zero)
        return sae_process_commit(&exchange);

    u8 k[32], keyseed[32], context[32], keys[SAE_KCK_LEN + SAE_PMK_LEN];
    struct crypto_bignum *sum = crypto_bignum_init();
    int ret = -1;
    if (sum && sae_derive_k_ecc(&exchange, k) == 0 &&
        hmac_sha256(salt, salt_len, k, sizeof(k), keyseed) == 0 &&
        crypto_bignum_add(exchange.tmp->own_commit_scalar, exchange.peer_commit_scalar, sum) == 0 &&
        crypto_bignum_mod(sum, exchange.tmp->order, sum) == 0 &&
        crypto_bignum_to_bin(sum, context, sizeof(context), sizeof(context)) == sizeof(context) &&
        sha256_prf(keyseed, sizeof(keyseed), "SAE KCK and PMK", context,
                   sizeof(context), keys, sizeof(keys)) == 0) {
        os_memcpy(exchange.tmp->kck, keys, SAE_KCK_LEN);
        os_memcpy(exchange.pmk, keys + SAE_KCK_LEN, SAE_PMK_LEN);
        os_memcpy(exchange.pmkid, context, SAE_PMKID_LEN);
        ret = 0;
    }
    crypto_bignum_deinit(sum, 1);
    mbedtls_platform_zeroize(k, sizeof(k));
    mbedtls_platform_zeroize(keyseed, sizeof(keyseed));
    mbedtls_platform_zeroize(keys, sizeof(keys));
    return ret;
}

enum sae_rx_stage {
    SAE_RX_STATE, SAE_RX_TOKEN, SAE_RX_GROUP, SAE_RX_STATUS,
    SAE_RX_LENGTH, SAE_RX_COMMIT, SAE_RX_KEYS, SAE_RX_COUNTER,
    SAE_RX_CONFIRM, SAE_RX_ACCEPTED
};

#ifdef BL808_WIFI_DIAG_SAE_RX
/* Four words per reply. Read after the join to avoid UART I/O during SAE. */
static volatile u32 sae_rx_log[64][4];
static volatile u32 sae_rx_count;

u32 bl808_sae_rx_snapshot(u32 index, u32 word)
{
    return word < 4 ? sae_rx_log[index % 64][word] : sae_rx_count;
}

static int sae_rx_result(const u8 *body, size_t len, u32 type, u16 status,
                         u32 state, enum sae_rx_stage stage, int detail, int result)
{
    volatile u32 *entry = sae_rx_log[sae_rx_count % 64];
    entry[0] = status | (type << 16) | (state << 24);
    entry[1] = len;
    entry[2] = len >= 2 ? WPA_GET_LE16(body) : 0;
    entry[3] = stage | ((u32)(u16)detail << 16);
    sae_rx_count++;
    return result;
}
#define SAE_RX(stage, detail, result) \
    sae_rx_result(body, len, type, status, state, stage, detail, result)
#else
#define SAE_RX(stage, detail, result) (result)
#endif

int wpa3_parse_sae_msg(u8 *body, size_t len, u32 type, u16 status)
{
    nimfw_dbg_sae_parse++;
#ifdef BL808_WIFI_DIAG_SAE_RX
    u32 state = exchange.state;
#endif
    if (type == SAE_MSG_COMMIT && exchange.state == SAE_COMMITTED) {
        if (status == SAE_STATUS_TOKEN) {
            int ret = accept_token(body, len);
            return SAE_RX(SAE_RX_TOKEN, ret, ret);
        }
        if (status == SAE_STATUS_GROUP_UNSUPPORTED && len >= 2 &&
            WPA_GET_LE16(body) == SAE_GROUP)
            return SAE_RX(SAE_RX_GROUP, 0, SAE_REJECT_GROUP);
        if (status != (h2e ? SAE_STATUS_H2E : 0))
            return SAE_RX(SAE_RX_STATUS, h2e, SAE_IGNORE);
        if (len < SAE_P256_COMMIT_LEN)
            return SAE_RX(SAE_RX_LENGTH, SAE_P256_COMMIT_LEN, SAE_IGNORE);
        size_t core_len = h2e ? SAE_P256_COMMIT_LEN : len;
        int ret = sae_parse_commit(&exchange, body, core_len, NULL, NULL, groups);
        if (ret)
            return SAE_RX(SAE_RX_COMMIT, ret, SAE_IGNORE);
        ret = h2e ? h2e_keys(body + core_len, len - core_len)
                   : sae_process_commit(&exchange);
        if (ret)
            return SAE_RX(SAE_RX_KEYS, ret, SAE_IGNORE);
        exchange.state = SAE_CONFIRMED;
        return SAE_RX(SAE_RX_ACCEPTED, 0, 0);
    }
    if (type != SAE_MSG_CONFIRM ||
        (exchange.state != SAE_CONFIRMED && exchange.state != SAE_ACCEPTED))
        return SAE_RX(SAE_RX_STATE, 0, SAE_IGNORE);
    if (status)
        return SAE_RX(SAE_RX_STATUS, 0, SAE_IGNORE);
    if (len < SAE_P256_CONFIRM_LEN)
        return SAE_RX(SAE_RX_LENGTH, SAE_P256_CONFIRM_LEN, SAE_IGNORE);

    u16 counter = WPA_GET_LE16(body);
    if (exchange.state == SAE_ACCEPTED &&
        (counter <= exchange.rc || counter == 0xffff || exchange.sync >= SAE_SYNC_LIMIT))
        return SAE_RX(SAE_RX_COUNTER, exchange.rc, SAE_IGNORE);
    if (sae_check_confirm(&exchange, body, len))
        return SAE_RX(SAE_RX_CONFIRM, 0, SAE_IGNORE);
    exchange.rc = counter;
    if (exchange.state == SAE_ACCEPTED) {
        exchange.sync++;
        return SAE_RX(SAE_RX_ACCEPTED, 0, SAE_REPLY_CONFIRM);
    }
    exchange.sync = 0;
    exchange.state = SAE_ACCEPTED;
    wpa_set_pmk(exchange.pmk, exchange.pmkid, true);
    return SAE_RX(SAE_RX_ACCEPTED, 0, 0);
}

"""Run the native station SAE implementation with the linked crypto core."""

from pathlib import Path
import shutil
import subprocess
import sys

import pytest


ROOT = Path(__file__).resolve().parents[1]
SECURITY = ROOT / "build/bl_iot_sdk_b773b3f/components/security"
WPA = SECURITY / "wpa_supplicant"
MBEDTLS = ROOT / "vendor/mbedtls"
PORT = ROOT / "src/bl808"

HARNESS = r'''
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include "wifi_sae_station.c"

volatile uint32_t nimfw_dbg_sae_build, nimfw_dbg_sae_parse;
void *wpa_supplicant_malloc(size_t len) { return malloc(len); }
void *wpa_supplicant_zalloc(size_t count, size_t len) { return calloc(count, len); }
void wpa_supplicant_free(void *p) { free(p); }
static u8 installed_pmk[32];
static unsigned installs;
void wpa_set_pmk(u8 *pmk, const u8 *pmkid, bool cache)
{
    assert(pmkid && cache);
    memcpy(installed_pmk, pmk, 32);
    installs++;
}
int os_get_random(unsigned char *out, size_t len)
{
    /* Repeatable randomness for the test executable. */
    static uint32_t state = 0x9de1fec3;
    for (size_t i = 0; i < len; i++) {
        state ^= state << 13;
        state ^= state >> 17;
        state ^= state << 5;
        out[i] = (u8)state;
    }
    return 0;
}

static void check_pwe(void)
{
    /* IEEE 802.11-2020 Annex J.10. HKDF takes password || identifier. */
    const u8 ssid[] = "byteme", password[] = "mekmitasdigoatpsk4internet";
    const u8 one[] = { 0x00, 0x09, 0x5b, 0x66, 0xec, 0x1e };
    const u8 two[] = { 0x00, 0x0b, 0x6b, 0xd9, 0x02, 0x46 };
    const u8 expected[] = {
        0xc9, 0x30, 0x49, 0xb9, 0xe6, 0x40, 0x00, 0xf8,
        0x48, 0x20, 0x16, 0x49, 0xe9, 0x99, 0xf2, 0xb5,
        0xc2, 0x2d, 0xea, 0x69, 0xb5, 0x63, 0x2c, 0x9d,
        0xf4, 0xd6, 0x33, 0xb8, 0xaa, 0x1f, 0x6c, 0x1e,
        0x73, 0x63, 0x4e, 0x94, 0xb5, 0x3d, 0x82, 0xe7,
        0x38, 0x3a, 0x8d, 0x25, 0x81, 0x99, 0xd9, 0xdc,
        0x1a, 0x5e, 0xe8, 0x26, 0x9d, 0x06, 0x03, 0x82,
        0xcc, 0xbf, 0x33, 0xe6, 0x14, 0xff, 0x59, 0xa0
    };
    u8 pwe_bytes[64];
    struct crypto_ec *ec = crypto_ec_init(19);
    assert(ec);
    struct crypto_ec_point *pwe = bl808_sae_p256_h2e(
        ec, ssid, sizeof(ssid) - 1, password, sizeof(password) - 1, one, two);
    assert(pwe && crypto_ec_point_to_bin(ec, pwe, pwe_bytes, pwe_bytes + 32) == 0);
    assert(memcmp(pwe_bytes, expected, sizeof(expected)) == 0);
    crypto_ec_point_deinit(pwe, 1);
    crypto_ec_deinit(ec);
}

static void check_exchange(bool h2e)
{
    u8 local[] = { 2, 1, 2, 3, 4, 5 }, ap[] = { 2, 6, 7, 8, 9, 10 };
    u8 ssid[] = "lab", password[] = "test-password";
    u8 commit[98], token_h2e[] = { 19, 0, 255, 2, 93, 42 };
    u8 token_legacy[] = { 19, 0, 42 };
    struct sae_data peer = { 0 };
    size_t len;
    installs = 0;
    bl808_sae_start(ssid, sizeof(ssid) - 1, h2e);
    u8 *tx = wpa3_build_sae_msg(ap, local, password, 1, &len);
    assert(tx && len == sizeof(commit));
    memcpy(commit, tx, len);
    assert(wpa3_parse_sae_msg(commit, 0, 1, 30) == -8);
    u8 wrong_group[] = {20, 0};
    assert(wpa3_parse_sae_msg(wrong_group, sizeof(wrong_group), 1, 77) == -8);
    assert(wpa3_parse_sae_msg(commit, 2, 1, 77) == 3);
    tx = wpa3_build_sae_msg(ap, local, password, 1, &len);
    assert(tx && len == sizeof(commit) && memcmp(tx, commit, len) == 0);
    assert(wpa3_parse_sae_msg(h2e ? token_h2e : token_legacy,
                              h2e ? sizeof(token_h2e) : sizeof(token_legacy), 1, 76) == 1);
    tx = wpa3_build_sae_msg(ap, local, password, 1, &len);
    if (h2e) {
        assert(tx && len == sizeof(commit) + 4 && memcmp(tx, commit, sizeof(commit)) == 0);
        assert(memcmp(tx + sizeof(commit), token_h2e + 2, 4) == 0);
        /* The extension length includes the selector and up to 254 token bytes. */
        u8 largest_token[259] = { 19, 0, 255, 255, 93 };
        assert(wpa3_parse_sae_msg(largest_token, sizeof(largest_token), 1, 76) == 1);
        tx = wpa3_build_sae_msg(ap, local, password, 1, &len);
        assert(tx && len == sizeof(commit) + sizeof(largest_token) - 2);
        assert(memcmp(tx, commit, sizeof(commit)) == 0);
        assert(memcmp(tx + sizeof(commit), largest_token + 2, sizeof(largest_token) - 2) == 0);
    } else {
        assert(tx && len == sizeof(commit) + 1 && tx[2] == 42);
        assert(memcmp(tx + 3, commit + 2, sizeof(commit) - 2) == 0);
    }

    /* The peer uses the pinned core's SAE primitives directly. */
    assert(sae_set_group(&peer, 19) == 0);
    if (h2e) {
        peer.tmp->pwe_ecc = bl808_sae_p256_h2e(peer.tmp->ec, ssid, sizeof(ssid) - 1,
                                              password, sizeof(password) - 1, ap, local);
        assert(peer.tmp->pwe_ecc && sae_derive_commit(&peer) == 0);
    } else {
        assert(sae_prepare_commit(ap, local, password, sizeof(password) - 1, NULL, &peer) == 0);
    }
    int groups[] = {19, 0};
    assert(sae_parse_commit(&peer, commit, sizeof(commit), NULL, NULL, groups) == 0);
    assert(sae_process_commit(&peer) == 0);
    struct wpabuf *peer_tx = wpabuf_alloc(98);
    assert(peer_tx && sae_write_commit(&peer, peer_tx, NULL, NULL) == 0);
    assert(wpa3_parse_sae_msg(wpabuf_mhead(peer_tx), wpabuf_len(peer_tx), 1, h2e ? 126 : 0) == 0);
    wpabuf_free(peer_tx);

    for (unsigned sc = 1; sc <= 2; sc++) {
        tx = wpa3_build_sae_msg(ap, local, password, 2, &len);
        assert(tx && len == 34 && tx[0] == sc && tx[1] == 0);
        assert(sae_check_confirm(&peer, tx, len) == 0);
    }
    for (unsigned sc = 1; sc <= 2; sc++) {
        peer.send_confirm = sc;
        peer_tx = wpabuf_alloc(34);
        assert(peer_tx && sae_write_confirm(&peer, peer_tx) == 0);
        u8 *body = wpabuf_mhead(peer_tx);
        assert(wpa3_parse_sae_msg(body, wpabuf_len(peer_tx), 2, 0) == (sc == 1 ? 0 : 2));
        assert(wpa3_parse_sae_msg(body, wpabuf_len(peer_tx), 2, 0) == -8);
        wpabuf_free(peer_tx);
    }
    assert(installs == 1 && memcmp(installed_pmk, peer.pmk, 32) == 0);
    tx = wpa3_build_sae_msg(ap, local, password, 2, &len);
    assert(tx && len == 34 && tx[0] == 255 && tx[1] == 255);
    assert(sae_check_confirm(&peer, tx, len) == 0);
    bl_wpa3_free_sae_data();
    sae_clear_data(&peer);
}

int main(void)
{
    check_pwe();
    check_exchange(false);
    check_exchange(true);
    return 0;
}
'''


def test_native_sae_known_answer_and_exchange(tmp_path: Path) -> None:
    cc = shutil.which("cc")
    if cc is None or not (WPA / "src/common/sae.c").is_file():
        pytest.skip("requires cc and the pinned BL808 supplicant source")

    # The test runs the same SAE and ECC sources with host allocators.
    (tmp_path / "FreeRTOS.h").write_text(
        "#include <stdlib.h>\n#define pvPortMalloc malloc\n#define vPortFree free\n"
    )
    harness = tmp_path / "sae.c"
    harness.write_text(HARNESS)
    includes = (
        tmp_path, PORT, PORT / "mbedtls", MBEDTLS / "include",
        WPA / "include", WPA / "include/utils", WPA / "port/include",
        WPA / "src", WPA / "src/crypto",
        SECURITY / "blcrypto_suite/inc", SECURITY / "blcrypto_suite/priv_inc",
    )
    tls_sources = (
        "sha256", "bignum", "bignum_core", "bignum_mod", "bignum_mod_raw",
        "ecp_curves", "ecp_curves_new", "constant_time", "platform", "platform_util",
    )
    wpa_sources = (
        "utils/wpabuf", "utils/common", "utils/wpa_debug",
        "crypto/sha256", "crypto/sha256-internal", "crypto/sha256-prf",
    )
    binary = tmp_path / "check"
    compile_result = subprocess.run([
        cc, "-O1", "-DBL808", "-DCFG_CHIP_BL808", "-DUSE_MBEDTLS_CRYPTO",
        "-DBL808_MBEDTLS_SAE", "-DMBEDTLS_ALLOW_PRIVATE_ACCESS",
        '-DMBEDTLS_CONFIG_FILE="bl808_mbedtls_config.h"',
        "-Dmbedtls_sha256_starts_ret=mbedtls_sha256_starts",
        "-Dmbedtls_sha256_update_ret=mbedtls_sha256_update",
        "-Dmbedtls_sha256_finish_ret=mbedtls_sha256_finish",
        "-include", str(PORT / "wifi_supplicant_sae_bounds.h"),
        "-Wno-incompatible-pointer-types", "-ffunction-sections", "-fdata-sections",
        "-Wl,-dead_strip" if sys.platform == "darwin" else "-Wl,--gc-sections",
        *(f"-I{path}" for path in includes), str(harness),
        str(PORT / "wifi_mbedtls_sae.c"), str(PORT / "mbedtls/ecp_p256_hook.c"),
        *(str(MBEDTLS / "library" / f"{name}.c") for name in tls_sources),
        *(str(WPA / "src" / f"{name}.c") for name in wpa_sources),
        "-o", str(binary),
    ], text=True, capture_output=True, timeout=60)
    assert compile_result.returncode == 0, compile_result.stderr
    subprocess.run([str(binary)], check=True, timeout=30)

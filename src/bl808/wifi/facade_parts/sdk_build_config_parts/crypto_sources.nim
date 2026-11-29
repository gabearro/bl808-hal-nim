import ../../../mbedtls/crypto
from bl808/wifi/c_size_options import compileWifiLtoC

when MbedTlsDmaAes:
  compileWifiLtoC(WpaSourceDir & "crypto/aes-cbc.c", "-DUSE_MBEDTLS_CRYPTO")
  from ../../wpa_aes import nil
else:
  compileWpaSource("crypto/aes-cbc.c")
  compileWpaSource("crypto/aes-internal-bl.c")
  compileWpaSource("crypto/aes-omac1.c")
  compileWpaSource("crypto/aes-unwrap.c")
  compileWpaSource("crypto/aes-wrap.c")
  {.compile: "build/bl_iot_sdk_b773b3f/components/security/blcrypto_suite/src/blcrypto_suite_aes.c".}
compileWpaSource("crypto/crypto_internal-modexp.c")
compileWpaSource("crypto/dh_group5.c")
compileWpaSource("crypto/dh_groups.c")
compileWpaSource("crypto/md5-internal.c")
compileWpaSource("crypto/md5.c")
compileWpaSource("crypto/rc4.c")
compileWpaSource("crypto/sha1-internal.c")
# Native Wi-Fi provides the supplicant's SHA-1-only PBKDF2 entry point.
# Keep the SDK definition outside LTO for the optional hardware lease wrapper.
when not defined(bl808WifiNimFw) or defined(bl808WifiMbedTlsSha1Lease):
  {.compile: WpaSourceDir & "crypto/sha1-pbkdf2-bl.c".}
compileWpaSource("crypto/sha1.c")
compileWpaSource("crypto/sha256-internal.c")
compileWpaSource("crypto/sha256-prf.c")
compileWpaSource("crypto/sha256.c")
const BlcryptoSourceDir = "build/bl_iot_sdk_b773b3f/components/security/blcrypto_suite/src/"

template compileBlcryptoSource(file: static[string]) =
  compileWifiLtoC(BlcryptoSourceDir & file)

when defined(bl808WifiNimFw):
  from ../../../mbedtls/math_sources import nil
  {.passC: "-DBL808_MBEDTLS_SAE".}
  compileWifiLtoC("src/bl808/wifi_mbedtls_sae.c")
else:
  compileBlcryptoSource("blcrypto_suite_bignum.c")
  compileBlcryptoSource("blcrypto_suite_ecp.c")
  compileBlcryptoSource("blcrypto_suite_supplicant_api.c")
  compileBlcryptoSource("blcrypto_suite_ecp_curves.c")
  compileBlcryptoSource("blcrypto_suite_hacc.c")
  compileBlcryptoSource("blcrypto_suite_hacc_glue.c")
  compileBlcryptoSource("blcrypto_suite_hacc_secp256r1_mul.c")
  compileBlcryptoSource("blcrypto_suite_platform_util.c")
  compileBlcryptoSource("blcrypto_suite_porting.c")
# Use the compact flash tables for the supplicant's software AES, including
# Wi-Fi builds that do not link the TLS hardware backends.
{.passC: "-DMBEDTLS_AES_ROM_TABLES -DMBEDTLS_AES_FEWER_TABLES".}
# Use Mbed TLS's looped compression for the software SHA-2 paths and fallbacks.
{.passC: "-DMBEDTLS_SHA256_SMALLER -DMBEDTLS_SHA512_SMALLER".}
when defined(bl808WifiMbedTlsHotOcram):
  static: doAssert (defined(bl808WifiHttpServer) or defined(bl808AllcoreWasmHttp)) and
    defined(bl808WifiMbedTlsSha1Hardware)
  {.passC: "-DBL808_WIFI_MBEDTLS_HOT_OCRAM".}
when defined(bl808WifiMbedTlsSha1Lease):
  static:
    doAssert defined(bl808WifiMbedTlsHotOcram) and
      defined(bl808WifiMbedTlsSha1Hardware)
    when defined(bl808AllcoreWasmHttp):
      doAssert defined(bl808enclave) and defined(bl808EnclaveWram) and
        (defined(bl808WifiMbedTlsCachedWram) or defined(bl808AllcoreWifiApEngineBench)),
        "All-core SHA lease requires the enclave WRAM partition and cached code outside the AP bench"
    else:
      doAssert defined(bl808WifiApHttpSmoke)
  {.passL: "-Wl,--wrap=mbedtls_pkcs5_pbkdf2_hmac".}
  {.compile: "src/bl808/wifi/mbedtls_pkcs5_lease.c".}

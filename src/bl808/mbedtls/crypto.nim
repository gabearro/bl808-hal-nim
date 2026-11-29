## The Mbed TLS hash, HMAC, PBKDF2 and AES sources: all the Wi-Fi supplicant
## needs, and the base the TLS client builds on (tls_sources.nim adds the rest).
## Importing this module is the only way these files get compiled, so an image
## with both Wi-Fi and TLS still holds each of them once.

from ../wifi/c_size_options import compileWifiSizeC
import build
export build

when defined(bl808MbedTlsSharedSha) or defined(bl808WifiNimFw) or
    defined(bl808WifiMbedTlsSha1Hardware):
  {.passC: "-DMBEDTLS_SHA1_PROCESS_ALT".}

# The Wi-Fi AP benches run the PBKDF2 path from OCRAM. Their wrappers include
# the stock file after placing its hot functions, so they replace it here.
when defined(bl808WifiMbedTlsHotOcram):
  {.compile: Bl808SourceDir & "/wifi/mbedtls_md_ocram.c".}
  {.compile: Bl808SourceDir & "/wifi/mbedtls_pkcs5_ocram.c".}
  {.compile: Bl808SourceDir & "/wifi/mbedtls_sha1_ocram.c".}
else:
  compileWifiSizeC(MbedTlsLibrary & "/md.c")
  compileWifiSizeC(MbedTlsLibrary & "/pkcs5.c")
  compileWifiSizeC(MbedTlsLibrary & "/sha1.c")
when defined(bl808MbedTlsSharedSha):
  import shared_sha
  {.compile: MbedTlsPortDir & "/sha_shared.c".}
  {.passC: "-DMBEDTLS_MD5_PROCESS_ALT -DBL808_MBEDTLS_HW_MD5".}
  when MbedTlsHwSha256:
    {.passC: "-DBL808_MBEDTLS_HW_SHA256".}
  when MbedTlsHwSha512:
    {.passC: "-DBL808_MBEDTLS_HW_SHA512".}
elif defined(bl808WifiMbedTlsSha1Hardware):
  # The M0 hardware provider uses the same compact block when it needs software.
  {.compile: Bl808SourceDir & "/wifi/mbedtls_sha1_software.c".}
elif defined(bl808WifiNimFw):
  {.compile: Bl808SourceDir & "/wifi/mbedtls_sha1_block.c".}

compileWifiSizeC(MbedTlsLibrary & "/aes.c")
when MbedTlsDmaAes:
  import aes_alt
when defined(bl808WifiNimFw) and not defined(bl808MbedTlsSharedSha):
  {.passC: "-DMBEDTLS_MD5_PROCESS_ALT".}
  {.compile: Bl808SourceDir & "/wifi/mbedtls_md5_block.c".}
compileWifiSizeC(MbedTlsLibrary & "/md5.c")
compileWifiSizeC(MbedTlsLibrary & "/sha256.c")
compileWifiSizeC(MbedTlsLibrary & "/sha512.c")
compileWifiSizeC(MbedTlsLibrary & "/constant_time.c")
compileWifiSizeC(MbedTlsLibrary & "/platform.c")
compileWifiSizeC(MbedTlsLibrary & "/platform_util.c")

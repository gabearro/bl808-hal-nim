## BL808 hardware backends for the vendored Mbed TLS: SHA-224/256, SHA-384/512
## and AES on SEC_ENG, P-256 and RSA public-key operations on the PKA, entropy
## from the TRNG. Importing this module switches them on for the whole image
## (build.nim lists the compile-time software selectors). Standard M0 flash
## layouts use one DMA driver for the SHA block. On the host this module is
## empty.
##
## The shared hash driver also serves MD5 and SHA-1.
## AES-GCM uses the AES block for CTR and the GMAC block for GHASH.
## ChaCha20-Poly1305 uses software.

import build
export build

# This module exposes the TLS curve set even when Wi-Fi also needs SAE math.
{.passC: "-DBL808_MBEDTLS_FULL_ECP".}
import math_sources
export math_sources

when MbedTlsHwSha256:
  when defined(bl808MbedTlsSharedSha):
    import shared_sha
  else:
    {.passC: "-DBL808_MBEDTLS_HW_SHA256".}
    import sha256_alt
  export mbedTlsSha256Backend
when MbedTlsHwSha512:
  when defined(bl808MbedTlsSharedSha):
    import shared_sha
  else:
    {.passC: "-DBL808_MBEDTLS_HW_SHA512".}
    import sha512_alt
  export mbedTlsSha512Backend
when MbedTlsHwAes:
  when not MbedTlsDmaAes:
    {.passC: "-DBL808_MBEDTLS_HW_AES".}
  import aes_alt
  export mbedTlsAesBackend
when MbedTlsHwGcm:
  import gcm_alt
  export mbedTlsGcmBackend
when MbedTlsHwEntropy:
  {.passC: "-DBL808_MBEDTLS_HW_ENTROPY".}
  import entropy_alt

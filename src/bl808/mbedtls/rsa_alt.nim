## Mbed TLS RSA public-key operations on the BL808 PKA, through the HAL's own
## driver (pka.nim). rsa_exp_mod_hook.c routes the modular exponentiations
## Mbed TLS makes with public exponents here, which is every RSA signature
## check (the server's CertificateVerify or ServerKeyExchange, and certificate
## chains when the peer is verified). Moduli of 512 to 2048 bits and exponents up to 23 bits (3,
## 65537) go to the PKA, as in Bouffalo's own port; anything else, and every
## private-key operation, stays in the constant-time software of Mbed TLS.

import ../pka
import build, sec_borrow
from ../wifi/c_size_options import compileWifiLtoC

static: doAssert MbedTlsHwRsa, "rsa_alt is the BL808 M0 hardware provider"

compileWifiLtoC(MbedTlsPortDir & "/rsa_exp_mod_hook.c")

template rsaPka: ptr BflbDevice = pka.pka    # the HAL's one PKA device

include rsa_engine

proc mbedtlsRsaExpMod(n, a: ptr uint8; e: uint32; x: ptr uint8; length: csize_t): cint
    {.exportc: "bl808_mbedtls_rsa_exp_mod", cdecl.} =
  rsaExpMod(n, a, e, x, length)

proc mbedTlsRsaBackend*(): array[4, uint32] =
  ## State of the size last used, hardware results, reserved slot,
  ## hardware failures.
  rsaBackend

## Public-key arithmetic shared by the TLS client and the Wi-Fi supplicant.

import build
from ../wifi/c_size_options import compileWifiLtoC

when MbedTlsHwP256:
  {.passC: "-DBL808_MBEDTLS_HW_P256".}
  import p256_alt
  export mbedTlsP256Backend
else:
  compileWifiLtoC(MbedTlsPortDir & "/ecp_p256_hook.c")

when MbedTlsHwRsa:
  {.passC: "-DBL808_MBEDTLS_HW_RSA".}
  import rsa_alt
  export mbedTlsRsaBackend
else:
  compileWifiLtoC(MbedTlsLibrary & "/bignum.c")

compileWifiLtoC(MbedTlsLibrary & "/bignum_core.c")
compileWifiLtoC(MbedTlsLibrary & "/ecp_curves.c")

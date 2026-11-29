## The rest of the vendored Mbed TLS library behind kernel/tls.nim: PSA
## Crypto, public-key and X.509 parsing, and the TLS 1.2/1.3 client. Hashes,
## HMAC and AES come from crypto.nim, which a Wi-Fi image already compiles.

from ../wifi/c_size_options import compileWifiSizeC
import crypto, hw, clock
export crypto, hw, clock

compileWifiSizeC(MbedTlsLibrary & "/asn1parse.c")
compileWifiSizeC(MbedTlsLibrary & "/asn1write.c")
compileWifiSizeC(MbedTlsLibrary & "/chacha20.c")
compileWifiSizeC(MbedTlsLibrary & "/chachapoly.c")
compileWifiSizeC(MbedTlsLibrary & "/cipher.c")
compileWifiSizeC(MbedTlsLibrary & "/cipher_wrap.c")
compileWifiSizeC(MbedTlsLibrary & "/ctr_drbg.c")
compileWifiSizeC(MbedTlsLibrary & "/ecdh.c")
compileWifiSizeC(MbedTlsLibrary & "/ecdsa.c")
compileWifiSizeC(MbedTlsLibrary & "/entropy.c")
compileWifiSizeC(MbedTlsLibrary & "/entropy_poll.c")
when not MbedTlsHwGcm or MbedTlsDmaGcm:
  compileWifiSizeC(MbedTlsLibrary & "/gcm.c")   # legacy hardware layout uses gcm_hook.c
compileWifiSizeC(MbedTlsLibrary & "/hkdf.c")
compileWifiSizeC(MbedTlsLibrary & "/mps_reader.c")
compileWifiSizeC(MbedTlsLibrary & "/oid.c")
compileWifiSizeC(MbedTlsLibrary & "/pk.c")
compileWifiSizeC(MbedTlsLibrary & "/pk_ecc.c")
compileWifiSizeC(MbedTlsLibrary & "/pk_wrap.c")
compileWifiSizeC(MbedTlsLibrary & "/pkparse.c")
compileWifiSizeC(MbedTlsLibrary & "/poly1305.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto_aead.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto_cipher.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto_client.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto_driver_wrappers_no_static.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto_ecp.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto_hash.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto_mac.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto_random.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto_rsa.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_crypto_slot_management.c")
compileWifiSizeC(MbedTlsLibrary & "/psa_util.c")
compileWifiSizeC(MbedTlsLibrary & "/rsa.c")
compileWifiSizeC(MbedTlsLibrary & "/rsa_alt_helpers.c")
compileWifiSizeC(MbedTlsLibrary & "/ssl_ciphersuites.c")
compileWifiSizeC(MbedTlsLibrary & "/ssl_client.c")
compileWifiSizeC(MbedTlsLibrary & "/ssl_msg.c")
compileWifiSizeC(MbedTlsLibrary & "/ssl_tls.c")
compileWifiSizeC(MbedTlsLibrary & "/ssl_tls12_client.c")
compileWifiSizeC(MbedTlsLibrary & "/ssl_tls13_client.c")
compileWifiSizeC(MbedTlsLibrary & "/ssl_tls13_generic.c")
compileWifiSizeC(MbedTlsLibrary & "/ssl_tls13_keys.c")
compileWifiSizeC(MbedTlsLibrary & "/x509.c")
compileWifiSizeC(MbedTlsLibrary & "/x509_crt.c")

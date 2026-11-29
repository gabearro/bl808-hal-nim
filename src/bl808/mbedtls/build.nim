## Build wiring for the vendored Mbed TLS 3.6 (vendor/mbedtls).
##
## Every module that compiles or binds Mbed TLS imports this one, so the whole
## image sees a single configuration (bl808_mbedtls_config.h) however many
## users it has. Paths are absolute: builds work from any directory.
##
## Hardware backends for BL808 M0 are picked here at compile time:
##   -d:bl808MbedTlsSoftware        no hardware alternates at all
##   -d:bl808MbedTlsSha256Software  SHA-224/256 in software
##   -d:bl808MbedTlsSha512Software  SHA-384/512 in software
##   -d:bl808MbedTlsAesSoftware     AES in software (and so AES-GCM)
##   -d:bl808MbedTlsDmaAes          DMA-only AES blocks (standard M0 flash default)
##   -d:bl808MbedTlsGcmSoftware     AES-GCM records block by block, GHASH in software
##   -d:bl808MbedTlsP256Software    P-256 in software
##   -d:bl808MbedTlsRsaSoftware     RSA public-key operations in software
## The trusted all-core M0 Wi-Fi service can use symmetric DMA in its private
## enclave WRAM aperture. Other enclave profiles keep the software providers.
## `hw.nim` links the TLS alternates. `crypto.nim` links the shared SHA
## and DMA-only AES providers when the Wi-Fi build selects them.

proc parentDir(path: string): string {.compileTime.} =
  var last = path.len - 1
  while last > 0 and path[last] != '/': dec last
  substr(path, 0, last - 1)

const
  MbedTlsPortDir* = parentDir(currentSourcePath())
  Bl808SourceDir* = parentDir(MbedTlsPortDir)
  MbedTlsRoot* = parentDir(parentDir(Bl808SourceDir)) & "/vendor/mbedtls"
  MbedTlsLibrary* = MbedTlsRoot & "/library"

  MbedTlsHardware* = defined(bl808m0) and not defined(bl808MbedTlsSoftware) and
    not defined(bl808enclave)
  MbedTlsSymmetricHardware = MbedTlsHardware or defined(bl808MbedTlsProtectedDma)
  MbedTlsHwSha256* = MbedTlsSymmetricHardware and not defined(bl808MbedTlsSha256Software)
  MbedTlsHwSha512* = MbedTlsSymmetricHardware and not defined(bl808MbedTlsSha512Software)
  MbedTlsHwAes* = MbedTlsSymmetricHardware and not defined(bl808MbedTlsAesSoftware)
  MbedTlsDmaAes* = MbedTlsHwAes and defined(bl808MbedTlsDmaAes)
  MbedTlsAesContextWords* = if MbedTlsDmaAes: 8 else: 68
  MbedTlsHwGcm* = MbedTlsHwAes and not defined(bl808MbedTlsGcmSoftware)
  MbedTlsDmaGcm* = MbedTlsHwGcm and MbedTlsDmaAes
  MbedTlsHwP256* = MbedTlsHardware and not defined(bl808MbedTlsP256Software)
  MbedTlsHwRsa* = MbedTlsHardware and not defined(bl808MbedTlsRsaSoftware)
  ## The TRNG is the chip's only entropy source, so it has no software twin.
  MbedTlsHwEntropy* = defined(bl808m0)

{.passC: "-I" & MbedTlsRoot & "/include".}
{.passC: "-I" & MbedTlsPortDir.}
{.passC: "-DMBEDTLS_CONFIG_FILE=\\\"bl808_mbedtls_config.h\\\"".}
when MbedTlsDmaAes:
  {.passC: "-DBL808_MBEDTLS_DMA_AES".}
when MbedTlsDmaGcm:
  {.passC: "-DBL808_MBEDTLS_DMA_GCM".}
# Nim binds a few context fields (digest state, AES round keys). The empty
# value matches the definition in the library's own common.h.
{.passC: "-DMBEDTLS_ALLOW_PRIVATE_ACCESS=".}

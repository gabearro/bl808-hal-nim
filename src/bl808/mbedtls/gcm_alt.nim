## Mbed TLS AES-GCM on the BL808 M0's AES-CTR and GMAC engines.
## DMA builds route the streaming API's full blocks and GHASH here.
## Other layouts use the legacy one-shot hook.

import ../[core, memmap, mmio, sec]
import build, sec_borrow

static: doAssert MbedTlsHwGcm, "gcm_alt is the BL808 M0 hardware provider"

when not MbedTlsDmaGcm:
  {.compile: MbedTlsPortDir & "/gcm_hook.c".}

type
  AesContext {.importc: "mbedtls_aes_context", header: "<mbedtls/aes.h>".} = object
    nr: cint
    rk_offset: csize_t
    buf: array[MbedTlsAesContextWords, uint32]

when not MbedTlsDmaGcm:
  proc aesBlock(ctx: ptr AesContext; input, output: ptr uint8): cint
    {.importc: "bl808_mbedtls_aes_encrypt", cdecl.}
  proc softwareOneshot(key: ptr uint8; keyBits: cuint; length: csize_t; iv, add: ptr uint8;
                       addLen: csize_t; input, output, tag: ptr uint8;
                       schedule: ptr AesContext): cint
    {.importc: "bl808_gcm_reference", cdecl.}

when defined(bl808MbedTlsProtectedDma):
  {.pragma: gcmDma, codegenDecl: "$# $# __attribute__((section(\".wifi_sha_dma.gcm\"), aligned(16), used))".}
elif defined(bl808WifiNimFw):
  # The Wi-Fi linker scripts place .wifibss.* in uncached WRAM.
  {.pragma: gcmDma, codegenDecl: "$# $# __attribute__((section(\".wifibss.gcm\"), aligned(16), used))".}
elif MbedTlsDmaGcm:
  {.pragma: gcmDma, codegenDecl: "$# $# __attribute__((section(\".sec_dma.gcm\"), aligned(16), used))".}
else:
  # No DMA-visible section in this layout: the provider reports itself
  # unavailable at first use and every record is done in software.
  {.pragma: gcmDma.}

include gcm_engine

when not MbedTlsDmaGcm:
  proc mbedtlsGcmOneshot(ctx: ptr AesContext; encrypt: cint; length: csize_t; iv: ptr uint8;
                         ivLen: csize_t; add: ptr uint8; addLen: csize_t;
                         input, output: ptr uint8; tag: ptr array[16, uint8]): cint
      {.exportc: "bl808_mbedtls_gcm_oneshot", cdecl.} =
    template bytes(p: ptr uint8): untyped = cast[ptr UncheckedArray[uint8]](p)
    gcmOneshot(ctx, encrypt != 0, length.int, bytes(iv), ivLen.int, bytes(add), addLen.int,
               bytes(input), bytes(output), tag[])

proc mbedTlsGcmBackend*(): array[7, uint32] =
  ## Per-key-size state, records on hardware, records left to software,
  ## engine faults, blocks on hardware.
  gcmBackend

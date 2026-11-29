## What the SEC_ENG and PKA borrowers (the *_alt.nim providers) share on the M0.

import ../[core, memmap, mmio, sec]
when defined(bl808MbedTlsProtectedDma):
  from ../tzc import TzcSeBlock, tzcSeBlockGroupField
  from ../wifi/mbedtls_sha1_dma import wifiCryptoDmaWindowReady, wifiShaDmaContains

proc secIrqSave*(): uint32 {.inline.} =
  ## Mask interrupts for one engine operation; returns the previous MIE bit.
  result = csrReadMstatus().uint32 and 8'u32
  disableInterrupts()

proc secIrqRestore*(saved: uint32) {.inline.} =
  if (saved and 8) != 0: enableInterrupts()

proc dmaVisible*(address, size: uint): bool {.inline.} =
  ## The engine's DMA reads and writes physical memory behind the M0 data
  ## cache. Only uncached WRAM is used, as by the Wi-Fi SHA-1 provider.
  when defined(bl808MbedTlsProtectedDma):
    wifiShaDmaContains(address, size)
  else:
    size <= WramSize.uint and address >= WramBase and
      address <= WramBase + WramSize.uint - size

include sec_dma_lease

when defined(bl808m0):
  proc pkaLeaseTick(): uint32 {.inline.} = regRead(ClicMtimeBase)
  proc pkaIsEnabled(): bool {.inline.} = (regRead(PkaCtrl0) and (1'u32 shl 3)) != 0
  include pka_lease

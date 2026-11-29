## Shared SEC_ENG-backed AES modes for the supplicant and native MAC.
import ../mbedtls/crypto

static: doAssert MbedTlsDmaAes
const CmacHeader = Bl808SourceDir & "/wifi/wpa_cmac.h"
{.compile: "wpa_aes.c".}

type WifiCmacContext* {.importc: "bl808_wifi_cmac_context", header: CmacHeader.} = object

proc wifiCmacStart*(ctx: var WifiCmacContext; key: pointer; keyBits: cuint): cint
    {.importc: "bl808_wifi_cmac_start", cdecl, header: CmacHeader.}
proc wifiCmacUpdate*(ctx: var WifiCmacContext; data: pointer; len: csize_t): cint
    {.importc: "bl808_wifi_cmac_update", cdecl, header: CmacHeader.}
proc wifiCmacFinish*(ctx: var WifiCmacContext; tag: pointer): cint
    {.importc: "bl808_wifi_cmac_finish", cdecl, header: CmacHeader.}
proc wifiCmacFree*(ctx: var WifiCmacContext)
    {.importc: "bl808_wifi_cmac_free", cdecl, header: CmacHeader.}

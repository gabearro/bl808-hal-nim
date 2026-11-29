"""Exercise valid MAC IE search parity and malformed-element bounds checks."""

from pathlib import Path

import pytest

from test_wifi_ap_teardown import FW, procedure
from test_wifi_message_allocation import run_program


def source() -> str:
    mac = (FW / "mac_config_debug.nim").read_text()
    return r'''
type MacIeView {.packed.} = object
  id, len: uint8
var diagnostics: seq[string]
proc macIeAt(p: uint): ptr MacIeView = cast[ptr MacIeView](p)
proc totalLen(p: ptr MacIeView): uint = p.len.uint + 2
template macIePayload(p: ptr MacIeView): ptr UncheckedArray[uint8] =
  cast[ptr UncheckedArray[uint8]](cast[uint](p) + 2)
proc diagnosticPuts(message: cstring) {.cdecl.} =
  diagnostics.add($message)
proc blOpsFunc(offset: int): pointer =
  doAssert offset == 8
  cast[pointer](diagnosticPuts)
''' + procedure(mac, "mac_ie_find") + procedure(mac, "mac_vsie_find")


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_beacon_event_preserves_security_and_checks_ie_bounds(tmp_path: Path, mode: str) -> None:
    rx = FW.parent / "rx"
    scan = rx / "scan_events_parts"
    types = (rx / "types.nim").read_text().split("  WifiWpaIe", 1)[1]
    code = source() + "\ntype\n  WifiWpaIe" + types
    code += (rx / "layout_parts/scan_parse_constants.nim").read_text()
    code += (rx / "layout_parts/wifi_events.nim").read_text()
    code += r'''
const
  ScanuLengthOff = 0'u
  ScanuRssiOff = 2'u
  ScanuPpmAbsOff = 3'u
  ScanuPpmRelOff = 4'u
  cbBeacon = 0
type
  WifiEventBeacon = object
  BeaconSnapshot = object
    context: pointer
    handler: proc(context: pointer; event: ptr WifiEventBeacon) {.cdecl.}
var event: array[WifiBeaconEventSize.int, uint8]
var delivered, parsedCount: int
proc ptrAt(base: pointer; offset: uint): pointer = cast[pointer](cast[uint](base) + offset)
proc loadU8(base: pointer; offset: uint): uint8 = cast[ptr uint8](ptrAt(base, offset))[]
proc loadI8(base: pointer; offset: uint): int8 = cast[int8](loadU8(base, offset))
proc loadU16(base: pointer; offset: uint): uint16 =
  copyMem(addr result, ptrAt(base, offset), sizeof(result))
proc storeU8(base: pointer; offset: uint; value: uint8) =
  cast[ptr uint8](ptrAt(base, offset))[] = value
proc storeI8(base: pointer; offset: uint; value: int8) = storeU8(base, offset, cast[uint8](value))
proc storeI32(base: pointer; offset: uint; value: int32) =
  copyMem(ptrAt(base, offset), unsafeAddr value, sizeof(value))
proc storeU32(base: pointer; offset: uint; value: uint32) =
  storeI32(base, offset, cast[int32](value))
proc zero(base: pointer; size: uint) = zeroMem(base, size.int)
proc saveBeacon(context: pointer; data: ptr WifiEventBeacon) {.cdecl.} =
  copyMem(addr event[0], data, event.len)
  inc delivered
proc snapshotCallback(kind: int): BeaconSnapshot = BeaconSnapshot(handler: saveBeacon)
proc claimCallback(kind: int; snapshot: BeaconSnapshot): bool = true
proc wpa_parse_wpa_ie_wrapper(data: pointer; length: csize_t; parsed: ptr WifiWpaIe): cint =
  # Read compact fixture values in place of the supplicant parser.
  doAssert parsed[] == default(WifiWpaIe)
  let rsn = loadU8(data, 0) == MacEltIdRsn
  let offset = if rsn: 2'u else: 6'u
  doAssert length == (offset + 4).csize_t
  parsed.proto = if rsn: WpaProtoRsn else: WpaProtoWpa
  parsed.pairwiseCipher = loadU8(data, offset).cint
  parsed.groupCipher = loadU8(data, offset + 1).cint
  parsed.keyMgmt = loadU16(data, offset + 2).cint
  inc parsedCount
  0
'''
    code += (scan / "cipher_flags.nim").read_text()
    code += (scan / "beacon_probe.nim").read_text().replace("firmware.mac_", "mac_")
    run_program(tmp_path, mode, code + r'''
proc sendBeacon(ies: openArray[uint8]; privacy = false; frameLength = -1) =
  var frame = newSeq[uint8](MgmtBeaconVariableOff.int + ies.len)
  if privacy: frame[MgmtBeaconCapabOff] = WlanCapabilityPrivacy.uint8
  if ies.len != 0:
    copyMem(addr frame[MgmtBeaconVariableOff], unsafeAddr ies[0], ies.len)
  let length = if frameLength < 0: frame.len else: frameLength
  var indication = [length.uint8, (length shr 8).uint8, 200, 3, 254]
  delivered = 0
  parsedCount = 0
  rxHandleBeacon(addr indication[0], addr frame[0])

let rsn = [48'u8, 4, WifiCipherTkip.uint8, WifiCipherCcmp.uint8, 2, 4]
let wpa = [221'u8, 8, 0, 0x50, 0xF2, 1, WifiCipherCcmp.uint8, WifiCipherTkip.uint8, 2, 0]
let wps = [221'u8, 4, 0, 0x50, 0xF2, 4]
let identity = [0'u8, 2, 'A'.uint8, 'P'.uint8, 3, 1, 11, 45, 1, 0]
sendBeacon(@identity & @rsn & @wps, true)
doAssert delivered == 1 and parsedCount == 1
doAssert event[WifiBeaconSsidOff .. WifiBeaconSsidOff + 2] == @['A'.uint8, 'P'.uint8, 0]
doAssert loadU16(addr event[0], WifiBeaconSsidLenOff) == 2
doAssert event[WifiBeaconChannelOff] == 11 and event[WifiBeaconWpsOff] == 1
doAssert event[WifiBeaconAuthOff] == AuthWpa2PskWpa3Sae
doAssert event[WifiBeaconCipherOff] == CipherTkipAes
doAssert event[WifiBeaconGroupCipherOff] == CipherAes

sendBeacon(@identity & @rsn & @wpa, true)
doAssert delivered == 1 and parsedCount == 2
doAssert event[WifiBeaconAuthOff] == AuthWpaWpa2Psk
doAssert event[WifiBeaconGroupCipherOff] == CipherTkipAes

sendBeacon([3'u8, 0, 0, 5, 'X'.uint8])
doAssert delivered == 1 and parsedCount == 0
doAssert event[WifiBeaconAuthOff] == AuthOpen and event[WifiBeaconChannelOff] == 0
doAssert loadU16(addr event[0], WifiBeaconSsidLenOff) == 0
sendBeacon([0'u8], true)
doAssert delivered == 1 and event[WifiBeaconAuthOff] == AuthWep
sendBeacon([], frameLength = MgmtBeaconVariableOff.int - 1)
doAssert delivered == 0
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_ie_search_matches_vendor_scan_order_without_out_of_bounds_reads(
    tmp_path: Path, mode: str
) -> None:
    run_program(tmp_path, mode, source() + r'''
var ordinary = [1'u8, 0, 32, 0]
let ordinaryStart = cast[pointer](addr ordinary[0])
let ordinaryTarget = cast[pointer](addr ordinary[2])
doAssert mac_ie_find(ordinaryStart, 4, 32) == ordinaryTarget
doAssert mac_ie_find(ordinaryStart, 3, 32) == nil
doAssert mac_ie_find(ordinaryStart, 4, 42) == nil
doAssert mac_ie_find(ordinaryStart, 0, 1) == nil
doAssert mac_ie_find(nil, 4, 1) == nil

var loneId = [32'u8]
let loneStart = cast[pointer](addr loneId[0])
doAssert mac_ie_find(loneStart, 1, 32) == nil
doAssert mac_ie_find(loneStart, 1, 42) == nil

var skippedOverrun = [1'u8, 255, 32]
doAssert mac_ie_find(addr skippedOverrun[0], 3, 32) == nil

var oui = [0x12'u8, 0x34, 0x56]
var shortDeclared = [221'u8, 0, 0x12, 0x34, 0x56]
let shortStart = cast[pointer](addr shortDeclared[0])
doAssert mac_vsie_find(shortStart, 2, addr oui[0], 3) == nil
doAssert diagnostics.len == 0

var repeated = [221'u8, 3, 0x12, 0x34, 0,
                221, 3, 0x12, 0x34, 0x56]
let repeatedStart = cast[pointer](addr repeated[0])
doAssert mac_vsie_find(repeatedStart, 10, addr oui[0], 3) ==
  cast[pointer](addr repeated[5])

var loneVendorId = [221'u8]
let loneVendorStart = cast[pointer](addr loneVendorId[0])
doAssert mac_vsie_find(loneVendorStart, 1, nil, 0) == nil
doAssert mac_vsie_find(loneVendorStart, 1, addr oui[0], 3) == nil
doAssert diagnostics.len == 0

var exactEnd = [1'u8, 0]
doAssert mac_vsie_find(addr exactEnd[0], 2, addr oui[0], 3) == nil
doAssert diagnostics.len == 0

var overrun = [1'u8, 9, 0]
doAssert mac_vsie_find(addr overrun[0], 3, addr oui[0], 3) == nil
doAssert diagnostics == @["--->>> addr != end\r\n"]

var shortPayload = [221'u8, 9, 0x12]
doAssert mac_vsie_find(addr shortPayload[0], 3, addr oui[0], 3) == nil
doAssert diagnostics.len == 2
''')

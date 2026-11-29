proc readBeaconSecurityIe(data: pointer; ie: ptr WifiWpaIe) {.noinline.} =
  let length = loadU8(data, MacInfoEltLenOff).uint + MacInfoEltInfoOff
  zero(ie, sizeof(WifiWpaIe).uint)
  discard wpa_parse_wpa_ie_wrapper(data, length.csize_t, ie)

proc rxHandleBeacon(ind, mgmt: pointer) =
  let length = loadU16(ind, ScanuLengthOff)
  if length < MgmtBeaconVariableOff.uint16: return
  let variable = ptrAt(mgmt, MgmtBeaconVariableOff)
  let varLen = (length - MgmtBeaconVariableOff.uint16).uint32
  let callback = snapshotCallback(cbBeacon)
  var indNew {.noinit.}: array[WifiBeaconEventSize.int, uint8]
  var parsed {.noinit.}: array[2, WifiWpaIe]
  var parsedLen = 0
  zero(addr indNew[0], indNew.len.uint)
  let ssid = firmware.mac_ie_find(variable, varLen, IeIdSsid)
  if ssid != nil:
    let ssidLen = loadU8(ssid, MacInfoEltLenOff)
    if ssidLen <= 32:
      copyMem(ptrAt(addr indNew[0], WifiBeaconSsidOff), ptrAt(ssid, MacInfoEltInfoOff.uint),
              ssidLen.uint)
      storeI32(addr indNew[0], WifiBeaconSsidLenOff, ssidLen.int32)
  let ds = firmware.mac_ie_find(variable, varLen, IeIdDsChannel)
  if ds != nil and loadU8(ds, MacInfoEltLenOff) in 1'u8 .. 32'u8:
    storeU8(addr indNew[0], WifiBeaconChannelOff, loadU8(ds, MacInfoEltInfoOff.uint))

  var ouiWps = [0x00'u8, 0x50'u8, 0xF2'u8, 0x04'u8]
  storeU8(addr indNew[0], WifiBeaconWpsOff,
          if firmware.mac_vsie_find(variable, varLen, addr ouiWps[0], 4) != nil: 1'u8 else: 0'u8)
  if firmware.mac_ie_find(variable, varLen, MacEltIdHtCapa) != nil:
    storeU32(addr indNew[0], WifiBeaconModeOff, WifiModeB or WifiModeG or WifiModeN24)
  elif firmware.mac_ie_find(variable, varLen, MacEltIdExtRates) != nil:
    storeU32(addr indNew[0], WifiBeaconModeOff, WifiModeB or WifiModeG)
  else:
    storeU32(addr indNew[0], WifiBeaconModeOff, WifiModeB)

  if (loadU16(mgmt, MgmtBeaconCapabOff) and WlanCapabilityPrivacy) != 0:
    let rsnAddr = firmware.mac_ie_find(variable, varLen, MacEltIdRsn)
    if rsnAddr != nil:
      readBeaconSecurityIe(rsnAddr, addr parsed[parsedLen])
      inc parsedLen
    var ouiWpa = [0x00'u8, 0x50'u8, 0xF2'u8, 0x01'u8]
    let wpaAddr = firmware.mac_vsie_find(variable, varLen, addr ouiWpa[0], 4)
    if wpaAddr != nil:
      readBeaconSecurityIe(wpaAddr, addr parsed[parsedLen])
      inc parsedLen
    setCipherFlags(addr indNew[0], addr parsed[0], parsedLen)
  else:
    storeU8(addr indNew[0], WifiBeaconAuthOff, AuthOpen)

  storeI8(addr indNew[0], WifiBeaconRssiOff, loadI8(ind, ScanuRssiOff))
  storeI8(addr indNew[0], WifiBeaconPpmAbsOff, loadI8(ind, ScanuPpmAbsOff))
  storeI8(addr indNew[0], WifiBeaconPpmRelOff, loadI8(ind, ScanuPpmRelOff))
  copyMem(ptrAt(addr indNew[0], WifiBeaconBssidOff), ptrAt(mgmt, MgmtBssidOff), 6)
  if claimCallback(cbBeacon, callback):
    callback.handler(callback.context, cast[ptr WifiEventBeacon](addr indNew[0]))

proc rxHandleProbeResp(ind, mgmt: pointer) =
  rxHandleBeacon(ind, mgmt)

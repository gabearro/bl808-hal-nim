proc connectCb(env, ind: pointer) {.cdecl.} =
  discard env
  lastStatusCode = loadU16(ind, WifiConnStatusOff).int32
  lastReasonCode = loadU16(ind, WifiConnReasonOff).int32
  stationChannel = 0
  if lastStatusCode == 0:
    let mhz = loadU16(ind, WifiConnCenterFreqOff)
    if mhz in 2412'u16..2472'u16 and (mhz - 2407) mod 5 == 0:
      stationChannel = ((mhz - 2407) div 5).uint8
    elif mhz == 2484:
      stationChannel = 14
  connectDone = lastStatusCode
  when defined(bl808WifiConnectCacheHint):
    scanCacheRecordConnectResult(ptrAt(ind, WifiConnBssidOff), lastStatusCode.uint16)

proc disconnectCb(env, ind: pointer) {.cdecl.} =
  discard env
  disconnectDone = 1
  connectDone = -1
  stationChannel = 0
  when defined(bl808WifiConnectCacheHint):
    scanCacheConnectPending = false
  if ind != nil:
    lastStatusCode = loadU16(ind, WifiDiscStatusOff).int32
    lastReasonCode = loadU16(ind, WifiDiscReasonOff).int32
  discard wifi_hosal_pm_post_event(cast[PmEvent](0), 1'u32, nil)

proc beaconCb(env, ind: pointer) {.cdecl.} =
  discard env
  scanDiagStore(ind)
  when defined(bl808WifiConnectCacheHint):
    scanCacheStore(ind)
  when defined(bl808WifiVerboseScan) or defined(bl808WifiScanTrace) or
      defined(bl808WifiNimFwDiag):
    vendorPutsRaw("[WIFI] scan item ch=")
    vendorPrintU32(if ind != nil: loadU8(ind, WifiBeaconChannelOff).uint32 else: 0, 10)
    vendorPutsRaw(" rssi=")
    if ind != nil and loadI8(ind, WifiBeaconRssiOff) < 0:
      vendorPutsRaw("-")
      vendorPrintU32(uint32(-loadI8(ind, WifiBeaconRssiOff).int), 10)
    else:
      vendorPrintU32(if ind != nil: loadI8(ind, WifiBeaconRssiOff).uint32 else: 0, 10)
    if ind != nil:
      vendorPutsRaw(" auth=")
      vendorPrintU32(loadU8(ind, WifiBeaconAuthOff).uint32, 10)
      vendorPutsRaw(" cipher=")
      vendorPrintU32(loadU8(ind, WifiBeaconCipherOff).uint32, 10)
      vendorPutsRaw(" ssid=")
      let ssidLenRaw = loadI32(ind, WifiBeaconSsidLenOff)
      let ssidLen =
        if ssidLenRaw < 0: 0
        elif ssidLenRaw > 32: 32
        else: ssidLenRaw
      var ssidByteIndex = 0
      while ssidByteIndex < ssidLen:
        let ch = loadU8(ind, WifiBeaconSsidOff + ssidByteIndex.uint)
        if ch >= 32'u8 and ch <= 126'u8:
          vendorPrintChar(ch.char)
        else:
          vendorPrintChar('.')
        inc ssidByteIndex
    vendorPutsRaw("\r\n")

proc eventCb(env, event: pointer) {.cdecl.} =
  discard env
  if event != nil and loadU32(event, 0) == WifiEventScanDone:
    inc scanDoneCount
    when not defined(bl808m0) or defined(bl808WifiVerboseScan) or
        defined(bl808WifiScanTrace) or defined(bl808WifiNimFwDiag):
      vendorPutsRaw("[WIFI] scan done\r\n")

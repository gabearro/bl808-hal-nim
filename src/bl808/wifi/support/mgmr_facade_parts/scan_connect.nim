const MgmrProgressLog = not defined(bl808m0) or
  defined(bl808WifiVerboseConnect) or defined(bl808WifiConnectTrace) or
  defined(bl808WifiNimFwDiag)

proc submitScan(): CpsFuture[cint] {.cps.} =
  let recovery = await wifi_mgmr_recover_terminal_connect_failure()
  if recovery != 0: return recovery
  var broadcastBssid: array[6, uint8]
  for bssidByteIndex in 0 ..< broadcastBssid.len:
    broadcastBssid[bssidByteIndex] = 0xff
  scanDoneCount = 0
  scanItemCount = 0
  scanConfirmationStatus = high(uint32) # No firmware confirmation yet.
  when defined(bl808WifiConnectCacheHint):
    scanCacheReset()
    scanCacheHintArmed = true
  let status = await bl_main_scan(cast[ptr Netif](ifaceNetif(staIface())), nil, 0,
                        cast[ptr MacAddr](addr broadcastBssid[0]), nil,
                        ScanActive, 0)
  when defined(bl808WifiConnectCacheHint):
    if status != 0: scanCacheHintArmed = false
  when MgmrProgressLog or defined(bl808WifiVerboseScan) or
      defined(bl808WifiScanTrace):
    vendorPutsRaw("[WIFI] scan start rc=")
    if status < 0:
      vendorPutsRaw("-")
      vendorPrintU32(uint32(-status), 10)
    else:
      vendorPrintU32(status.uint32, 10)
    vendorPutsRaw("\r\n")
  return status

proc wifi_mgmr_scan*(data: pointer; cb: ScanCompleteCb): CpsFuture[cint] {.cps.} =
  discard data
  when defined(bl808WifiConnectCacheHint):
    # Even a rejected new scan must not authorize pinning a previous result.
    scanCacheHintArmed = false
  var status: cint
  if not staEnabled:
    status = -1
  elif not beginStationControl():
    status = -16
  else:
    try:
      status = await submitScan()
    finally:
      endStationControl()
  when defined(bl808WifiDiagWarmScan):
    nimFwDbgWarmScanSubmitStatus = status
  return status

proc submitConnectRequest(network, passphrase, pmk: string; chanId, band: uint8;
                          mac: ptr uint8): CpsFuture[cint] =
  let ssid = network.cstring
  let psk = passphrase.cstring
  let ssidLen = c_strlen(ssid)
  let pskLen = if psk != nil: c_strlen(psk) else: 0.csize_t
  var freq = wifiChannelToFreq(chanId)
  nimfwDbgStaConnectFreq = freq.uint32 or (chanId.uint32 shl 16)
  var connectBssid: ptr uint8 = nil
  when defined(bl808WifiConnectCacheHint):
    var selectedBssid: array[6, uint8]
    var selectedChannel = 0'u8
    var selectedRssi = -128'i8
    connectBssid = if scannedBssidIsSpecific(mac): mac else: nil
    # The next admitted join consumes the explicit scan's optional hint.
    let mayPin = scanCacheHintArmed and scanDoneCount != 0 and scanConfirmationStatus == 0
    scanCacheHintArmed = false
    if mayPin and scanCacheFind(ssid, ssidLen, mac, chanId, addr selectedBssid,
                     addr selectedChannel, addr selectedRssi):
      when MgmrProgressLog:
        vendorPutsRaw("[WIFI] sta_connect cache hit\r\n")
      # Pin the join to the cache-selected BSSID. Letting the SM perform a
      # second SSID-only selection can make VIF/BSSID state diverge from the
      # auth frame target across retries when multiple APs share the SSID.
      connectBssid = addr selectedBssid[0]
      if freq == 0'u16:
        freq = wifiChannelToFreq(selectedChannel)
      nimfwDbgStaConnectFreq = freq.uint32 or (selectedChannel.uint32 shl 16)
    else:
      if not mayPin: scanCacheClearSelection()
      when MgmrProgressLog:
        vendorPutsRaw("[WIFI] sta_connect cache miss\r\n")
  connectDone = -1
  lastStatusCode = -1
  disconnectDone = 0
  const flags = WifiConnectDefault or WifiConnectPmfCapable
  when MgmrProgressLog:
    vendorPutsRaw("[WIFI] sta_connect dispatch\r\n")
  nimfwDbgStaConnectStage = 5
  if connectBssid != nil:
    nimfwDbgStaConnectBssidLo = loadU32(cast[pointer](connectBssid), 0)
    nimfwDbgStaConnectBssidHi = loadU16(cast[pointer](connectBssid), 4).uint32
  else:
    nimfwDbgStaConnectBssidLo = 0
    nimfwDbgStaConnectBssidHi = 0
  bl_main_connect(cast[ptr uint8](ssid), ssidLen.cint,
                           cast[ptr uint8](psk), pskLen.cint,
                           cast[ptr uint8](pmk.cstring), pmk.len.cint,
                           connectBssid, band, freq, flags)

proc submitConnect(network, passphrase, pmk: string; chanId, band: uint8; mac: ptr uint8): CpsFuture[cint] {.cps.} =
  nimfwDbgStaConnectStage = 1
  nimfwDbgStaConnectResult = 0xFFFF_FFFF'u32
  nimfwDbgStaConnectState = sm_state.uint32
  when MgmrProgressLog:
    vendorPutsRaw("[WIFI] sta_connect enter\r\n")
  nimfwDbgStaConnectStage = 2
  let recovery = await wifi_mgmr_recover_terminal_connect_failure(true)
  if recovery != 0:
    when MgmrProgressLog:
      vendorPutsRaw("[WIFI] sta_connect prepare fail\r\n")
    nimfwDbgStaConnectStage = 3
    nimfwDbgStaConnectState = sm_state.uint32
    nimfwDbgStaConnectResult = cast[uint32](recovery)
    return recovery
  when MgmrProgressLog:
    vendorPutsRaw("[WIFI] sta_connect prepare ok\r\n")
  nimfwDbgStaConnectStage = 4
  nimfwDbgStaConnectState = sm_state.uint32
  let status = await submitConnectRequest(network, passphrase, pmk, chanId, band, mac)
  if status != 0:
    when defined(bl808WifiConnectCacheHint):
      scanCacheConnectPending = false
    if connectDone < 0:
      connectDone = 8
      lastStatusCode = 8
      lastReasonCode = -1
  nimfwDbgStaConnectStage = 6
  nimfwDbgStaConnectResult = cast[uint32](status)
  nimfwDbgStaConnectState = sm_state.uint32
  when MgmrProgressLog:
    vendorPutsRaw("[WIFI] sta_connect dispatched\r\n")
  return status

proc wifi_mgmr_sta_connect*(ssid, password: string; channel: uint8; pmk = "";
                            mac: ptr uint8 = nil; band: uint8 = 0): CpsFuture[cint] {.cps.} =
  if not staEnabled or band != 0 or (channel != 0 and channel.cint > bl_msg_get_channel_nums()):
    return -1
  if not beginStationControl(): return -16
  var status: cint
  try:
    status = await submitConnect(ssid, password, pmk, channel, band, mac)
  finally:
    endStationControl()
  return status

proc wifi_mgmr_sta_disconnect*(): cint {.exportc, cdecl.} =
  if not staEnabled: return -1
  if not beginStationControl(): return -16
  defer: endStationControl()
  disconnectDone = 0
  result = bl_main_disconnect()

proc wifi_mgmr_sta_connect_abort*(): CpsFuture[cint] {.cps.} =
  if not staEnabled: return -1
  if not beginStationControl(): return -16
  disconnectDone = 0
  var status: cint
  try:
    status = await bl_main_request_connect_abort()
  finally:
    endStationControl()
  return status

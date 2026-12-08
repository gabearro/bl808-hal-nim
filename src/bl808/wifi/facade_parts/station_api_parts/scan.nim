proc wifiScanAsync*(timeoutMs: uint32 = 30_000): CpsFuture[uint32] {.cps.} =
  if staIface == nil:
    noteWifiScan(wifiScanUnavailable, 0'u32)
    return 0'u32
  if wifiScanFuture != nil and not wifiScanFuture.finished:
    raise newException(CatchableError, "WiFi scan already pending")
  let scanStartStatus = await wifi_mgmr_scan(addr staIface, nil)
  if scanStartStatus != 0:
    noteWifiScan(wifiScanSubmitRejected, cast[uint32](scanStartStatus))
    return 0'u32
  return await wifiBeginScanWait(timeoutMs)

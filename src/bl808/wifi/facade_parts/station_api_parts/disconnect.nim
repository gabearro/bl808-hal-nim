proc wifiWaitStaIdleAsync(timeoutMs: uint32 = 2_000): CpsFuture[WifiError] =
  if wifiNimFirmwareStaIdle():
    return completedLocalFuture(wifiOk)
  if wifiStaIdleFuture != nil and not wifiStaIdleFuture.finished:
    return wifiStaIdleFuture
  cancelWifiTimer(wifiStaIdleTimer)
  let fut = newLocalCpsFuture[WifiError]()
  wifiStaIdleFuture = fut
  if timeoutMs != 0'u32:
    wifiStaIdleTimer = addTimerMs(timeoutMs.uint64, proc() =
      completeWifiStaIdle(wifiFail)
    )
  wifiCompletePendingEvents()
  return fut

proc wifiIssueDisconnectAsync(timeoutMs: uint32 = 10_000): CpsFuture[WifiError] =
  cancelWifiTimer(wifiDisconnectTimer)
  let fut = newLocalCpsFuture[WifiError]()
  wifiDisconnectFuture = fut
  wifiDisconnectIssuePending = true
  wifiDisconnectIssueTimeoutMs = timeoutMs
  bl808_wifi_backend_signal_work()
  return fut

proc wifiDisconnectAsync*(timeoutMs: uint32 = 10_000): CpsFuture[WifiError] =
  if wifiDisconnectFuture != nil and not wifiDisconnectFuture.finished:
    return failedLocalFuture[WifiError](
      newException(CatchableError, "WiFi disconnect already pending"))
  if wifiNimFirmwareStaDisconnected():
    return completedLocalFuture(wifiOk)
  if wifiStaIdleFuture != nil and not wifiStaIdleFuture.finished:
    return failedLocalFuture[WifiError](
      newException(CatchableError, "WiFi disconnect already pending"))
  return wifiIssueDisconnectAsync(timeoutMs)

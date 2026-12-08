var wifiDisconnectCommand: CpsFuture[cint]

proc wifiCompletePendingEvents() =
  if wifiScanFuture != nil and not wifiScanFuture.finished and
      wifiBackendScanDone():
    noteWifiScan(wifiScanConfirmed, bl808_wifi_backend_scan_confirmation())
    completeWifiScan(wifiBackendScanCount())
  if wifiConnectFuture != nil and not wifiConnectFuture.finished and
      wifiBackendConnectDone():
    completeWifiConnect(if wifiBackendConnected(): wifiOk else: wifiFail)
  if wifiStaIdleFuture != nil and not wifiStaIdleFuture.finished and
      wifiNimFirmwareStaIdle():
    completeWifiStaIdle(wifiOk)
  if wifiDisconnectIssuePending and wifiDisconnectFuture != nil and
      not wifiDisconnectFuture.finished:
    let pending = wifiDisconnectFuture
    let timeout = wifiDisconnectIssueTimeoutMs
    wifiDisconnectIssuePending = false
    let command = wifiNimFirmwareIssueDisconnect()
    wifiDisconnectCommand = command
    command.addCallback(proc() =
      if wifiDisconnectCommand == command: wifiDisconnectCommand = nil
      if wifiDisconnectFuture != pending or pending.finished: return
      if command.hasError or command.read() != 0:
        completeWifiDisconnect(wifiFail)
      elif wifiNimFirmwareStaDisconnected():
        completeWifiDisconnect(wifiOk)
      else:
        if timeout != 0'u32:
          wifiDisconnectTimer = addTimerMs(
            timeout.uint64, proc() = completeWifiDisconnect(wifiFail))
        bl808_wifi_backend_signal_work())
    return
  if wifiDisconnectFuture != nil and not wifiDisconnectFuture.finished:
    if wifiDisconnectCommand == nil and wifiNimFirmwareStaDisconnected():
      completeWifiDisconnect(wifiOk)

proc wifiNimFirmwareStaIdle(): bool {.inline.} =
  sm_state == SmIdleState

proc wifiNimFirmwareStaDisconnected(): bool {.inline.} =
  not wifiBackendConnected() and wifiNimFirmwareStaIdle()

proc wifiNimFirmwareIssueDisconnect(): CpsFuture[cint] =
  let state = sm_state
  # The public waits still require both link-down and SM idle. Don't send a
  # new command for a teardown that already owns the station.
  if state == SmDisconnectingState:
    return completedLocalFuture(0.cint)
  if not wifiBackendConnected():
    if state == SmIdleState: return completedLocalFuture(0.cint)
    return wifiBackendStaConnectAbort()
  completedLocalFuture(wifiBackendStaDisconnect())

proc wifiNimFirmwarePruneScanCache(ssid: string) {.inline.} =
  wifi_nimfw_prune_scan_raw_cache_for_ssid(ssid.cstring, ssid.len.uint32)

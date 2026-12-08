proc wifiStartApAsync*(ssid, password: string,
                       channel: int = 1): CpsFuture[WifiError] {.cps.} =
  await yieldNow()
  let status = await wifi_mgmr_ap_start(ssid, password, 0, channel.cint)
  if status != 0: return wifiFail
  wifiApEnabled = true
  return wifiOk

proc wifiStopApAsync*(): CpsFuture[WifiError] {.cps.} =
  await yieldNow()
  let status = await wifi_mgmr_ap_stop()
  if status != 0: return wifiFail
  wifiApEnabled = false
  return wifiOk

proc wifiGetNetif*(): pointer =
  ## Get the lwIP netif for the STA interface.
  ## Cast to `ptr NetIf` in your lwIP bindings.
  wifi_mgmr_sta_netif_get()

when defined(bl808WifiNimFw):
  proc wifiGetApNetif*(): pointer =
    ## Returns the AP lwIP network interface while the AP is running.
    wifi_mgmr_ap_netif_get()

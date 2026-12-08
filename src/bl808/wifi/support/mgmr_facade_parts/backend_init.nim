proc wifiBackendBeginInit*(configuration: pointer): CpsFuture[cint] {.cps.} =
  let conf = cast[ptr WifiConf](configuration)
  var local: array[8, uint8]
  if wifiStarted: return 0
  bl808WifiBackendTrace("backend_init setup_bl_ops")
  setupBlOps()
  bl808WifiBackendTrace("backend_init setup_hosal")
  setupHosal()
  zero(addr staInterface, sizeof(WifiWlanIface).uint)
  zero(addr apInterface, sizeof(WifiWlanIface).uint)
  bl808WifiBackendTrace("backend_init country")
  zero(addr local[0], local.len.uint)
  local[0] = 'U'.uint8
  local[1] = 'S'.uint8
  if conf != nil and loadU8(conf, WifiConfCountryOff) != 0:
    local[0] = loadU8(conf, WifiConfCountryOff)
    local[1] = if loadU8(conf, WifiConfCountryOff + 1) != 0: loadU8(conf, WifiConfCountryOff + 1) else: 'S'.uint8
  bl808WifiBackendTrace("backend_init fw_start")
  if not bl808WifiBackendFwStart():
    hostPollEnabled = false
    return -1
  bl808WifiBackendTrace("backend_init bl606a0_wifi_init")
  hostPollEnabled = true
  let startup = await bl606a0_wifi_init(addr local[0])
  var status = startup
  if status == 0:
    bl808WifiBackendTrace("backend_init phy_up")
    status = await bl_main_phy_up()
  if status != 0: hostPollEnabled = false
  return status

proc wifiBackendFinishInit*(): bool =
  bl808WifiBackendTrace("backend_init mgmr_finalize")
  if wifi_mgmr_pm_ops_register() != 0 or wifi_mgmr_fw_affair_ops() != 0:
    hostPollEnabled = false
    return false
  wifiStarted = true
  discard bl_rx_sm_connect_ind_cb_register(nil, connectCb)
  discard bl_rx_sm_disconnect_ind_cb_register(nil, disconnectCb)
  discard bl_rx_beacon_ind_cb_register(nil, beaconCb)
  discard bl_rx_event_register(nil, eventCb)
  true

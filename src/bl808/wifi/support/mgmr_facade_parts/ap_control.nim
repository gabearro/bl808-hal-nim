proc wifiApReleaseInterface(): CpsFuture[cint] {.cps.} =
  let iface = apIface()
  let status = await bl_main_if_remove(BlVifAp.uint8)
  if status == 0:
    apRegistered = false
    wifiRemoveApNetif(cast[ptr Netif](ifaceNetif(iface)))

  return status

proc wifiApRegisterInterface(): CpsFuture[cint] {.cps.} =
  let iface = apIface()
  let netif = cast[ptr Netif](ifaceNetif(iface))
  var ip = 0x010BA8C0'u32 # 192.168.11.1 (pinned manager's default)
  var mask = 0x00FFFFFF'u32
  var gateway = 0'u32
  let address = cast[ptr Ip4Addr](addr ip)
  let netmask = cast[ptr Ip4Addr](addr mask)
  let gw = cast[ptr Ip4Addr](addr gateway)
  if netifapi_netif_add(netif, address, netmask, gw, nil,
                       bl606a0_wifi_netif_init, tcpip_input) != 0:
    return -1
  var mac: array[6, uint8]
  copyMem(addr mac[0], netifHwaddr(ifaceNetif(staIface())), 6)
  mac[5] = mac[5] xor 1'u8 # The shared BL808 MAC mask permits this bit.
  copyMem(netifHwaddr(netif), addr mac[0], 6)
  copyMem(ptrAt(iface, WifiIfaceMacOff), addr mac[0], 6)
  when defined(bl808WifiRealLwip):
    realNetifSetName(netif, 'a', 'p')
  else:
    storeU8(netif, NetifNameOff, 'a'.uint8)
    storeU8(netif, NetifNameOff + 1, 'p'.uint8)
    discard netifapi_netif_set_addr(netif, address, netmask, gw)
  var index: uint8
  let status = await bl_main_if_add(0, netif, addr index)
  if status != 0:
    wifiRemoveApNetif(netif)
    return status
  storeI32(iface, WifiIfaceModeOff, 1)
  storeU8(iface, WifiIfaceVifIndexOff, index)
  apRegistered = true
  return 0

proc startAp(network, password: string; hiddenSsid: cint; channel: cint): CpsFuture[cint] {.cps.} =
  if apEnabled: return -16
  if apRegistered:
    let removeStatus = await wifiApReleaseInterface()
    if removeStatus != 0: return removeStatus
  let registerStatus = await wifiApRegisterInterface()
  if registerStatus != 0: return registerStatus
  let status = await bl_main_apm_start(network.cstring, password.cstring, channel,
                                          hiddenSsid.uint8, WifiApBeaconInterval)
  if status != 0:
    discard await wifiApReleaseInterface()
    return status
  apEnabled = true
  let netif = cast[ptr Netif](ifaceNetif(apIface()))
  netif_set_up(netif)
  netif_set_link_up(netif)
  return 0

proc wifi_mgmr_ap_start*(ssid, password: string; hiddenSsid, channel: cint): CpsFuture[cint] {.cps.} =
  when defined(bl808WifiStationOnly):
    return -1
  if not staEnabled or channel <= 0 or channel > bl_msg_get_channel_nums(): return -1
  if not beginStationControl(): return -16
  var status: cint
  try:
    status = await startAp(ssid, password, hiddenSsid, channel)
  finally:
    endStationControl()
  return status

proc stopAp(): CpsFuture[cint] {.cps.} =
  if apEnabled:
    let status = await bl_main_apm_stop()
    if status != 0: return status
    apEnabled = false
    netif_set_link_down(cast[ptr Netif](ifaceNetif(apIface())))
  return await wifiApReleaseInterface()

proc wifi_mgmr_ap_stop*(): CpsFuture[cint] {.cps.} =
  when defined(bl808WifiStationOnly):
    return -1
  if not apRegistered: return -1
  if not beginStationControl(): return -16
  var status: cint
  try:
    status = await stopAp()
  finally:
    endStationControl()
  return status

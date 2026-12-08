proc bl_main_denoise*(mode: cint): CpsFuture[cint] =
  bl_send_mm_denoise_req(hwPtr(), mode)

proc bl_main_monitor*(): CpsFuture[cint] {.cps.} =
  discard await bl_send_monitor_enable(hwPtr(), nil)
  return 0

proc bl_main_monitor_disable*(): CpsFuture[cint] {.cps.} =
  discard await bl_send_monitor_disable(hwPtr(), nil)
  return 0

proc bl_main_phy_up*(): CpsFuture[cint] =
  bl_send_start(hwPtr())

proc bl_main_channel_set*(channel: cint): CpsFuture[cint] {.cps.} =
  discard await bl_send_channel_set_req(hwPtr(), channel)
  return 0

proc bl_main_monitor_channel_set*(channel, use40Mhz: cint): CpsFuture[cint] {.cps.} =
  discard await bl_send_monitor_channel_set(hwPtr(), nil,
                                      channel, use40Mhz)
  return 0

proc bl_main_beacon_interval_set*(beaconInt: uint16): CpsFuture[cint] {.cps.} =
  discard await bl_send_beacon_interval_set(hwPtr(), nil, beaconInt)
  return 0

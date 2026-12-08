proc bl606a0_wifi_init*(configuration: pointer): CpsFuture[cint] =
  let conf = cast[ptr WifiConfC](configuration)
  trace("wifi init")
  var mac: array[6, uint8]
  discard bl_wifi_mac_addr_get(addr mac[0])
  setHostname(addr mac[0])

  if conf != nil:
    bl_msg_update_channel_cfg(cast[cstring](addr conf.country_code[0]))
  else:
    bl_msg_update_channel_cfg("US")

  discard bl_wifi_clock_enable()
  bl606a0StaHw = nil
  bl_main_rtthread_start(addr bl606a0StaHw)

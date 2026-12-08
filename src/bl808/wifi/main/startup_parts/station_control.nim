proc bl_cfg80211_connect*(blHw: ptr BlHw; sme: ptr Cfg80211ConnectParams): CpsFuture[cint] {.cps.} =
  var cfm: array[SizeSmConnectCfm, uint8]
  zero(addr cfm[0], cfm.len)
  let status = await bl_send_sm_connect_req(blHw, sme, cast[ptr SmConnectCfm](addr cfm[0]))
  if status != 0:
    return status
  case loadU8(addr cfm[0], SmConnectStatusOff)
  of CoOk:
    return 0
  of CoBusy:
    return -Einprogress
  of CoOpInProgress:
    return -Ealready
  else:
    return -Eio

proc bl_cfg80211_disconnect*(blHw: ptr BlHw): cint {.exportc, cdecl.} =
  bl_send_sm_disconnect_req(blHw)

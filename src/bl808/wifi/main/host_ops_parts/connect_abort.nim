proc bl_main_connect_abort*(status: ptr uint8): CpsFuture[cint] {.cps.} =
  if status == nil: return -1
  var cfm: array[SizeSmAbortCfm, uint8]
  zero(addr cfm[0], cfm.len)
  let rc = await bl_send_sm_connect_abort_req(hwPtr(), cast[ptr SmAbortCfm](addr cfm[0]))
  if rc != 0:
    return rc
  status[] = loadU8(addr cfm[0], SmAbortStatusOff)
  return 0

proc bl_main_request_connect_abort*(): CpsFuture[cint] =
  # The station manager uses the transport result and the subsequent SM state.
  bl_send_sm_connect_abort_req(hwPtr(), nil)

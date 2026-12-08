proc bl_send_apm_stop_req*(blHw: pointer; vifIdx: uint8): CpsFuture[cint] =
  when defined(bl808WifiStationOnly):
    return completedLocalFuture(-1.cint)
  sendByteRequest(blHw, APM_STOP_REQ, TASK_APM, SizeApmStopReq,
                  0, vifIdx, APM_STOP_CFM)

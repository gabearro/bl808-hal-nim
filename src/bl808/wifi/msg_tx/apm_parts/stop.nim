proc bl_send_apm_stop_req*(blHw: ptr BlHw; vifIdx: uint8): cint {.exportc, cdecl.} =
  when defined(bl808WifiStationOnly):
    return -1
  sendByteRequest(blHw, APM_STOP_REQ, TASK_APM, SizeApmStopReq,
                  0, vifIdx, APM_STOP_CFM)

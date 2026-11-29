proc bl_send_apm_conf_max_sta_req*(blHw: ptr BlHw; maxStaSupported: uint8): cint
    {.exportc, cdecl.} =
  when defined(bl808WifiStationOnly):
    return -1
  sendByteRequest(blHw, APM_CONF_MAX_STA_REQ, TASK_APM, SizeApmConfMaxStaReq,
                  0, maxStaSupported, APM_CONF_MAX_STA_CFM)

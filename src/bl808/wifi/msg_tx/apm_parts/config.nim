proc bl_send_apm_conf_max_sta_req*(blHw: pointer; maxStaSupported: uint8): CpsFuture[cint] =
  when defined(bl808WifiStationOnly):
    return completedLocalFuture(-1.cint)
  sendByteRequest(blHw, APM_CONF_MAX_STA_REQ, TASK_APM, SizeApmConfMaxStaReq,
                  0, maxStaSupported, APM_CONF_MAX_STA_CFM)

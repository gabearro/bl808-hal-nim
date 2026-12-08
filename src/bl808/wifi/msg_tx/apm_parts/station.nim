proc bl_send_apm_sta_del_req*(blHw: pointer; cfm: pointer;
                              staIdx, vifIdx: uint8): CpsFuture[cint] =
  when defined(bl808WifiStationOnly):
    return completedLocalFuture(-1.cint)
  let req = blMsgZalloc(APM_STA_DEL_REQ, TASK_APM, DRV_TASK_ID, SizeApmStaDelReq)
  if req == nil: return completedLocalFuture(-Enomem.cint)
  storeU8(req, 0, vifIdx)
  storeU8(req, 1, staIdx)
  blSendMsgAsync(blHw, req, 1, APM_STA_DEL_CFM, cfm)

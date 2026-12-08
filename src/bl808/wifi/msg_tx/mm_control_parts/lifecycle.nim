proc bl_send_reset*(blHw: pointer): CpsFuture[cint] =
  sendEmpty(blHw, MM_RESET_REQ, TASK_MM, 1, MM_RESET_CFM, nil)

proc bl_send_version_req*(blHw: pointer; cfm: pointer): CpsFuture[cint] =
  sendEmpty(blHw, MM_VERSION_REQ, TASK_MM, 1, MM_VERSION_CFM, cfm)

proc bl_send_start*(blHw: pointer): CpsFuture[cint] =
  let req = blMsgZalloc(MM_START_REQ, TASK_MM, DRV_TASK_ID, SizeMmStartReq)
  if req == nil: return completedLocalFuture(-Enomem.cint)
  let modp = loadPtr(cast[pointer](blHw), BlHwModParamsOff)
  storeU32(req, MmStartPhyCfgOff, 1)
  if modp != nil:
    storeU32(req, MmStartUapsdTimeoutOff, loadI32(modp, BlModParamsUapsdTimeoutOff).uint32)
    storeU16(req, MmStartLpClkAccuracyOff, loadI32(modp, BlModParamsLpClkPpmOff).uint16)
  blSendMsgAsync(blHw, req, 1, MM_START_CFM, nil)

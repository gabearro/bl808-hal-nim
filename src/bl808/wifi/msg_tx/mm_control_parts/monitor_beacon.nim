proc bl_send_monitor_enable*(blHw: pointer; cfm: pointer): CpsFuture[cint] =
  let req = blMsgZalloc(MM_MONITOR_REQ, TASK_MM, DRV_TASK_ID, SizeMmMonitorReq)
  if req == nil: return completedLocalFuture(-Enomem.cint)
  storeU32(req, 0, 1'u32)
  blSendMsgAsync(blHw, req, 1, MM_MONITOR_CFM, cfm)

proc bl_send_monitor_disable*(blHw: pointer; cfm: pointer): CpsFuture[cint] =
  let req = blMsgZalloc(MM_MONITOR_REQ, TASK_MM, DRV_TASK_ID, SizeMmMonitorReq)
  if req == nil: return completedLocalFuture(-Enomem.cint)
  storeU32(req, 0, 0'u32)
  blSendMsgAsync(blHw, req, 1, MM_MONITOR_CFM, cfm)

proc bl_send_beacon_interval_set*(blHw: pointer; cfm: pointer;
                                  beaconInt: uint16): CpsFuture[cint] =
  let req = blMsgZalloc(MM_SET_BEACON_INT_REQ, TASK_MM, DRV_TASK_ID, SizeMmBeaconIntReq)
  if req == nil: return completedLocalFuture(-Enomem.cint)
  storeU16(req, 0, beaconInt)
  blSendMsgAsync(blHw, req, 1, MM_SET_BEACON_INT_CFM, cfm)

proc bl_send_monitor_channel_set*(blHw: pointer; cfm: pointer;
                                  channel, use40Mhz: cint): CpsFuture[cint] =
  let req = blMsgZalloc(MM_MONITOR_CHANNEL_REQ, TASK_MM, DRV_TASK_ID,
                        SizeMmMonitorChannelReq)
  if req == nil: return completedLocalFuture(-Enomem.cint)
  storeU16(req, 0, phy_channel_to_freq(PHY_BAND_2G4, channel))
  blSendMsgAsync(blHw, req, 1, MM_MONITOR_CHANNEL_CFM, cfm)

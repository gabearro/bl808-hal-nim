proc cfg80211_init(blHw: ptr BlHw): CpsFuture[cint] {.cps.} =
  if blHw == nil: return -1
  let blHwStorage = cast[pointer](blHw)
  initListHead(blHwStorage, BlHwVifsOff)
  storePtr(blHwStorage, BlHwModParamsOff, cast[pointer](addr bl_mod_params))

  let platformStatus = bl_platform_on(blHw)
  if platformStatus != 0: return platformStatus
  ipc_host_enable_irq(loadPtr(blHwStorage, BlHwIpcEnvOff), IpcIrqE2aAll)
  discard bl_wifi_enable_irq()

  let resetStatus = await bl_send_reset(blHw)
  if resetStatus != 0: return resetStatus
  await sleepMs(5)

  let versionStatus = await bl_send_version_req(blHw, nil)
  if versionStatus != 0: return versionStatus
  let paramsStatus = bl_handle_dynparams(blHw)
  if paramsStatus != 0: return paramsStatus
  let configStatus = await bl_send_me_config_req(blHw)
  if configStatus != 0: return configStatus
  return await bl_send_me_chan_config_req(blHw)

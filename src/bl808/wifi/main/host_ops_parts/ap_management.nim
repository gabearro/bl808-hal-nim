proc bl_main_apm_start*(ssid, password: cstring; channel: cint; hiddenSsid: uint8;
                        bcnInt: uint16): CpsFuture[cint] {.cps.} =
  when defined(bl808WifiStationOnly):
    return -1
  var cfm: array[SizeApmStartCfm, uint8]
  let apVif = vifAt(BlVifAp)
  if loadU8(apVif, BlVifUpOff) == 0: return -Eio
  let firmwareIndex = loadU8(apVif, BlVifVifIdxOff)
  cfm[0] = 0xFF
  when defined(bl808WifiApHttpSmoke):
    nimfwApHostResult[4] = regRead(ClicMtimeBase)
  let status = await bl_send_apm_start_req(hwPtr(), cast[ptr ApmStartCfm](addr cfm[0]), ssid, password,
                                 channel, firmwareIndex, hiddenSsid, bcnInt)
  when defined(bl808WifiApHttpSmoke):
    nimfwApHostResult[5] = regRead(ClicMtimeBase)
    nimfwApHostResult[2] = cast[uint32](status)
    nimfwApHostResult[3] = 0x10000'u32 or cfm[0].uint32 or (cfm[1].uint32 shl 8)
    nimfw_ap_snapshot()
  if status != 0: return status
  if loadU8(addr cfm[0], ApmStartStatusOff) != CoOk or
      loadU8(addr cfm[0], ApmStartVifIdxOff) != firmwareIndex:
    return -Eio
  let bcmcIdx = loadU8(addr cfm[0], ApmStartBcmcIdxOff)
  if bcmcIdx.uint < NxRemoteStaStoreMax:
    storeU8(apVif, BlVifFixedStaIdxOff, bcmcIdx)
    let sta = staAt(bcmcIdx.uint)
    storeU8(sta, BlStaVifIdxOff, BlVifAp.uint8)
    storeU8(sta, BlStaStaIdxOff, bcmcIdx)
    storeU8(sta, BlStaQosOff, 1'u8)
  return 0

proc bl_main_apm_stop*(): CpsFuture[cint] {.cps.} =
  when defined(bl808WifiStationOnly):
    return -1
  let apVif = vifAt(BlVifAp)
  if loadU8(apVif, BlVifUpOff) == 0: return -Eio
  return await bl_send_apm_stop_req(hwPtr(), loadU8(apVif, BlVifVifIdxOff))

proc bl_main_apm_sta_cnt_get*(staCnt: ptr uint8): cint {.exportc, cdecl.} =
  when defined(bl808WifiStationOnly):
    return -1
  if staCnt == nil:
    return -1
  staCnt[] = NxRemoteStaStoreMax.uint8
  0

proc bl_main_apm_sta_info_get*(apmStaInfo: pointer; idx: uint8): cint {.exportc, cdecl.} =
  when defined(bl808WifiStationOnly):
    return -1
  if apmStaInfo == nil or idx.uint >= NxRemoteStaStoreMax:
    return -1
  let sta = staAt(idx.uint)
  if loadU8(sta, BlStaIsUsedOff) == 0'u8:
    return 0
  storeU8(apmStaInfo, ApmInfoStaIdxOff, loadU8(sta, BlStaStaIdxOff))
  storeU8(apmStaInfo, ApmInfoIsUsedOff, loadU8(sta, BlStaIsUsedOff))
  discard c_memcpy(ptrAt(apmStaInfo, ApmInfoStaMacOff), ptrAt(sta, BlStaAddrOff), 6)
  storeU32(apmStaInfo, ApmInfoTsfhiOff, loadU32(sta, BlStaTsfhiOff))
  storeU32(apmStaInfo, ApmInfoTsfloOff, loadU32(sta, BlStaTsfloOff))
  storeI32(apmStaInfo, ApmInfoRssiOff, loadI8(sta, BlStaRssiOff).int32)
  storeU8(apmStaInfo, ApmInfoRateOff, loadU8(sta, BlStaRateOff))
  0

proc bl_main_apm_sta_delete*(staIdx: uint8): CpsFuture[cint] {.cps.} =
  when defined(bl808WifiStationOnly):
    return -1
  if staIdx.uint >= NxRemoteStaStoreMax:
    return -1
  let sta = staAt(staIdx.uint)
  let vifIdx = loadU8(sta, BlStaVifIdxOff)
  if vifIdx.uint >= NxVirtDevMax:
    return -1
  var cfm: array[SizeApmStaDelCfm, uint8]
  zero(addr cfm[0], cfm.len)
  let status = await bl_send_apm_sta_del_req(hwPtr(), cast[ptr ApmStaDelCfm](addr cfm[0]), staIdx,
                                  loadU8(vifAt(vifIdx.uint), BlVifVifIdxOff))
  if status != 0: return status
  if loadU8(addr cfm[0], ApmStaDelStatusOff) != 0'u8:
    return -1
  zero(sta, BlStaSize.int)
  return 0

proc bl_main_apm_remove_all_sta*(): CpsFuture[cint] {.cps.} =
  when defined(bl808WifiStationOnly):
    return -1
  for remoteStaStoreIndex in 0'u ..< NxRemoteStaStoreMax:
    if loadU8(staAt(remoteStaStoreIndex), BlStaIsUsedOff) == 1'u8:
      discard await bl_main_apm_sta_delete(remoteStaStoreIndex.uint8)
  return 0

proc bl_main_conf_max_sta*(maxStaSupported: uint8): CpsFuture[cint] {.cps.} =
  when defined(bl808WifiStationOnly):
    return -1
  return await bl_send_apm_conf_max_sta_req(hwPtr(), maxStaSupported)

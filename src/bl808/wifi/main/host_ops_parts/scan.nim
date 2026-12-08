proc bl_main_scan*(netifRaw: pointer; fixedChannels: ptr uint16; channelNum: uint16;
                   bssid, ssid: pointer; scanMode: uint8;
                   durationScan: uint32): CpsFuture[cint] =
  let netif = cast[ptr Netif](netifRaw)
  if netif == nil:
    return completedLocalFuture(-1.cint)
  if channelNum != 0 and bl_get_fixed_channels_is_valid(fixedChannels, channelNum) == 0:
    return completedLocalFuture(-22.cint) # EINVAL
  var scanu: array[SizeScanuPara, uint8]
  zero(addr scanu[0], scanu.len)
  if channelNum != 0:
    storePtr(addr scanu[0], ScanChannelsOff, cast[pointer](fixedChannels))
  storeU16(addr scanu[0], ScanChannelNumOff, channelNum)
  storePtr(addr scanu[0], ScanBssidOff, cast[pointer](bssid))
  storePtr(addr scanu[0], ScanSsidOff, cast[pointer](ssid))
  storePtr(addr scanu[0], ScanMacOff, cast[pointer](netifHwaddr(netif)))
  storeU8(addr scanu[0], ScanModeOff, scanMode)
  storeU32(addr scanu[0], ScanDurationOff, durationScan)

  bl_send_scanu_req(hwPtr(), cast[ptr ScanuPara](addr scanu[0]))

const WifiDhcpLegacyFirst {.booldefine.} = false

proc txlConfigureDhcpFallback(desc: ptr HostTxDescView;
    rate: ptr HostTxRateTemplateView; ackControl: uint32) =
  let (frame, length) = txlHostIpv4Packet(desc)
  let dhcp = parseDhcpWire(frame, length, length, false)
  if dhcp.kind notin [1'u8, 3'u8] or
      not txlCanPromoteLegacyFallback(desc, rate, ackControl, primary = WifiDhcpLegacyFirst):
    return
  when WifiDhcpLegacyFirst:
    txlUseLegacyPrimary(rate)
  else:
    txlPromoteLegacyFallback(rate)

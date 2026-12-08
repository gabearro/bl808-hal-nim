proc txlConfigureTcpFallback(desc: ptr HostTxDescView;
    rate: ptr HostTxRateTemplateView; ackControl: uint32) =
  if not txlCanPromoteLegacyFallback(desc, rate, ackControl): return
  let packet = txlObserveTcpHostPacket(desc)
  if (packet.lengthId and 0xFFFF) == 0:
    return
  logTcpPath(packet, tcpTxFallbackChoice, rate.retryRateControl0)
  if tcpPathFallbackTreatment(packet):
    txlPromoteLegacyFallback(rate)

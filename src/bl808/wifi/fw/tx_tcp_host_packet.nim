proc txlObserveTcpHostPacket(desc: ptr HostTxDescView): TcpPathPacket =
  let (frame, length) = txlHostIpv4Packet(desc)
  let packet = observeTcpPath(frame, length, length)
  if (packet.ports and 0xFFFF) == WifiTcpPathPort.uint32 and
      packet.ports shr 16 notin [0'u32, WifiTcpPathPort.uint32]:
    return packet

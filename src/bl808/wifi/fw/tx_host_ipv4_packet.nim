proc txlHostIpv4Packet(desc: ptr HostTxDescView): tuple[frame: pointer; len: uint] =
  if txlHostSlot(desc) < 0:
    return
  # txPush places the payload after the ownership word, host encapsulation
  # and Ethernet header. Validate the slot before accessing the header.
  const
    ethernetLength = 14'u
    ipv4Offset = 4'u + 48'u + ethernetLength
    packetSize = when defined(bl808WifiSplitTxSlots): hostIpc.SharedTxbufSize
                 else: SharedTxbufSize
  let ip = desc.bufferPtrs[0].uint
  let length = desc.bufferLens[0].uint
  if ip < ipv4Offset or length != desc.seqPassthrough.uint or
      length > packetSize - ipv4Offset:
    return
  when defined(bl808WifiSplitTxSlots):
    if not hostIpc.ipcHostTxPacketInPool(addr ipcSharedEnv[0], cast[pointer](ip - ipv4Offset)):
      return
  else:
    let pool = cast[uint](addr ipcSharedEnv[0]) + SharedTxbufOff
    if ip < pool: return
    let slotOffset = ip - pool
    if slotOffset div packetSize >= txRateSampleTag.len.uint or
        slotOffset mod packetSize != ipv4Offset:
      return
  (cast[pointer](ip - ethernetLength), length + ethernetLength)

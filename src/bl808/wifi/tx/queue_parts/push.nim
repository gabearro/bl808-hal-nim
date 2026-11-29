const TxCopyQuantum = 256'u16

proc txCopyPbuf(txBuffer, source: pointer; mayYield: bool; saved: uint32;
                scope: var hostIpc.IpcHostDispatchScope): bool =
  # Each chunk owns the reserved buffer until either publication or IPC reset.
  # A reset between chunks can recycle its address, so recheck before writing.
  let target = txbufHostBuf(txBuffer)
  var chainedPbuf = source
  var offset = PbufLinkEncapsulationHlen
  var targetOffset = offset
  while chainedPbuf != nil:
    let pbuf = pbufView(chainedPbuf)
    while offset < pbuf.len:
      let count = min(TxCopyQuantum, pbuf.len - offset)
      copyMem(bufferAt(target, targetOffset.uint),
              bufferAt(pbuf.payload, offset.uint), count.uint)
      offset += count
      targetOffset += count
      if mayYield and (offset < pbuf.len or pbuf.next != nil):
        hostIpc.ipcHostIrqRestore(saved)
        discard hostIpc.ipcHostIrqSave()
        if not hostIpc.ipcHostDispatchCurrent(scope, hwView().ipcEnv):
          return false
    offset = 0
    chainedPbuf = pbuf.next
  true

proc txPush(station, hostTxDescStorage, txBuffer, txHeaderPtr: pointer) =
  # The caller owns the descriptor and buffer until publication with IRQs masked.
  zero(txdescHostPad(hostTxDescStorage), 208)
  let txPayloadStorage = txbufHostBuf(txBuffer)
  let stationState = staView(station)
  let hostTxDesc = txdescUpperHost(hostTxDescStorage)
  let ethernetHeader = ethernetHeaderAt(bufferAt(txPayloadStorage, PbufLinkEncapsulationHlen.uint))
  copyMem(addr hostTxDesc.ethDest[0], addr ethernetHeader.dst[0], EthAlen)
  copyMem(addr hostTxDesc.ethSrc[0], addr ethernetHeader.src[0], EthAlen)
  hostTxDesc.ethertype = ethernetHeader.ethertype
  hostTxDesc.vifType = txHdrVifType(txHeaderPtr)
  hostTxDesc.packetLen = txHdrLen(txHeaderPtr) - LinkOffsetLen
  hostTxDesc.vifIdx = vifView(staVif(station)).vifIdx
  hostTxDesc.staId = stationState.staIdx
  hostTxDesc.tid = if stationState.qos != 0'u8: 0'u8 else: 0xff'u8
  hostTxDesc.packetAddr = 0x1111_1111'u32
  hostTxDesc.flags = 0

  var pushedTxHeaderPtr = txHeaderPtr
  if txHdrView(txHeaderPtr).pbuf != txBuffer:
    let targetPayloadAlignOffset = alignPads(txPayloadStorage)
    pushedTxHeaderPtr = bufferAt(txPayloadStorage, targetPayloadAlignOffset.uint)
    copyMem(pushedTxHeaderPtr, txHeaderPtr, TxHdrSize)
    txHdrView(pushedTxHeaderPtr).pbuf = txBuffer

  hostTxDesc.pbufChainedPtr = cast[uint](bufferAt(txPayloadStorage, LinkOffsetLen.uint)).uint32
  hostTxDesc.pbufChainedLen = (txHdrLen(pushedTxHeaderPtr) - LinkOffsetLen).uint32
  hostTxDesc.statusAddr = cast[uint](addr txHdrView(pushedTxHeaderPtr).status).uint32
  hostTxDesc.pbufAddr = cast[uint](txBuffer).uint32
  ipc_host_txdesc_push(hwView().ipcEnv, txBuffer)

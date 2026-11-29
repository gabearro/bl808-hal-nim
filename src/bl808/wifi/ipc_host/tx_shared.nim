when defined(bl808WifiSplitTxSlots):
  proc txFreePacketWord(): int =
    for index, word in txPacketFree:
      if word != 0:
        return index
    -1
else:
  proc txFreePacket(txbuf: pointer): pointer =
    for txBufferSlotIndex in 0'u ..< NxTxDescCnt.uint:
      let txBufferSlot = ptrAt(txbuf, txBufferSlotIndex * SharedTxbufSize)
      if loadU32(txBufferSlot, 0) == 0'u32:
        return txBufferSlot

proc ipc_host_txbuf_get*(env: pointer): pointer {.exportc, cdecl.} =
  if env == nil:
    return nil
  let saved = ipcHostIrqSave()
  defer: ipcHostIrqRestore(saved)
  when defined(bl808WifiSplitTxSlots):
    if env != txDmaEnv: return nil
    let word = txFreePacketWord()
    if word < 0:
      inc txPacketPoolStalls
      return nil
    let bit = firstSetBit(txPacketFree[word]) - 1
    txPacketFree[word] = txPacketFree[word] and not (1'u32 shl bit)
    result = txPacketAt(word * 32 + bit)
    when defined(radioProfiler):
      inc txPacketsInUse
      txPacketPeak = max(txPacketPeak, txPacketsInUse)
    storeU32(result, 0, 1'u32)
  else:
    let txbuf = loadPtr(env, EnvTxbufOff)
    if txbuf == nil: return nil
    result = txFreePacket(txbuf)
    if result != nil: storeU32(result, 0, 1'u32)

when WifiTxAdaptiveAirtime:
  proc ipcHostTxAirtimeResources*(env: pointer; needsPacket: bool): bool =
    ## Probe without consuming a credit or updating the stall counters.
    if txDmaFree == 0 or listPick(loadPtr(env, EnvListFreeOff)) == nil:
      return false
    if not needsPacket: return true
    env == txDmaEnv and txFreePacketWord() >= 0

proc ipc_host_txbuf_free*(txBufferSlot: pointer) {.exportc, cdecl.} =
  if txBufferSlot == nil: return
  let saved = ipcHostIrqSave()
  defer: ipcHostIrqRestore(saved)
  when defined(bl808WifiSplitTxSlots):
    let index = txPacketIndex(txBufferSlot)
    if index < 0: return
    let word = index shr 5
    let mask = 1'u32 shl (index and 31)
    if (txPacketFree[word] and mask) != 0: return
    txPacketFree[word] = txPacketFree[word] or mask
    when defined(radioProfiler):
      txSetPacketRetry(index, false)
      dec txPacketsInUse
  else:
    if loadU32(txBufferSlot, 0) == 0'u32: return
  storeU32(txBufferSlot, 0, 0'u32)
  inc ipcHostTxResources.releases

proc ipc_host_txdesc_get*(env: pointer): pointer {.exportc, cdecl.} =
  if env == nil:
    inc nimFwDbgIpcHostTxDescGetNil
    return nil
  result = listPick(loadPtr(env, EnvListFreeOff))
  when defined(bl808WifiSplitTxSlots):
    if result != nil:
      if txDmaFree == 0:
        inc txDmaPoolStalls
        result = nil
      else:
        result = txDmaRecordAt(firstSetBit(txDmaFree) - 1)
  if result == nil:
    inc nimFwDbgIpcHostTxDescGetNil

proc ipc_host_txdesc_left*(env: pointer; queueIdx, userPos: cint): cint {.exportc, cdecl.} =
  discard queueIdx
  discard userPos
  if env == nil:
    return 0
  let saved = ipcHostIrqSave()
  defer: ipcHostIrqRestore(saved)
  let freeList = loadPtr(env, EnvListFreeOff)
  if freeList == nil:
    return 0
  var current = loadPtr(freeList, 0)
  var last: pointer
  const hostSlots = (when defined(bl808WifiSplitTxSlots): WifiTxHostSlotCount
                     else: NxTxDescCnt.int)
  while current != nil and result < hostSlots.cint:
    inc result
    last = current
    current = loadPtr(current, 0)
  if current != nil or loadPtr(freeList, 4) != last:
    return 0
  when defined(bl808WifiSplitTxSlots):
    result = min(result, countSetBits(txDmaFree).cint)

proc ipc_host_txdesc_push*(env, hostId: pointer) {.exportc, cdecl.} =
  inc nimFwDbgIpcTxPushEnter
  if env == nil:
    inc nimFwDbgIpcTxPushEnvNil
    return
  let saved = ipcHostIrqSave()
  defer: ipcHostIrqRestore(saved)
  let freeList = loadPtr(env, EnvListFreeOff)
  nimFwDbgIpcFreeHead = cast[uint32](cast[uint](listPick(freeList)))
  when defined(bl808WifiSplitTxSlots):
    if txDmaFree == 0:
      inc nimFwDbgIpcTxPushPopNil
      return
  let credit = listPopFront(freeList)
  if credit == nil:
    inc nimFwDbgIpcTxPushPopNil
    return
  when defined(bl808WifiSplitTxSlots):
    # txPush prepared the free record under this same IRQ lock.
    let index = firstSetBit(txDmaFree) - 1
    let txdesc = txDmaRecordAt(index)
    txDmaCredit[index] = credit
    txDmaFree = txDmaFree and not (1'u32 shl index)
    txDmaPeak = max(txDmaPeak, (WifiTxDmaRecordCount - countSetBits(txDmaFree)).uint32)
  else:
    let txdesc = credit
  inc nimFwDbgIpcHostTxDescPush
  storeU32(txdesc, TxdescHostReadyOff, 0xffff_ffff'u32)
  storePtr(txdesc, TxdescHostHostIdOff, hostId)
  listPushBack(loadPtr(env, EnvListOngoingOff), txdesc)
  regWrite(IpcApp2EmbTrigger, 1'u32 shl IpcIrqA2eTxDescFirstBit)

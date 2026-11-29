# Host slots are submission credits. DMA records keep the
# full wrapper layout because the lower MAC builds headers and links in it.
# Reuse the fixed IPC wrappers as DMA records. Additional records and their
# packets are on the same Wi-Fi SRAM bus as the original IPC storage.
when defined(bl808m0):
  {.pragma: wifiTxDma, codegenDecl: "$# $# __attribute__((section(\".wifibss.tx_dma\"), aligned(16)))".}
else:
  {.pragma: wifiTxDma, align: 16.}

const
  TxDmaAllFree = high(uint32) shr (32 - WifiTxDmaRecordCount)
  SharedTxDmaRecords = min(WifiTxDmaRecordCount, NxTxDescCnt.int)
  ExtraTxDmaRecords = WifiTxDmaRecordCount - SharedTxDmaRecords
  ExtraTxPacketBuffers = WifiTxPacketBufferCount - NxTxDescCnt.int
  TxPacketBitmapWords = (WifiTxPacketBufferCount + 31) div 32
  TxPacketTailMask = high(uint32) shr ((32 - WifiTxPacketBufferCount mod 32) mod 32)

static:
  doAssert SharedTxdescHostSize mod 4 == 0
  doAssert SharedTxbufSize mod 4 == 0

var
  extraTxDmaRecords {.wifiTxDma.}: array[ExtraTxDmaRecords,
    array[(SharedTxdescHostSize div 4).int, uint32]]
  extraTxPackets {.wifiTxDma.}: array[ExtraTxPacketBuffers,
    array[(SharedTxbufSize div 4).int, uint32]]
  txDmaFree: uint32
  # A nil credit means the host slot was already returned on primary DONE.
  txDmaCredit: array[WifiTxDmaRecordCount, pointer]
  txHostCredits: array[WifiTxHostSlotCount, pointer]
  txDmaEnv: pointer
  txDmaSharedRecords: pointer
  txSharedPackets: pointer
  txPacketFree: array[TxPacketBitmapWords, uint32]
  txHostDoneReturns {.exportc: "nimfw_dbg_tx_host_done_returns".}: uint32
  txHostLinkedDoneReturns {.exportc: "nimfw_dbg_tx_host_linked_done_returns".}: uint32
  txDmaPoolStalls {.exportc: "nimfw_dbg_tx_dma_pool_stalls".}: uint32
  txPacketPoolStalls {.exportc: "nimfw_dbg_tx_packet_pool_stalls".}: uint32
  txDmaPeak {.exportc: "nimfw_dbg_tx_dma_peak".}: uint32

when defined(radioProfiler):
  var
    txPacketRetry: array[TxPacketBitmapWords, uint32]
    txPacketsInUse, txPacketsRetryHeld: uint32
    txPacketPeak {.exportc: "nimfw_dbg_tx_packet_peak".}: uint32
    txPacketRetryPeak {.exportc: "nimfw_dbg_tx_packet_retry_peak".}: uint32

proc txPacketAt(index: int): pointer =
  when ExtraTxPacketBuffers > 0:
    if index >= NxTxDescCnt.int:
      return addr extraTxPackets[index - NxTxDescCnt.int][0]
  ptrAt(txSharedPackets, index.uint * SharedTxbufSize)

proc txPacketIndex(packet: pointer): int =
  let offset = cast[uint](packet) - cast[uint](txSharedPackets)
  if offset < NxTxDescCnt.uint * SharedTxbufSize and offset mod SharedTxbufSize == 0:
    return (offset div SharedTxbufSize).int
  when ExtraTxPacketBuffers > 0:
    let extraOffset = cast[uint](packet) - cast[uint](addr extraTxPackets[0])
    if extraOffset < sizeof(extraTxPackets).uint and extraOffset mod SharedTxbufSize == 0:
      return NxTxDescCnt.int + (extraOffset div SharedTxbufSize).int
  -1

when defined(radioProfiler):
  proc txSetPacketRetry(index: int; held: bool) =
    let word = index shr 5
    let mask = 1'u32 shl (index and 31)
    if held:
      if (txPacketRetry[word] and mask) == 0:
        txPacketRetry[word] = txPacketRetry[word] or mask
        inc txPacketsRetryHeld
        txPacketRetryPeak = max(txPacketRetryPeak, txPacketsRetryHeld)
    elif (txPacketRetry[word] and mask) != 0:
      txPacketRetry[word] = txPacketRetry[word] and not mask
      dec txPacketsRetryHeld

  proc ipcHostTxTrackRetry*(packet: pointer; held: bool) =
    let saved = ipcHostIrqSave()
    defer: ipcHostIrqRestore(saved)
    let index = txPacketIndex(packet)
    if index >= 0 and (txPacketFree[index shr 5] and (1'u32 shl (index and 31))) == 0:
      txSetPacketRetry(index, held)

proc txDmaRecordAt(index: int): pointer =
  when ExtraTxDmaRecords > 0:
    if index >= SharedTxDmaRecords:
      return addr extraTxDmaRecords[index - SharedTxDmaRecords][0]
  cast[pointer](cast[uint](txDmaSharedRecords) + index.uint * SharedTxdescHostSize)

proc ipcHostTxDmaIndex*(record: pointer): int =
  if txDmaSharedRecords != nil:
    let offset = cast[uint](record) - cast[uint](txDmaSharedRecords)
    if offset < SharedTxDmaRecords.uint * SharedTxdescHostSize and
        offset mod SharedTxdescHostSize == 0:
      return (offset div SharedTxdescHostSize).int
  when ExtraTxDmaRecords > 0:
    let offset = cast[uint](record) - cast[uint](addr extraTxDmaRecords[0])
    if offset < sizeof(extraTxDmaRecords).uint and offset mod SharedTxdescHostSize == 0:
      return SharedTxDmaRecords + (offset div SharedTxdescHostSize).int
  -1

when defined(bl808m0):
  proc ipcHostTxChargeAirtime*(record: pointer; estimatedUs: uint32) =
    txAirtimeCharge(ipcHostTxDmaIndex(record), estimatedUs)

  when defined(radioProfiler):
    proc ipcHostTxRecordDoorbell*(record: pointer) =
      if txAirtimeReporting:
        let index = ipcHostTxDmaIndex(record)
        if index >= 0:
          txAirtimeDoorbell(index)

  proc ipcHostTxRecordDone*(record: pointer; status: uint32) =
    let index = ipcHostTxDmaIndex(record)
    if index >= 0:
      txAirtimeDone(index, status)

proc ipcHostTxPacketInPool*(shared, packet: pointer): bool {.inline.} =
  let slot = cast[uint](packet)
  let sharedOffset = slot - (cast[uint](shared) + SharedTxbufOff)
  if sharedOffset < NxTxDescCnt.uint * SharedTxbufSize and sharedOffset mod SharedTxbufSize == 0:
    return true
  when ExtraTxPacketBuffers > 0:
    let extraOffset = slot - cast[uint](addr extraTxPackets[0])
    return extraOffset < sizeof(extraTxPackets).uint and extraOffset mod SharedTxbufSize == 0

proc ipcHostTxDmaInit(env, shared: pointer) =
  txDmaEnv = env
  txDmaSharedRecords = ptrAt(shared, SharedTxdesc0Off)
  txSharedPackets = ptrAt(shared, SharedTxbufOff)
  when ExtraTxDmaRecords > 0:
    zeroMem(addr extraTxDmaRecords, sizeof(extraTxDmaRecords))
  # The bitmap owns the native packet pool. Checkout writes the marker and
  # submission fills every byte referenced by a DMA payload or status pointer.
  txDmaCredit = default(typeof(txDmaCredit))
  txDmaFree = TxDmaAllFree
  for word in txPacketFree.mitems:
    word = high(uint32)
  txPacketFree[^1] = TxPacketTailMask
  when defined(radioProfiler):
    txPacketRetry = default(typeof(txPacketRetry))
    txPacketsInUse = 0
    txPacketsRetryHeld = 0
  when defined(bl808m0):
    txAirtimeReset()

proc returnTxHostSlot(index: int): bool {.inline.} =
  # Caller has the IRQ lock. Detach before publishing the reusable credit.
  let credit = txDmaCredit[index]
  if credit == nil:
    return false
  txDmaCredit[index] = nil
  listPushBack(loadPtr(txDmaEnv, EnvListFreeOff), credit)
  inc ipcHostTxResources.releases
  true

proc ipcHostTxPrimaryDone*(record: pointer; waitingForSuccessor: bool): bool =
  # Called with IRQs masked, before any confirmation can reenter the driver.
  # The DMA record and its packet stay allocated through the old reclaim path.
  let index = ipcHostTxDmaIndex(record)
  if index < 0 or not returnTxHostSlot(index):
    return false
  inc txHostDoneReturns
  if waitingForSuccessor:
    inc txHostLinkedDoneReturns
  true

type
  TxFlushStatus = enum
    txEmpty, txPublished, txNoDescriptor, txNoBuffer, txAirtimeLimited, txCancelled, txRetry
  TxFlushResult = object
    status: TxFlushStatus
    source: pointer

var txResourceWaitMask: uint32
var txResourceWaitStamp: hostIpc.IpcHostTxResourceStamp

when WifiTxAdaptiveAirtime:
  proc wifi_nimfw_airtime_mac_state(vifIdx: uint8): uint8 {.importc, cdecl.}

  var
    txHeldHead: pointer
    txHeldPeer, txRefillDepth, txRefillDemandVif: uint8
    txRefillResourceLimited: bool

  proc observeTxRefill(env: pointer) =
    if not hostIpc.ipcHostTxAirtimeNeedsRefillSample(): return
    var vifIdx = txRefillDemandVif
    var held = false
    if txHeldHead != nil:
      let station = staAt(txHeldPeer.int)
      let sta = staView(station)
      let retry = sta.pendingList.first != nil
      let head = if retry: sta.pendingList.first else: sta.waitingList.first
      if head != txHeldHead or not txCntrlCheckFc(station):
        txHeldHead = nil
      else:
        vifIdx = vifView(staVif(station)).vifIdx
        held = hostIpc.ipcHostTxAirtimeResources(env, not retry)
        if not held: txRefillResourceLimited = true
    let state = wifi_nimfw_airtime_mac_state(vifIdx)
    if hostIpc.ipcHostTxAirtimeObserveRefill(state != hostIpc.AirtimeMacPaused,
        state == hostIpc.AirtimeMacFed, vifIdx != 0xFF, txRefillResourceLimited, held):
      txHeldHead = nil

when defined(bl808WifiSplitTxSlots):
  proc bl808_wifi_tx_airtime_estimate(staIdx: uint8; frameBytes: uint16): uint32
      {.importc, cdecl.}

  proc queuedTxAirtime(station, header: pointer; retry: bool): uint32 =
    let length = txHdrLen(header)
    # Leave small packets such as TCP ACKs and non-IP control frames outside
    # the bulk budget. The ordinary resource limits still apply to them.
    if length < PbufLinkEncapsulationHlen + 512'u16:
      return 0
    let packet = txHdrView(header).pbuf
    let payload = if retry: cast[pointer](txbufHostBuf(packet))
                  else: pbufView(packet).payload
    let ethernet = ethernetHeaderAt(bufferAt(payload, PbufLinkEncapsulationHlen.uint))
    if ethernet.ethertype in [0x0008'u16, 0xDD86'u16]:
      return bl808_wifi_tx_airtime_estimate(staView(station).staIdx,
        length - PbufLinkEncapsulationHlen)

proc txFlushOne(station: pointer; remoteStaIndex: int;
                scope: var hostIpc.IpcHostDispatchScope): TxFlushResult =
  let saved = hostIpc.ipcHostIrqSave()
  var sourceRef: ptr Pbuf
  defer:
    hostIpc.ipcHostIrqRestore(saved)
    if sourceRef != nil: discard pbuf_free(sourceRef)
  let env = hwView().ipcEnv
  if not hostIpc.ipcHostDispatchCurrent(scope, env):
    result.status = txCancelled
    return
  if not txCntrlCheckFc(station):
    return
  let sta = staView(station)
  let pendingQueue = cast[pointer](addr sta.pendingList)
  # A completion may queue a retry between successive flushes.
  let pending = not listEmpty(pendingQueue)
  let queue = if pending: pendingQueue
              else: cast[pointer](addr sta.waitingList)
  let head = coListAt(queue).first
  if head == nil:
    return
  when defined(bl808WifiSplitTxSlots):
    let airtimeUs = queuedTxAirtime(station, head, pending)
    when WifiTxAdaptiveAirtime:
      if airtimeUs != 0:
        txRefillDemandVif = vifView(staVif(station)).vifIdx
    if not hostIpc.ipcHostTxAirtimeAllows(airtimeUs):
      when WifiTxAdaptiveAirtime:
        if hostIpc.ipcHostTxAirtimeResources(env, not pending):
          if hostIpc.ipcHostTxAirtimeFitsNextStep(airtimeUs) and
              wifi_nimfw_airtime_mac_state(txRefillDemandVif) != hostIpc.AirtimeMacPaused:
            txHeldHead = head
            txHeldPeer = remoteStaIndex.uint8
        else:
          txRefillResourceLimited = true
      txResourceWaitMask = txResourceWaitMask or bitSta(remoteStaIndex)
      result.status = txAirtimeLimited
      return
  var descriptor = ipc_host_txdesc_get(env)
  if descriptor == nil:
    when WifiTxAdaptiveAirtime: txRefillResourceLimited = true
    txResourceWaitMask = txResourceWaitMask or bitSta(remoteStaIndex)
    result.status = txNoDescriptor
    return
  var buffer: pointer
  if not pending:
    buffer = ipc_host_txbuf_get(env)
    if buffer == nil:
      when WifiTxAdaptiveAirtime: txRefillResourceLimited = true
      txResourceWaitMask = txResourceWaitMask or bitSta(remoteStaIndex)
      result.status = txNoBuffer
      return
    let source = txHdrView(head).pbuf
    let mayYield = (saved and 8) != 0 and
      (pbufView(source).len > PbufLinkEncapsulationHlen + TxCopyQuantum or
       pbufView(source).next != nil)
    if mayYield:
      sourceRef = cast[ptr Pbuf](source)
      pbuf_ref(sourceRef)
    if not txCopyPbuf(buffer, source, mayYield, saved, scope):
      # Reset has reclaimed the reserved packet storage.
      result.status = txCancelled
      return
    if mayYield:
      if coListAt(queue).first != head or not listEmpty(pendingQueue) or
          not txCntrlCheckFc(station):
        ipc_host_txbuf_free(buffer)
        result.status = txRetry
        return
      when defined(bl808WifiSplitTxSlots):
        if not hostIpc.ipcHostTxAirtimeAllows(airtimeUs):
          ipc_host_txbuf_free(buffer)
          result.status = txRetry
          return
      descriptor = ipc_host_txdesc_get(env)
      if descriptor == nil:
        ipc_host_txbuf_free(buffer)
        when WifiTxAdaptiveAirtime: txRefillResourceLimited = true
        txResourceWaitMask = txResourceWaitMask or bitSta(remoteStaIndex)
        result.status = txNoDescriptor
        return
  let header = listPopFront(queue)
  if header == nil:
    if buffer != nil:
      ipc_host_txbuf_free(buffer)
    return
  let packet = txHdrView(header).pbuf
  when WifiTxAdaptiveAirtime:
    if header == txHeldHead: txHeldHead = nil
  if pending:
    buffer = packet
    when defined(bl808WifiSplitTxSlots) and defined(radioProfiler):
      hostIpc.ipcHostTxTrackRetry(packet, false)
  # No callback may run between peeking the free descriptor and publishing it.
  when defined(bl808WifiSplitTxSlots):
    hostIpc.ipcHostTxChargeAirtime(descriptor, airtimeUs)
  txPush(station, descriptor, buffer, header)
  result.status = txPublished
  if packet != buffer:
    result.source = packet

proc bl_tx_try_flush*(param: cint; txFcField: ptr KeTxFc) {.exportc, cdecl.} =
  {.emit: "{ extern volatile unsigned int nimfw_dbg_tx_flush_enter; nimfw_dbg_tx_flush_enter++; }".}
  var scope: hostIpc.IpcHostDispatchScope
  if not hostIpc.beginIpcHostDispatch(scope, hwView().ipcEnv): return
  defer: hostIpc.endIpcHostDispatch(scope)
  when WifiTxAdaptiveAirtime:
    block:
      let saved = hostIpc.ipcHostIrqSave()
      if txRefillDepth == 0:
        txRefillDemandVif = 0xFF
        txRefillResourceLimited = false
      inc txRefillDepth
      hostIpc.ipcHostIrqRestore(saved)
    defer:
      let saved = hostIpc.ipcHostIrqSave()
      dec txRefillDepth
      let env = hwView().ipcEnv
      if txRefillDepth == 0 and hostIpc.ipcHostDispatchCurrent(scope, env):
        observeTxRefill(env)
      hostIpc.ipcHostIrqRestore(saved)
  let staTrigger = block:
    let saved = hostIpc.ipcHostIrqSave()
    defer: hostIpc.ipcHostIrqRestore(saved)
    if not hostIpc.ipcHostDispatchCurrent(scope, hwView().ipcEnv): return
    var triggers = 0'u32
    if param != 0 and txFcField != nil:
      triggers = txCntrlUpdateFc(cast[pointer](txFcField))
    # The completing peer need not be the peer waiting for the shared pool.
    # Resource returns wake all waiters; reinitialization retires old wakes.
    let stamp = hostIpc.ipcHostTxResourceStamp()
    if stamp.generation != txResourceWaitStamp.generation:
      txResourceWaitMask = 0
      when WifiTxAdaptiveAirtime: txHeldHead = nil
    elif stamp.releases != txResourceWaitStamp.releases:
      triggers = triggers or txResourceWaitMask
      txResourceWaitMask = 0
    txResourceWaitStamp = stamp
    triggers = triggers or txCntrlStaTriggerPending or txCntrlStaTrigger
    txCntrlStaTriggerPending = 0
    txCntrlStaTrigger = 0
    triggers

  for remoteStaIndex in 0 ..< NxRemoteStaStoreMax:
    if (staTrigger and bitSta(remoteStaIndex)) == 0'u32:
      continue
    let sta = staAt(remoteStaIndex)
    while true:
      let flushed = txFlushOne(sta, remoteStaIndex, scope)
      case flushed.status
      of txEmpty, txAirtimeLimited:
        break
      of txCancelled:
        return
      of txRetry:
        continue
      of txNoDescriptor:
        {.emit: "{ extern volatile unsigned int nimfw_dbg_tx_nodesc; nimfw_dbg_tx_nodesc++; }".}
        break
      of txNoBuffer:
        {.emit: "{ extern volatile unsigned int nimfw_dbg_tx_nobuf; nimfw_dbg_tx_nobuf++; }".}
        break
      of txPublished:
        if flushed.source != nil:
          {.emit: "{ extern volatile unsigned int nimfw_dbg_tx_push_calls; nimfw_dbg_tx_push_calls++; }".}
          {.emit: "{ extern volatile unsigned int nimfw_dbg_tx_flush_push; nimfw_dbg_tx_flush_push++; }".}
          discard pbuf_free(cast[ptr Pbuf](flushed.source))

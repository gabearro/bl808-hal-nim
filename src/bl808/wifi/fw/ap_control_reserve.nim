# AP startup and rollback use separate backing allocations for their kernel messages.
# Each cell uses the kernel wire layout. The dispatcher retires cells independently.

type
  ApmControlCell = object
    header: KeMsgHdr
    payload: uint32
  ApmControlReserve = object
    next: ptr ApmControlReserve
    live: uint8
    cells: array[6, ApmControlCell]

static:
  doAssert offsetof(ApmControlCell, payload) == sizeof(KeMsgHdr)
  doAssert MmSetVifStateReqPayloadSize <= 4
  doAssert MeSetPsDisableReqPayloadSize <= 4
  doAssert MeSetActiveReqPayloadSize <= 4

var
  apmRollbackReserve: ptr ApmControlReserve  # Held by a live AP for allocation-free stop.
  apmPublishedReserves: ptr ApmControlReserve  # Cells outlive their APM owner until dispatcher retirement.
  apmUnsentReplies: ptr ApmControlReserve
  apmStartReplyIndex: uint8

proc apmReserveReplies(reserve: ptr ApmControlReserve; first: uint8) {.noinline.} =
  let saved = irqSave()
  reserve.live = 0x3F
  reserve.next = apmPublishedReserves
  apmPublishedReserves = reserve
  apmUnsentReplies = reserve
  apmStartReplyIndex = first
  irqRestore(saved)

proc apmControlFreeAddress(header: pointer): pointer {.noinline.} =
  # Called with IRQs masked by ke_msg_free. The reserve remains live until
  # the kernel retires every cell, including the final dispatched reply.
  var link = addr apmPublishedReserves
  while link[] != nil:
    let reserve = link[]
    let offset = cast[uint](header) - cast[uint](addr reserve.cells[0])
    if offset < sizeof(reserve.cells).uint and offset mod sizeof(ApmControlCell).uint == 0:
      let index = offset div sizeof(ApmControlCell).uint
      reserve.live = reserve.live and not (1'u8 shl index)
      if reserve.live != 0: return nil
      link[] = reserve.next
      return keMsgHdrFromPayload(reserve)
    link = addr reserve.next
  header

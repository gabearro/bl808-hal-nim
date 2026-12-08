const AmsduRfc1042 = [0xAA'u8, 0xAA, 3, 0, 0, 0]

type AmsduCursor = object
  fragment: uint8
  fragmentStart: uint16

proc copyAmsduBytes(frame {.byref.}: RxFrameSpans; cursor: var AmsduCursor;
                    destination: pointer; offset, length: uint16): bool =
  ## A validated upload lease protects the spans. Reads advance monotonically.
  if offset < cursor.fragmentStart or offset > frame.length or
      length > frame.length - offset:
    return false
  var position = offset
  var copied = 0'u16
  while copied < length and cursor.fragment < frame.count:
    let fragment = frame.fragments[cursor.fragment]
    let skip = position - cursor.fragmentStart
    if skip < fragment.length:
      let count = min(fragment.length - skip, length - copied)
      copyMem(cast[pointer](cast[uint](destination) + copied.uint),
              cast[pointer](cast[uint](fragment.data) + skip.uint), count.int)
      copied += count
      position += count
      if copied == length: return true
    cursor.fragmentStart += fragment.length
    inc cursor.fragment
  copied == length

proc amsduSnapPrefix(data: openArray[uint8]; bridge = false): bool =
  for i in 0 ..< 6:
    let expected = if bridge and i == 5: 0xF8'u8 else: AmsduRfc1042[i]
    if data[i] != expected:
      return false
  true

proc amsduPayloadLength(header: array[14, uint8]): uint16 {.inline.} =
  (header[12].uint16 shl 8) or header[13].uint16

proc amsduNextOffset(total, offset, payloadLen: uint16): uint16 {.inline.} =
  let frameEnd = offset + 14 + payloadLen
  if frameEnd == total: total
  else: offset + ((14 + payloadLen + 3) and not 3'u16)

proc inputAmsdu(aggregate {.byref.}: RxFrameSpans; delivery {.byref.}: RxNetifDelivery): cint =
  ## Validate the complete aggregate before passing any subframe to lwIP.
  var header: array[14, uint8]
  var cursor: AmsduCursor
  var offset: uint16
  let total = aggregate.length
  while offset < total:
    rxInputLocked:
      if not rxDeliveryCurrent(delivery) or
          not copyAmsduBytes(aggregate, cursor, addr header[0], offset, 14):
        return -1
    let payloadLen = amsduPayloadLength(header)
    if payloadLen notin 1'u16 .. 2304'u16 or payloadLen > total - offset - 14 or
        amsduSnapPrefix(header) or (header[6] and 1) != 0:
      return -1
    let frameEnd = offset + 14 + payloadLen
    let nextOffset = amsduNextOffset(total, offset, payloadLen)
    if frameEnd != total and (nextOffset > total or total - nextOffset < 14):
      return -1
    offset = nextOffset
  if offset == 0: return -1

  offset = 0
  cursor = default(AmsduCursor)
  while offset < total:
    var payloadOffset = offset + 14
    var payloadLen: uint16
    var snap: array[8, uint8]
    rxInputLocked:
      if not rxDeliveryCurrent(delivery) or
          not copyAmsduBytes(aggregate, cursor, addr header[0], offset, 14):
        return -1
      payloadLen = amsduPayloadLength(header)
      if payloadLen notin 1'u16 .. 2304'u16 or payloadLen > total - payloadOffset:
        return -1
      if payloadLen >= 8:
        # SNAP inspection can cross a span boundary. Keep the payload cursor
        # at the header boundary in case the SNAP bytes must be delivered.
        var peek = cursor
        if not copyAmsduBytes(aggregate, peek, addr snap[0], payloadOffset, 8):
          return -1
    let nextOffset = amsduNextOffset(total, offset, payloadLen)
    if payloadLen >= 8:
      let protocol = (snap[6].uint16 shl 8) or snap[7].uint16
      let rfc1042 = amsduSnapPrefix(snap)
      let bridge = amsduSnapPrefix(snap, bridge = true)
      if (rfc1042 and protocol notin [0x8137'u16, 0x80F3'u16]) or bridge:
        header[12] = snap[6]
        header[13] = snap[7]
        payloadOffset += 8
        payloadLen -= 8
    let frameLen = 14 + payloadLen
    let frame = pbuf_alloc(PbufLink, frameLen, PbufRam)
    if frame == nil:
      inc nimFwDbgPbufAllocFail
      return -1
    # Fresh PBUF_RAM has one writable payload. Copy out of the aggregate
    # directly into it, even when the aggregate spans several pbufs.
    if frame.payload == nil or frame.len != frameLen or frame.next != nil:
      inc nimFwDbgPbufTakeFail
      discard pbuf_free(frame)
      return -1
    let payload = cast[ptr UncheckedArray[uint8]](frame.payload)
    copyMem(payload, addr header[0], 14)
    let copied = rxInputLocked:
      rxDeliveryCurrent(delivery) and
        copyAmsduBytes(aggregate, cursor, addr payload[14], payloadOffset, payloadLen)
    if not copied:
      discard pbuf_free(frame)
      return -1
    when defined(bl808WifiPacketSnapshots) or not defined(bl808m0):
      discard noteEthernetInput(frame)
    if deliverRxPacket(frame, delivery) == rxDeliveryStale:
      return -1
    offset = nextOffset
  0

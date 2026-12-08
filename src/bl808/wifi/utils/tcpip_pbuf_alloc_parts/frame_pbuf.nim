type
  RxFrameFragment = tuple[data: pointer, length: uint16]
  RxFrameSpans = object
    fragments: array[WifiPktFragCount, RxFrameFragment]
    length: uint16
    count: uint8

template rxInputLocked(body: untyped): untyped =
  block:
    let saved = csrReadMstatus()
    disableInterrupts()
    {.emit: "__asm__ volatile(\"\" ::: \"memory\");".}
    defer:
      {.emit: "__asm__ volatile(\"\" ::: \"memory\");".}
      if (saved and 8) != 0: enableInterrupts()
    body

proc snapshotRxFrame(msduOffset: uint32; pkt: pointer; frame: var RxFrameSpans): bool =
  ## The caller validates the upload lease and holds the IRQ guard.
  if pkt == nil or msduOffset >= WifiPktFragmentSize:
    return false
  for index in 0 ..< WifiPktFragCount:
    let fragmentLength = loadU16(pkt, WifiPktLenOff + (index * 2).uint).uint32
    if fragmentLength == 0:
      if index == 0: return false
      continue
    if index != frame.count.int or fragmentLength > WifiPktFragmentSize:
      return false
    let address = loadU32(pkt, WifiPktPktOff + (index * 4).uint)
    if address == 0 or address > high(uint32) - (fragmentLength - 1):
      return false
    let offset = if index == 0: msduOffset else: 0'u32
    if offset >= fragmentLength:
      return false
    let length = (fragmentLength - offset).uint16
    frame.fragments[index] = (cast[pointer](address.uint + offset.uint), length)
    frame.length += length
    inc frame.count

  when defined(bl808WifiPacketSnapshots) or not defined(bl808m0):
    noteUploadScan(pkt, msduOffset)
    let first = frame.fragments[0]
    let firstLen = loadU16(pkt, WifiPktLenOff)
    nimFwDbgTcpipInputFrameLast1 = first.length.uint32 or (firstLen.uint32 shl 16)
    if first.length >= 16'u16:
      nimFwDbgTcpipInputFrameSrc0 = loadLe32Bytes(first.data, 0)
      nimFwDbgTcpipInputFrameSrc1 = loadLe32Bytes(first.data, 4)
      nimFwDbgTcpipInputFrameSrc2 = loadLe32Bytes(first.data, 8)
      nimFwDbgTcpipInputFrameSrc3 = loadLe32Bytes(first.data, 12)
  true

proc allocFramePbuf(frame {.byref.}: RxFrameSpans): ptr Pbuf =
  # A contiguous Ethernet frame needs one heap block, regardless of DMA spans.
  result = pbuf_alloc(PbufLink, frame.length, PbufRam)
  if result != nil:
    return
  if frame.count == 1:
    inc nimFwDbgPbufAllocFail
    return
  # A fragmented heap may still have room for the original span-sized chain.
  for index in 0 ..< frame.count.int:
    # Reserve lwIP's transmit headroom on the first fragment for echo replies.
    let layer = if index == 0: PbufLink else: PbufRaw
    let packet = pbuf_alloc(layer, frame.fragments[index].length, PbufRam)
    if packet == nil:
      inc nimFwDbgPbufAllocFail
      if result != nil: discard pbuf_free(result)
      return nil
    if result == nil: result = packet
    else: pbuf_cat(result, packet)

proc copyRxFramePbuf(frame {.byref.}: RxFrameSpans; packet: ptr Pbuf): bool =
  ## Copy only after the upload lease has been revalidated with IRQs masked.
  if packet.next == nil:
    var offset = 0'u16
    for index in 0 ..< frame.count.int:
      let fragment = frame.fragments[index]
      if pbuf_take_at(packet, fragment.data, fragment.length, offset) != 0'i8:
        inc nimFwDbgPbufTakeFail
        return false
      offset += fragment.length
  else:
    var current = packet
    for index in 0 ..< frame.count.int:
      let fragment = frame.fragments[index]
      if pbuf_take(current, fragment.data, fragment.length) != 0'i8:
        inc nimFwDbgPbufTakeFail
        return false
      current = current.next
  true

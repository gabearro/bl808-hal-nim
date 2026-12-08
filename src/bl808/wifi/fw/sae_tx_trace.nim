## Bounded JTAG trace for the SAE frames built and submitted by the station.
type
  SaeTxTracePhase = enum
    saeTxBuilt = 1, saeTxDmaStart, saeTxDmaAppend, saeTxMacDone
  SaeTxTraceEntry = object
    time, phase, sequence, sequenceControl, ac: uint32
    descriptor, hardware, dmaHead: uint32
    headerAddress, payloadStart, payloadEnd, frameLength, descriptorLength: uint32
    retryPolicy, ackPolicy, control, rate, power: uint32
    channel, synthDivider, rxControl, macStatus, resultStatus, frameHash: uint32

var
  saeTxTrace {.exportc: "nimfw_sae_tx_trace", volatile.}: array[48, SaeTxTraceEntry]
  saeTxTraceCount {.exportc: "nimfw_sae_tx_trace_count", volatile.}: uint32

proc recordSaeTx(phase: SaeTxTracePhase; desc: ptr HostTxDescView; ac, dmaHead, status: uint32) {.noinline.} =
  if desc.bufDesc == nil or desc.hwDesc == nil or desc.frameLen < 30: return
  let link = hostTxLinkDescAt(desc.bufDesc)
  if (link.macHeader[0] and 0xFC) != 0xB0 or
      link.macHeader[24] != 3 or link.macHeader[25] != 0: return
  let sequence = link.macHeader[26].uint32 or (link.macHeader[27].uint32 shl 8)
  if sequence notin [1'u32, 2'u32]: return
  let saved = irqSave()
  defer: irqRestore(saved)
  let index = saeTxTraceCount
  if index >= saeTxTrace.len.uint32: return
  let hw = hostTxHwDescAt(desc.hwDesc)
  let rate = hostTxRateTemplate(link)
  var frameHash = 2166136261'u32
  for pos in 0 ..< min(desc.frameLen.int, 128):
    frameHash = (frameHash xor link.macHeader[pos].uint32) * 16777619'u32
  saeTxTrace[index] = SaeTxTraceEntry(
    time: macTimeNow(), phase: phase.uint32, sequence: sequence,
    sequenceControl: link.macHeader[22].uint32 or (link.macHeader[23].uint32 shl 8),
    ac: ac, descriptor: pointerAddrU32(desc), hardware: pointerAddrU32(hw),
    dmaHead: dmaHead, headerAddress: pointerAddrU32(addr link.macHeader[0]),
    payloadStart: hw.payloadStart, payloadEnd: hw.payloadEnd,
    frameLength: hw.frameLen, descriptorLength: desc.frameLen.uint32,
    retryPolicy: hw.retryLimitControl, ackPolicy: hw.ackPolicyControl,
    control: hw.controlFlags, rate: rate.rateWord, power: cast[uint32](rate.txPower),
    channel: phyEnvViewPtr().primaryFreq.uint32, synthDivider: regRead(RfBase + 0xC4'u),
    rxControl: regRead(MACHW_RX_CNTRL_REG), macStatus: machwTxStatus(),
    resultStatus: status, frameHash: frameHash)
  saeTxTraceCount = index + 1

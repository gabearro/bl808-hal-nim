## Ownership policy for synchronous SEC_ENG DMA on the M0.

type SecDmaLease* = object
  irq: uint32
  release: set[SecBlock]

var secDmaQuarantined: set[SecBlock]

const
  SecDmaAcquireTicks = 1000'u32 # 1 ms on the M0 timer
  SecDmaStatusMasks = [
    secBlkSha: 1'u32 or (1'u32 shl 5) or (1'u32 shl 8), # BUSY, ENABLE, DONE
    secBlkAes: 1'u32 or (1'u32 shl 2) or (1'u32 shl 15), # BUSY, ENABLE, LINK
    secBlkTrng: 0'u32, secBlkPka: 0'u32, secBlkCdet: 0'u32,
    secBlkGmac: 1'u32 or (1'u32 shl 2)] # BUSY, ENABLE

proc secDmaIdle(engine: SecBlock): bool {.inline.} =
  (regRead(SecEngBase + 0x100'u * engine.ord.uint) and SecDmaStatusMasks[engine]) == 0

proc acquireSecDma*(engines: set[SecBlock]; lease: var SecDmaLease): bool =
  ## Acquire a short, synchronous DMA lease. Masking M0 interrupts protects
  ## the workspaces and the register handoff across local callers. Restore
  ## interrupts between attempts so another owner can finish.
  assert engines != {} and engines <= {secBlkSha, secBlkAes, secBlkGmac}
  lease.release = {}
  var beganWaiting = false
  var started: uint32
  for _ in 0 ..< 4096:
    lease.irq = secIrqSave()
    if (engines * secDmaQuarantined) != {}:
      secIrqRestore(lease.irq)
      return false
    when defined(bl808MbedTlsProtectedDma):
      if not wifiCryptoDmaWindowReady():
        secIrqRestore(lease.irq)
        return false
      for engine in engines:
        if tzcSeBlockGroupField(TzcSeBlock(engine.ord)) != 1:
          secIrqRestore(lease.irq)
          return false
    var ready = true
    for engine in engines:
      var releaseGroup: bool
      if not secClaimGroup0(engine, releaseGroup):
        ready = false
        break
      if releaseGroup:
        lease.release.incl(engine)
      if not secDmaIdle(engine):
        ready = false
        break
    if ready:
      return true
    for engine in lease.release:
      secReleaseGroup0(engine, true)
    lease.release = {}
    secIrqRestore(lease.irq)
    # An interrupt cannot wait for a local borrower it preempted.
    if lease.irq == 0:
      return false
    let now = regRead(ClicMtimeBase)
    if not beganWaiting:
      started = now
      beganWaiting = true
    elif now - started >= SecDmaAcquireTicks:
      return false

proc quarantineSecDma*(engine: SecBlock) {.inline.} =
  ## Called with the DMA lease held. The device may still access the workspace.
  secDmaQuarantined.incl(engine)

proc releaseSecDma*(lease: SecDmaLease) =
  for engine in lease.release:
    # Keep an engine with unfinished DMA reserved until reset.
    if engine notin secDmaQuarantined and secDmaIdle(engine):
      secReleaseGroup0(engine, true)
  secIrqRestore(lease.irq)

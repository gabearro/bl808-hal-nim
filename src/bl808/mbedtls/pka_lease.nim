## Reserve the PKA for one synchronous public-key operation on the M0.

var pkaClaimed: bool
const PkaAcquireTicks = 1000'u32 # 1 ms on the M0 timer

proc claimTlsPka*(releaseGroup: var bool): bool =
  var waiting = false
  var started: uint32
  # Keep the loop bounded even if the timer has not started.
  for _ in 0 ..< 4096:
    let saved = secIrqSave()
    # An interrupt cannot wait for its preempted owner. Foreground calls
    # run synchronously, without yielding a local lease.
    if pkaClaimed:
      secIrqRestore(saved)
      return false
    if secClaimGroup0(secBlkPka, releaseGroup):
      # A direct HAL client in this group can already have enabled the PKA.
      if not pkaIsEnabled():
        pkaClaimed = true
        secIrqRestore(saved)
        return true
      secReleaseGroup0(secBlkPka, releaseGroup)
    secIrqRestore(saved)
    if saved == 0: return false
    let now = pkaLeaseTick()
    if not waiting:
      started = now
      waiting = true
    elif now - started >= PkaAcquireTicks:
      return false

proc releaseTlsPka*(releaseGroup: bool) =
  let saved = secIrqSave()
  secReleaseGroup0(secBlkPka, releaseGroup)
  pkaClaimed = false
  secIrqRestore(saved)

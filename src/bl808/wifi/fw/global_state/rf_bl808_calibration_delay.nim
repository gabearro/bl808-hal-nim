const Bl808RfCalDelayPollLimit = 512

var nimFwDbgRfCalDelayFallbacks* {.exportc: "nimfw_dbg_rf_cal_delay_fallbacks".}: uint32

proc spinBl808RfCountdown(seed: uint32) {.inline.} =
  var remaining {.noinit.}: uint32
  volatileStore(addr remaining, seed)
  while true:
    let count = volatileLoad(addr remaining)
    volatileStore(addr remaining, count - 1'u32)
    if count == 0:
      break

proc waitBl808RfCalUs(us: uint32) =
  # Pinned phyrf_utils.o:udelay waits on MAC TIMLO and executes the
  # volatile countdown once even when the requested interval is zero.
  # The first tick may arrive immediately after the read. Include that
  # partial tick so nonzero settle intervals get their full duration.
  let ticks = us + uint32(us != 0)
  let deadline = regRead(MACHW_TIMLO_REG) + ticks
  for _ in 0 ..< Bl808RfCalDelayPollLimit:
    spinBl808RfCountdown(32)
    if cast[int32](regRead(MACHW_TIMLO_REG) - deadline) >= 0:
      return
  # A gated MAC clock must not hang calibration. The platform delay has
  # its own CPU-spin fallback if mtime is also unavailable.
  inc nimFwDbgRfCalDelayFallbacks
  waitRfUs(ticks)

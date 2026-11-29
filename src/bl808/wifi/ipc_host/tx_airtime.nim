## Budget bulk host transmissions from publication through the first MAC DONE.
## All queue and reporting operations run with IRQs masked.

static:
  doAssert WifiTxAirtimeBudgetUs in 0 .. 1_000_000

var
  txAirtimeCharges: array[WifiTxDmaRecordCount, uint32]
  txAirtimePending: uint32

when defined(radioProfiler):
  const TxLatencyBoundsUs = [100'u32, 250, 500, 1_000, 2_000, 4_000, 8_000,
    12_000, 16_000, 24_000, 32_000, 48_000, 64_000, 96_000, 128_000,
    192_000, 256_000, 384_000, 512_000, 768_000, 1_024_000, 2_048_000]

  type WifiTxAirtimeReport* = object
    budgetUs, admitted, deferred, peakPendingUs: uint32
    doorbells, completions, acked, retryLimit, maxLatencyUs, resets: uint32
    latency: array[TxLatencyBoundsUs.len + 1, uint32]
    when WifiTxAdaptiveAirtime:
      finalBudgetUs, eligible, starvationWindows, slackWindows: uint32
      ignoredRefills, starvedRefills, changes: uint32
      changeTrace: array[32, uint32]

  var
    txAirtimeReporting: bool
    txAirtimeStarted: uint32
    txAirtimeDoorbells: array[WifiTxDmaRecordCount, uint32]
    txAirtimeReport: WifiTxAirtimeReport

when WifiTxAdaptiveAirtime:
  include tx_airtime_adaptive

template airtimeLimitUs(): uint32 =
  when WifiTxAdaptiveAirtime: adaptiveTx.budgetMs.uint32 * 1_000
  else: WifiTxAirtimeBudgetUs.uint32

proc ipcHostTxAirtimeAllows*(estimatedUs: uint32): bool {.inline.} =
  # Admit one frame on an empty budget even if its estimate exceeds the limit.
  when WifiTxAirtimeBudgetUs > 0:
    if estimatedUs != 0 and txAirtimePending != 0 and
        txAirtimePending + estimatedUs > airtimeLimitUs():
      when defined(radioProfiler):
        if txAirtimeReporting:
          inc txAirtimeReport.deferred
      return false
  true

proc txAirtimeCharge(index: int; estimatedUs: uint32) =
  txAirtimeCharges[index] = estimatedUs
  txAirtimePending += estimatedUs
  when WifiTxAdaptiveAirtime:
    if adaptiveTx.batch != 0: adaptiveTx.published = true
  when defined(radioProfiler):
    if txAirtimeReporting and estimatedUs != 0:
      inc txAirtimeReport.admitted
      txAirtimeReport.peakPendingUs = max(txAirtimeReport.peakPendingUs, txAirtimePending)

proc txAirtimeRelease(index: int) =
  txAirtimePending -= txAirtimeCharges[index]
  txAirtimeCharges[index] = 0

proc txAirtimeForget(index: int) {.inline.} =
  when WifiTxAdaptiveAirtime:
    # A cancellation is not a MAC completion or evidence of queue starvation.
    if txAirtimeCharges[index] != 0: adaptiveTxClearWindow()
  txAirtimeRelease(index)
  when defined(radioProfiler):
    txAirtimeStarted = txAirtimeStarted and not (1'u32 shl index)

proc txAirtimeReset() =
  txAirtimePending = 0
  txAirtimeCharges = default(typeof(txAirtimeCharges))
  when WifiTxAdaptiveAirtime:
    adaptiveTxClearWindow()
  when defined(radioProfiler):
    txAirtimeStarted = 0
    if txAirtimeReporting:
      inc txAirtimeReport.resets

when defined(radioProfiler):
  proc beginWifiTxAirtimeReport*() =
    txAirtimeReport = WifiTxAirtimeReport(budgetUs: airtimeLimitUs(),
      peakPendingUs: txAirtimePending)
    txAirtimeStarted = 0
    txAirtimeReporting = true

  proc finishWifiTxAirtimeReport*(): WifiTxAirtimeReport =
    txAirtimeReporting = false
    when WifiTxAdaptiveAirtime:
      txAirtimeReport.finalBudgetUs = airtimeLimitUs()
    txAirtimeReport

  proc txAirtimeDoorbell(index: int) =
    let bit = 1'u32 shl index
    if txAirtimeReporting and (txAirtimeStarted and bit) == 0:
      txAirtimeStarted = txAirtimeStarted or bit
      txAirtimeDoorbells[index] = regRead(ClicMtimeBase)
      inc txAirtimeReport.doorbells

proc txAirtimeDone(index: int; status: uint32) =
  when WifiTxAdaptiveAirtime:
    let eligible = txAirtimeCharges[index] != 0
  txAirtimeRelease(index)
  when WifiTxAdaptiveAirtime:
    if eligible: adaptiveTxCompletion()
  when defined(radioProfiler):
    let bit = 1'u32 shl index
    if txAirtimeReporting and (txAirtimeStarted and bit) != 0:
      txAirtimeStarted = txAirtimeStarted and not bit
      let elapsedUs = regRead(ClicMtimeBase) - txAirtimeDoorbells[index]
      inc txAirtimeReport.completions
      if (status and (1'u32 shl 23)) != 0:
        inc txAirtimeReport.acked
      if (status and (1'u32 shl 16)) != 0:
        inc txAirtimeReport.retryLimit
      txAirtimeReport.maxLatencyUs = max(txAirtimeReport.maxLatencyUs, elapsedUs)
      var bucket = 0
      while bucket < TxLatencyBoundsUs.len and elapsedUs > TxLatencyBoundsUs[bucket]:
        inc bucket
      inc txAirtimeReport.latency[bucket]

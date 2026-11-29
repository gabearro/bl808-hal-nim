## Count charged primary completions, then assess the refill that followed them.

const
  AdaptiveMinMs = 2'u8
  AdaptiveMaxMs = 8'u8
  AdaptiveWindow = 32'u8
  AdaptiveSlackUs = 1_000'u32
  AirtimeMacPaused* = 0'u8
  AirtimeMacIdle* = 1'u8
  AirtimeMacFed* = 2'u8

type AdaptiveTxAirtime = object
  lowSlack: uint32
  budgetMs, batch, samples, starvedWindows, slackWindows: uint8
  published, starved, allFed: bool

var adaptiveTx = AdaptiveTxAirtime(budgetMs: 4, allFed: true)

proc ipcHostTxAirtimeNeedsRefillSample*(): bool {.inline.} =
  adaptiveTx.batch != 0

proc ipcHostTxAirtimeFitsNextStep*(estimatedUs: uint32): bool {.inline.} =
  adaptiveTx.budgetMs < AdaptiveMaxMs and
    txAirtimePending + estimatedUs <= (adaptiveTx.budgetMs.uint32 + 1) * 1_000

proc adaptiveTxClearWindow() =
  let budgetMs = adaptiveTx.budgetMs
  adaptiveTx = AdaptiveTxAirtime(budgetMs: budgetMs, allFed: true)

proc ipcHostTxAirtimeLinkChanged*() =
  adaptiveTxClearWindow()

proc adaptiveTxCompletion() {.inline.} =
  # A delayed handoff may exceed one bitmap. Reject that observation rather
  # than treating an unrecorded completion as proof of slack.
  if adaptiveTx.batch > AdaptiveWindow: return
  if adaptiveTx.batch < AdaptiveWindow and txAirtimePending < AdaptiveSlackUs:
    adaptiveTx.lowSlack = adaptiveTx.lowSlack or (1'u32 shl adaptiveTx.batch)
  inc adaptiveTx.batch

proc adaptiveTxFinishWindow() =
  if adaptiveTx.starved:
    inc adaptiveTx.starvedWindows
  else:
    adaptiveTx.starvedWindows = 0
  if adaptiveTx.allFed:
    inc adaptiveTx.slackWindows
  else:
    adaptiveTx.slackWindows = 0

  let raiseBudget = adaptiveTx.starvedWindows == 2 and adaptiveTx.budgetMs < AdaptiveMaxMs
  let lowerBudget = adaptiveTx.slackWindows == 4 and adaptiveTx.budgetMs > AdaptiveMinMs
  when defined(radioProfiler):
    if txAirtimeReporting:
      txAirtimeReport.starvationWindows += adaptiveTx.starved.uint32
      txAirtimeReport.slackWindows += adaptiveTx.allFed.uint32
  if adaptiveTx.starvedWindows == 2: adaptiveTx.starvedWindows = 0
  if adaptiveTx.slackWindows == 4: adaptiveTx.slackWindows = 0
  if raiseBudget or lowerBudget:
    if raiseBudget: inc adaptiveTx.budgetMs
    else: dec adaptiveTx.budgetMs
    when defined(radioProfiler):
      if txAirtimeReporting:
        let index = txAirtimeReport.changes mod txAirtimeReport.changeTrace.len.uint32
        txAirtimeReport.changeTrace[index] = (adaptiveTx.budgetMs.uint32 shl 28) or
          (raiseBudget.uint32 shl 27) or (txAirtimeReport.eligible and 0x07FF_FFFF)
        inc txAirtimeReport.changes
  adaptiveTx.samples = 0
  adaptiveTx.starved = false
  adaptiveTx.allFed = true

proc ipcHostTxAirtimeObserveRefill*(ready, fed, demand, resourceLimited,
                                    heldHead: bool): bool {.discardable.} =
  let count = adaptiveTx.batch
  if count == 0: return
  if not ready or not demand or resourceLimited or count > AdaptiveWindow:
    when defined(radioProfiler):
      if txAirtimeReporting: inc txAirtimeReport.ignoredRefills
    adaptiveTxClearWindow()
    return
  # A same-pass publication gets its ordinary IPC/MAC handoff. A drained
  # MAC counts only with a still-queued head that previously fit at +1 ms.
  let starved = heldHead and not fed and not adaptiveTx.published and txAirtimePending == 0
  when defined(radioProfiler):
    if txAirtimeReporting and starved: inc txAirtimeReport.starvedRefills
  for index in 0'u8 ..< count:
    when defined(radioProfiler):
      if txAirtimeReporting: inc txAirtimeReport.eligible
    let enoughPending = (adaptiveTx.lowSlack and (1'u32 shl index)) == 0
    adaptiveTx.allFed = adaptiveTx.allFed and enoughPending and fed
    if starved and index + 1 == count: adaptiveTx.starved = true
    inc adaptiveTx.samples
    if adaptiveTx.samples == AdaptiveWindow:
      let budgetMs = adaptiveTx.budgetMs
      adaptiveTxFinishWindow()
      if adaptiveTx.budgetMs != budgetMs:
        # The remaining samples reflect admissions under the old limit.
        when defined(radioProfiler):
          if txAirtimeReporting: txAirtimeReport.eligible += (count - index - 1).uint32
        result = true
        break
  adaptiveTx.batch = 0
  adaptiveTx.lowSlack = 0
  adaptiveTx.published = false

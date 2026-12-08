proc ke_task_init*() {.exportc, cdecl.} =
  keTasksReady = true

# ###########################################################################
#                  WiFi Main Entry Point
# ###########################################################################

proc wifiEventPendingWork(): bool {.inline.} =
  keEnvEventField()[] != 0

proc wifiKernelTimerPendingWork(): bool {.inline.} =
  # Lookahead is for dispatched timer handlers, not unposted poll fallbacks.
  keTimerExpired(cast[ptr KeTimerEntry](keTimerQueue.first), fromPoll = true)

proc wifiMmTimerPendingWork(): bool {.inline.} =
  mmTimerExpired(mm_timer_list.first, fromPoll = true)

proc wifiMessagePendingWork(): bool {.inline.} =
  keMsgQueueSent.first != nil or keSavedReschedMask != 0

proc wifiMainHasPendingWork(): bool =
  wifiEventPendingWork() or wifiKernelTimerPendingWork() or
    wifiMmTimerPendingWork() or wifiMessagePendingWork()

proc wifiUpdateMacPlCtrl() {.inline.} =
  ## arch_main.o:wifi_main samples the bit once per step before sleep scheduling.
  let tslo = macTimeNow()
  var ctrl = regRead(MAC_PL_CTRL_REG)
  if (tslo and 0x00080000'u32) != 0:
    ctrl = ctrl or 0x01'u32
  else:
    ctrl = ctrl and not 0x01'u32
  regWrite(MAC_PL_CTRL_REG, ctrl)

proc wifiStepEnter(): bool =
  ## A host callback may publish more work. Dispatch it on a later turn.
  if wifiStepActive:
    when defined(bl808WifiOpCheck): inc nimFwDbgNestedPump
    return false
  wifiStepActive = true
  true

proc wifiStepLeave() = wifiStepActive = false

proc wifi_nimfw_step_active*(): bool {.exportc, cdecl.} =
  ## The host poll skips firmware dispatch while this is true.
  wifiStepActive

proc wifiDispatchScheduledEvent(): bool =
  let pending = block:
    let saved = irqSave()
    defer: irqRestore(saved)
    var events = keEnvEventField()[]
    # Compare against a single bit to exclude all equal or higher priorities.
    # A recovered event is local to this dispatch, not a latched IRQ.
    if events < KE_EVT_MM_TIMER and wifiMmTimerPendingWork():
      events = events or KE_EVT_MM_TIMER
    elif events < KE_EVT_KE_TIMER and wifiKernelTimerPendingWork():
      events = events or KE_EVT_KE_TIMER
    elif events < KE_EVT_KE_MESSAGE and wifiMessagePendingWork():
      events = events or KE_EVT_KE_MESSAGE
    events
  if pending == 0: return false
  keDispatchEvent(pending)
  true

proc wifiDrainScheduledWork(): bool =
  ## Every firmware state machine is driven by events, messages and timers;
  ## none is polled from here.
  wifiDispatchScheduledEvent()

proc wifiFirmwareServiceTx*() =
  ## One scheduler turn for postponed STA frames, TX trigger and confirmation.
  if not wifiStepEnter(): return
  defer: wifiStepLeave()
  when defined(bl808m0):
    if not txlResetting():
      let work = takePostponedTxWork(regRead(ClicMtimeBase))
      if work != postponedTxNone:
        discard serviceStaPostponed(1, reconcile = work == postponedTxReconcile)
  else:
    discard wifi_nimfw_service_sta_postponed(1)
  txl_transmit_trigger()
  txl_frame_evt()

when defined(radioDiag):
  var wifiMainPhaseMaxUs: array[4, uint32]

  proc wifiMainRecordPhase(slot: int; startTick: uint64) {.inline.} =
    let elapsed = uint32(min(ticksToUs(readTick() - startTick),
                             high(uint32).uint64))
    wifiMainPhaseMaxUs[slot] = max(wifiMainPhaseMaxUs[slot], elapsed)

  proc wifi_fw_main_phase_snapshot*(snapshot: ptr array[4, uint32])
      {.exportc, cdecl.} =
    snapshot[] = wifiMainPhaseMaxUs

proc wifiFirmwareServiceStep*() =
  ## Service one firmware event. The scheduler owns idle waiting.
  if not wifiStepEnter(): return
  defer: wifiStepLeave()
  when defined(bl808m0) and defined(radioProfiler):
    let span = beginProfileSpan()
    var dispatched = false
    defer: endProfileSpan(span, prWifiFirmware, work = dispatched.uint32)
  when defined(radioDiag):
    let ctrlStart = readTick()
  wifiUpdateMacPlCtrl()
  when defined(radioDiag):
    wifiMainRecordPhase(0, ctrlStart)
    let sleepStart = readTick()
  bl_sleep_schedule()
  when defined(radioDiag):
    wifiMainRecordPhase(1, sleepStart)
  if napScheduleState == BlNapWaking: return

  when defined(radioDiag):
    let dispatchStart = readTick()

  if wifiDrainScheduledWork():
    when defined(bl808m0) and defined(radioProfiler):
      dispatched = true
  when defined(radioDiag):
    wifiMainRecordPhase(3, dispatchStart)

proc wifi_pm_wake_pending*(): bool {.exportc, cdecl.} =
  napScheduleState == BlNapWaking

proc wifi_nimfw_work_pending*(): bool {.exportc, cdecl.} =
  let saved = irqSave()
  result = wifiMainHasPendingWork()
  irqRestore(saved)

proc wifi_nimfw_next_timer_delay_us*(): int32 {.exportc, cdecl.} =
  ## Firmware timers use the MAC clock and have their own IRQ. The scheduler
  ## uses their next deadline as an additional guard against a missed wake.
  let saved = irqSave()
  defer: irqRestore(saved)
  result = high(int32)
  let now = macTimeNow()
  let kernelHead = cast[ptr KeTimerEntry](keTimerQueue.first)
  if kernelHead != nil:
    result = max(0'i32, cast[int32](kernelHead.time - now))
  if mm_timer_list.first != nil:
    result = min(result, max(0'i32,
      cast[int32](mmTimerAt(mm_timer_list.first).expiry - now)))

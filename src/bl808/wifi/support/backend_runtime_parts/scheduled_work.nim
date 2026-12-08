const WifiHostScheduledWorkBudget* {.intdefine.} = 16
  ## Bare-loop callers keep the original drain budget. A CPS work hook
  ## switches each call to one host/firmware step so other ready tasks run.

when defined(radioDiag):
  var wifiScheduledWorkMaxUs: array[6, uint32]

  proc wifiScheduledRecord(slot: int; startUs: uint64) {.inline.} =
    let elapsed = uint32(min(readMtimeUs() - startUs, high(uint32).uint64))
    wifiScheduledWorkMaxUs[slot] = max(wifiScheduledWorkMaxUs[slot], elapsed)

  proc bl808_wifi_backend_drain_timing_snapshot*(snapshot: ptr array[6, uint32])
      {.exportc, cdecl.} =
    snapshot[] = wifiScheduledWorkMaxUs

  proc bl808_wifi_backend_drain_timing_reset*() {.exportc, cdecl.} =
    wifiScheduledWorkMaxUs = default(array[6, uint32])

proc vendorScheduledWorkStep() =
  ## Firmware handled one event already. Service the host handoff once.
  if bl808WifiBackendHostIpcStatus() != 0:
    inc ipcPollIrqCount
    when defined(radioDiag):
      let irqStart = readMtimeUs()
    bl_irq_handler()
    when defined(radioDiag):
      wifiScheduledRecord(0, irqStart)
  if hostPollEnabled and loadPtr(wifiHwRaw(), 48) != nil:
    when defined(radioDiag):
      let hostStart = readMtimeUs()
    bl_main_event_handle(0, nil)
    when defined(radioDiag):
      wifiScheduledRecord(2, hostStart)
  when defined(radioDiag):
    wifiScheduledRecord(3, stepStart)
    wifiScheduledRecord(4, stepStart)
    wifiScheduledWorkMaxUs[5] = 1

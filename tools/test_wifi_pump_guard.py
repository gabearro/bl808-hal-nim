"""Check that callbacks cannot dispatch a second firmware event inline."""

from pathlib import Path

import pytest

from test_wifi_disconnect_tx import FW, procedure
from test_wifi_message_allocation import run_program


SUPPORT = FW.parent / "support"

HARNESS = r'''
const BlNapWaking = 2'u32
var
  wifiStepActive: bool
  nimFwDbgNestedPump: uint32
  napScheduleState: uint32
  fwStarted = true
  hostPollEnabled = false
  clock: uint64
  inHandler, nested, handled, macIrqPolls, hostDrains, txServices: int
  pending: int          # firmware work queued for the next step
  sleepInHandler = 0'u64
proc wifiUpdateMacPlCtrl() = discard
proc bl_sleep_schedule() = discard
proc wifiMainHasPendingWork(): bool = pending != 0
proc osSleepUs(duration: uint64)
proc handler() =
  ## A firmware handler that runs a host callback which sleeps.
  if inHandler != 0: inc nested
  inc inHandler
  inc handled
  if sleepInHandler != 0: osSleepUs(sleepInHandler)
  dec inHandler
proc wifiDrainScheduledWork(): bool =
  if pending == 0: return false
  dec pending
  handler()
  true
proc wifi_nimfw_service_sta_postponed(limit: uint32): uint32 = 0
proc txl_transmit_trigger() = discard
proc txl_frame_evt() =
  inc txServices
  handler()
proc bl808WifiBackendPollEmbEvents() = discard
proc bl808WifiBackendPollMacIrq() = inc macIrqPolls
proc vendorScheduledWorkStep() = inc hostDrains
proc wifi_pm_wake_pending(): bool = napScheduleState == BlNapWaking
proc wifiHwRaw(): pointer = nil
proc loadPtr(base: pointer; offset: int): pointer = nil
proc bl_main_event_handle(event: int; arg: pointer) = doAssert false
proc osTimerPoll() = discard
proc aosPollEvents() = discard
proc aosPollDelayedActions() = discard
proc sampleMtimeUs(value: var uint64): bool =
  value = clock
  true
proc delayMtimeUs(us: uint32) = clock += us.uint64
proc reset() =
  doAssert not wifiStepActive and inHandler == 0
  nimFwDbgNestedPump = 0
  nested = 0
  handled = 0
  macIrqPolls = 0
  hostDrains = 0
  txServices = 0
  pending = 0
  sleepInHandler = 0
'''


def source() -> str:
    main = (FW / "task_init_main.nim").read_text()
    code = HARNESS
    for name in ("wifiStepEnter", "wifiStepLeave", "wifi_nimfw_step_active",
                 "wifiFirmwareServiceTx", "wifiFirmwareServiceStep"):
        code += procedure(main, name)
    code += procedure((SUPPORT / "backend_runtime_parts/poll.nim").read_text(), "wifiBackendServiceStep")
    code += procedure((SUPPORT / "os_adapter_parts/events_tasks.nim").read_text(), "osSleepUs")
    return code


CASES = {
    "handler_sleep_does_not_reenter": r'''
reset()
pending = 2
sleepInHandler = 300
wifiBackendServiceStep()
doAssert handled == 1 and nested == 0
doAssert pending == 1 and clock == 300
doAssert nimFwDbgNestedPump == 0
doAssert macIrqPolls == 1 and hostDrains == 1 and not wifiStepActive
wifiBackendServiceStep()
doAssert handled == 2 and pending == 0 and nested == 0 and hostDrains == 2
''',
    "facade_tx_service_is_one_step": r'''
reset()
pending = 1
sleepInHandler = 200
wifiFirmwareServiceTx()
doAssert txServices == 1 and handled == 1 and nested == 0
doAssert pending == 1 and nimFwDbgNestedPump == 0 and macIrqPolls == 0
doAssert hostDrains == 0 and not wifiStepActive
reset()
wifiStepActive = true
wifiFirmwareServiceTx()
doAssert txServices == 0 and nimFwDbgNestedPump == 1
wifiStepLeave()
''',

}


@pytest.mark.parametrize("mode", ["checked", "release"])
@pytest.mark.parametrize("case", CASES)
def test_pump_guard(tmp_path: Path, mode: str, case: str) -> None:
    run_program(tmp_path, mode, source() + CASES[case], defines=("bl808WifiOpCheck",))


def test_guarded_entries() -> None:
    """Every host-side firmware entry is a step; MAC servicing is outside it."""
    main = (FW / "task_init_main.nim").read_text()
    for name in ("wifiFirmwareServiceStep", "wifiFirmwareServiceTx"):
        body = procedure(main, name)
        assert "if not wifiStepEnter(): return" in body
        assert "defer: wifiStepLeave()" in body
    poll = procedure((SUPPORT / "backend_runtime_parts/poll.nim").read_text(), "wifiBackendServiceStep")
    assert poll.index("bl808WifiBackendPollMacIrq()") < poll.index("wifiFirmwareServiceStep()")
    assert "if not wifi_nimfw_step_active() and not wifi_pm_wake_pending():" in poll
    facade = (FW.parent / "facade_parts/service_futures_parts/scheduler_hook.nim").read_text()
    service = procedure(facade, "wifiServiceRun")
    assert "wifiFirmwareServiceTx()" in service
    assert "txl_frame_evt()" not in service and "txl_transmit_trigger()" not in service

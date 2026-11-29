"""Exercise the airtime gate and completion accounting with a simulated MAC clock."""

from pathlib import Path

import pytest

from test_wifi_message_allocation import run_program


STATE = (Path(__file__).resolve().parents[1] /
         "src/bl808/wifi/ipc_host/tx_airtime.nim")
CONFIG = STATE.parent.parent / "tx_airtime_config.nim"
NATIVE_TX = ("bl808m0", "bl808WifiSplitTxSlots")


@pytest.mark.parametrize(("defines", "expected_budget"), [
    (("bl808WifiFixedTxAirtime",), 4000),
    (("WifiTxAirtimeBudgetUs=0",), 0),
    (("WifiTxAirtimeBudgetUs=6000",), 6000),
])
def test_airtime_budget_and_completion_lifetime(tmp_path, defines, expected_budget):
    code = f'''
const WifiTxDmaRecordCount = 16
const ClicMtimeBase = 0'u
const ExpectedBudgetUs = {expected_budget}
var now: uint32
proc regRead(address: uint): uint32 = now
include "{CONFIG.as_posix()}"
include "{STATE.as_posix()}"
'''
    code += r"""
static: doAssert not WifiTxAdaptiveAirtime
beginWifiTxAirtimeReport()
doAssert ipcHostTxAirtimeAllows(7000)
txAirtimeCharge(0, 2800)
doAssert ipcHostTxAirtimeAllows(0)
const Fits = max(ExpectedBudgetUs - 2800, 1).uint32
doAssert ipcHostTxAirtimeAllows(Fits)
doAssert ipcHostTxAirtimeAllows(Fits + 1) == (ExpectedBudgetUs == 0)
now = high(uint32) - 49
txAirtimeDoorbell(0)
now = 25
txAirtimeDoorbell(0)
now = 70
txAirtimeDone(0, 1'u32 shl 23)
txAirtimeDone(0, 1'u32 shl 23)
doAssert ipcHostTxAirtimeAllows(7000)
txAirtimeForget(0)
txAirtimeCharge(15, 3900)
now = 1200
txAirtimeDoorbell(15)
txAirtimeForget(15)
doAssert txAirtimePending == 0
txAirtimeCharge(3, 1300)
txAirtimeReset()
doAssert txAirtimePending == 0
let stats = finishWifiTxAirtimeReport()
doAssert stats.budgetUs == ExpectedBudgetUs.uint32
doAssert stats.deferred == (ExpectedBudgetUs > 0).uint32
doAssert stats.admitted == 3 and stats.peakPendingUs == 3900
doAssert stats.doorbells == 2 and stats.completions == 1 and stats.acked == 1
doAssert stats.latency[1] == 1 and stats.maxLatencyUs == 120
doAssert stats.resets == 1
"""
    run_program(tmp_path, "checked", code, defines=(*NATIVE_TX, "radioProfiler", *defines))


def test_release_admission_and_refund_without_profiler(tmp_path):
    code = f'''
const WifiTxDmaRecordCount = 16
include "{CONFIG.as_posix()}"
include "{STATE.as_posix()}"
static: doAssert not declared(txAirtimeReport)
static: doAssert WifiTxAdaptiveAirtime
txAirtimeCharge(0, 3900)
doAssert not ipcHostTxAirtimeAllows(101)
txAirtimeDone(0, 0)
doAssert ipcHostTxAirtimeAllows(101)
'''
    run_program(tmp_path, "checked", code, defines=NATIVE_TX)


@pytest.mark.parametrize("mode", ["checked", "firmware"])
def test_adaptive_uses_primary_done_and_refill_evidence(tmp_path, mode):
    code = f'''
const WifiTxDmaRecordCount = 16
const ClicMtimeBase = 0'u
proc regRead(address: uint): uint32 = 0
include "{CONFIG.as_posix()}"
include "{STATE.as_posix()}"
'''
    code += r"""
static: doAssert WifiTxAdaptiveAirtime
proc drain() =
  txAirtimeCharge(1, 3900)
  let wouldFit = airtimeLimitUs() - 3400
  doAssert not ipcHostTxAirtimeAllows(wouldFit)
  doAssert ipcHostTxAirtimeFitsNextStep(wouldFit) == (airtimeLimitUs() < 8000)
  txAirtimeDone(1, 0)
  txAirtimeDone(1, 0) # the linked descriptor can be observed twice
  doAssert ipcHostTxAirtimeAllows(9000) and ipcHostTxAirtimeAllows(0)

proc starve(n: int) =
  for _ in 0 ..< n:
    drain()
    ipcHostTxAirtimeObserveRefill(true, false, true, false, true)

beginWifiTxAirtimeReport()
starve(63)
doAssert airtimeLimitUs() == 4000
starve(1)
doAssert airtimeLimitUs() == 5000
for _ in 0 ..< 96:
  drain()
  txAirtimeCharge(2, 0) # normal refill even if only an exempt frame was published
  ipcHostTxAirtimeObserveRefill(true, false, true, false, true)
  txAirtimeDone(2, 0)
doAssert airtimeLimitUs() == 5000
for _ in 0 ..< 96:
  drain()
  ipcHostTxAirtimeObserveRefill(true, false, true, false, false)
doAssert airtimeLimitUs() == 5000
for reason in 0 ..< 3:
  starve(32)
  drain()
  ipcHostTxAirtimeObserveRefill(reason != 0, false, reason != 1, reason == 2, true)
  starve(32)
  doAssert airtimeLimitUs() == 5000
  txAirtimeReset()
starve(64 * 4)
doAssert airtimeLimitUs() == 8000
let up = finishWifiTxAirtimeReport()
doAssert up.changes == 4 and up.finalBudgetUs == 8000
doAssert up.ignoredRefills == 3
doAssert up.changeTrace[0] == ((5'u32 shl 28) or (1'u32 shl 27) or 64)

proc fed(n: int) =
  for _ in 0 ..< n:
    txAirtimeCharge(1, 900)
    txAirtimeDone(1, 0)
    ipcHostTxAirtimeObserveRefill(true, true, true, false, false)

beginWifiTxAirtimeReport()
txAirtimeCharge(0, 2000)
fed(127)
doAssert airtimeLimitUs() == 8000
fed(1)
doAssert airtimeLimitUs() == 7000
fed(127)
txAirtimeDone(0, 0) # slack is measured at DONE, before the replenishment
txAirtimeCharge(0, 2000)
ipcHostTxAirtimeObserveRefill(true, true, true, false, false)
doAssert airtimeLimitUs() == 7000
fed(128 * 6)
doAssert airtimeLimitUs() == 2000
let down = finishWifiTxAirtimeReport()
doAssert down.changes == 6 and down.finalBudgetUs == 2000
doAssert down.changeTrace[0] == ((7'u32 shl 28) or 128)
"""
    run_program(tmp_path, mode, code, defines=(*NATIVE_TX, "radioProfiler"))

"""Propagate a failed MAC initialization through MM and startup callers."""

from pathlib import Path
import re

import pytest

from test_wifi_disconnect_tx import FW, ROOT, procedure
from test_wifi_main_startup import backend_source
from test_wifi_message_allocation import run_program
from test_wifi_mm_reset import source as reset_source
from test_wifi_rf_power_replay import register_program_source


MAC_PLATFORM = r'''
import std/tables
var
  registers = initTable[uint, uint32]()
  writes: seq[tuple[address: uint, value: uint32]]
  accesses: seq[tuple[writing: bool, address: uint]]
  calls: seq[string]
  ready: bool
  pending: uint32
  diagnostics: int
  tx: tuple[resetInProgress: uint8]
  fw_nap_chain: array[8, uint8]
  fw_nap_chain_ptr: pointer
  bl_env: array[2, uint32]
  configLogEnabled: bool
  configLogCalls, configLogWrites: int
  nimFwDbgMacTimingE8, nimFwDbgMacTimingF0, nimFwDbgMacTimingF4: uint32
  nimFwDbgMacTimingF8, nimFwDbgMacTiming104: uint32
proc configPrintf(format: cstring; nVap, endIdx, startIdx: cint) {.cdecl.} =
  doAssert $format == "[WF] [KEY] [CFG] nVAP is %d, endidx %d, startidx %d\r\n"
  doAssert (nVap, endIdx, startIdx) == (2.cint, 12.cint, 8.cint)
  inc configLogCalls
  configLogWrites = writes.len
  calls.add("config-log")
proc blOpsFunc(offset: int): pointer =
  if offset == 4 and configLogEnabled: cast[pointer](configPrintf) else: nil
proc regRead(address: uint): uint32 =
  accesses.add((false, address))
  registers.getOrDefault(address)
proc regWrite(address: uint; value: uint32) =
  accesses.add((true, address))
  registers[address] = value
  writes.add((address, value))
proc volatileLoad(reg: ptr uint32): uint32 = regRead(cast[uint](reg))
proc volatileStore(reg: ptr uint32; value: uint32) = regWrite(cast[uint](reg), value)
proc updateReg32(reg: ptr uint32; keep, bits: uint32) =
  volatileStore(reg, (volatileLoad(reg) and keep) or bits)
proc waitMacSoftResetClear(): bool = ready
proc txControlEnv(): ptr typeof(tx) = addr tx
proc ke_evt_set(mask: uint32) = pending = pending or mask
proc assert_err(condition, file: cstring; line: cint) = inc diagnostics
proc nimFwTrace(message: string) = discard
proc phy_get_mac_freq(): uint32 =
  calls.add("clock")
  40
proc phy_get_ntx(): uint8 =
  calls.add("chains")
  0
proc me_init() = calls.add("me")
proc mm_env_init() = calls.add("mm-env")
proc vif_mgmt_init(): bool =
  calls.add("vif")
  true
proc sta_mgmt_init() = calls.add("sta")
proc td_init() = calls.add("td")
proc ps_init() = calls.add("ps")
proc txl_cntrl_init() =
  calls.add("tx")
  tx.resetInProgress = 0
proc rxl_init(): bool =
  calls.add("rx")
  true
proc mm_timer_init() = calls.add("timer")
proc scan_init() = calls.add("scan")
proc chan_init() = calls.add("chan")
proc mm_bcn_init() = calls.add("beacon")
proc ke_init() =
  calls.add("ke")
  pending = 0
proc bl_supplicant_init() = calls.add("supplicant")
proc setupMac(success: bool) =
  ready = success
  calls.setLen(0)
  writes.setLen(0)
  accesses.setLen(0)
  registers.clear()
  registers[MACHW_BASE + 0xE4] = 40
  registers[MACHW_BASE + 0xD8] = 0x0C000000'u32
  registers[MACHW_INTC_UNMASK_REG] = 0xFFFFFFFF'u32
  registers[MACHW_INTC_GEN_STATUS] = 0xFFFFFFFF'u32
  pending = 0
  diagnostics = 0
  tx.resetInProgress = 0
  configLogEnabled = false
  configLogCalls = 0
  configLogWrites = -1
'''


def mac_source() -> str:
    kernel = (FW / "kernel_mac_channel.nim").read_text()
    registers = (FW / "register_constants.nim").read_text().split("\nwhen defined", 1)[0]
    interrupt_constants = re.findall(r"^  MACHW_INTC_.*$", kernel, re.M)
    code = registers + "\nconst\n" + "\n".join(interrupt_constants) + "\n"
    code += MAC_PLATFORM + procedure(kernel, "hal_machw_disable_int")
    code += procedure(kernel, "queueMacResetRetry")
    code += register_program_source()
    code += procedure(kernel, "snapshotMacTimingRegisters")
    code += procedure(kernel, "rescaleMacTiming")
    code += procedure(kernel, "hal_machw_init") + procedure(kernel, "mm_init")
    return code + procedure((FW / "platform_bl.nim").read_text(), "bl_init")


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_failed_mac_init_stops_platform_initialization(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, mac_source() + r'''
setupMac(false)
bl_init()
doAssert calls == @["me"]
doAssert pending == 0x80000000'u32 and tx.resetInProgress == 1
doAssert writes == @[
  (MACHW_INTC_SOFT_RESET, 1'u32),
  (MACHW_INTC_UNMASK_REG, 0x7FFFFFFF'u32),
  (MACHW_INTC_GEN_STATUS, 0x7FFFFFFF'u32)]
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_mac_initialization_retry_preserves_success_order(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, mac_source() + r'''
setupMac(false)
doAssert not mm_init()
doAssert calls.len == 0 and tx.resetInProgress == 1
ready = true
calls.setLen(0)
doAssert bl_init()
doAssert calls == @["me", "clock", "chains", "mm-env", "vif",
  "sta", "td", "ps", "tx", "rx", "timer", "scan", "chan", "beacon", "ke", "supplicant"]
doAssert diagnostics == 0 and pending == 0 and tx.resetInProgress == 0
doAssert fw_nap_chain_ptr == cast[pointer](addr fw_nap_chain[0])
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_reset_request_does_not_confirm_failed_initialization(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, reset_source() + r'''
for enabled in [false, true]:
  setup(enabled)
  failInitResult = true
  doAssert mm_reset_req_handler(addr message.payload[0]) == KeMsgSaved
  doAssert confirmations.len == 0 and mmState == 255
  doAssert interrupts == enabled and irqDepth == 0
  doAssert events == @["disable", "mac-stop", "phy-stop", "me-init", "mm-init", "restore"]
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_backend_firmware_start_returns_failure_and_retries(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, backend_source() + r'''
for enabled in [false, true]:
  setup(enabled, false, 0xA5A50121'u32)
  fwStarted = false
  blReady = false
  doAssert not bl808WifiBackendFwStart()
  doAssert not fwStarted and interrupts == enabled
  doAssert "pm" notin steps and "timing" notin steps
  blReady = true
  doAssert bl808WifiBackendFwStart() and fwStarted
  let before = steps
  doAssert bl808WifiBackendFwStart()
  doAssert steps == before
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_backend_retries_after_ipc_failure(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, backend_source() + r'''
for enabled in [false, true]:
  setup(enabled, false, 0xA5A50121'u32)
  fwStarted = false
  ipcReady = false
  doAssert not bl808WifiBackendFwStart()
  doAssert not fwStarted and interrupts == enabled
  doAssert "clear-embedded" notin steps and "bl" notin steps
  ipcReady = true
  doAssert bl808WifiBackendFwStart() and fwStarted
  let before = steps
  doAssert bl808WifiBackendFwStart()
  doAssert steps == before
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_backend_retries_after_rf_failure(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, backend_source() + r'''
for enabled in [false, true]:
  setup(enabled, false, 0xA5A50121'u32)
  fwStarted = false
  rfReady = false
  doAssert not bl808WifiBackendFwStart()
  doAssert not fwStarted and interrupts == enabled
  doAssert "power-profile" notin steps and "mpif" notin steps
  rfReady = true
  doAssert bl808WifiBackendFwStart() and fwStarted
  let before = steps
  doAssert bl808WifiBackendFwStart()
  doAssert steps == before
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_backend_retries_after_rf_power_on_failure(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, backend_source() + r'''
for enabled in [false, true]:
  setup(enabled, false, 0xA5A50121'u32)
  fwStarted = false
  rfOnStatus = -1
  doAssert not bl808WifiBackendFwStart()
  doAssert not fwStarted and interrupts == enabled
  doAssert "rf-init" notin steps and "control" notin steps
  rfOnStatus = 0
  doAssert bl808WifiBackendFwStart() and fwStarted
  let before = steps
  doAssert bl808WifiBackendFwStart()
  doAssert steps == before
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_backend_stops_before_hardware_when_pm_init_fails(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, backend_source() + r'''
for enabled in [false, true]:
  setup(enabled, false, 0xA5A50121'u32)
  fwStarted = false
  pmInitStatus = -1
  doAssert not bl808WifiBackendFwStart()
  doAssert not fwStarted and interrupts == enabled
  doAssert steps == @["setup-ops", "setup-hosal", "pm-init"]
  pmInitStatus = 0
  doAssert bl808WifiBackendFwStart() and fwStarted
''')


API_PLATFORM = r'''
type
  WifiConf = object
    country: array[8, uint8]
  WifiWlanIface = object
    marker: uint32
const WifiConfCountryOff = 0
var
  staInterface, apInterface: WifiWlanIface
  wifiStarted, fwStarted, hostPollEnabled, fwReady, wifiInitialized: bool
  connectCb, disconnectCb, beaconCb, eventCb: pointer
  calls: seq[string]
  pmRegisterStatus, pmAffairStatus: cint
proc zero(p: pointer; size: uint) = zeroMem(p, size.int)
proc loadU8(p: pointer; offset: int): uint8 =
  cast[ptr UncheckedArray[uint8]](p)[offset]
proc setupBlOps() = discard
proc setupHosal() = discard
proc bl808WifiBackendTrace(message: cstring) = discard
proc bl808WifiBackendFwStart(): bool =
  calls.add("firmware")
  fwStarted = fwReady
  fwReady
proc bl606a0_wifi_init(config: pointer): CpsFuture[cint] =
  let conf = cast[ptr WifiConf](config)
  calls.add("host")
  doAssert conf.country[0] == 'U'.uint8 and conf.country[1] == 'S'.uint8
  completedLocalFuture(0.cint)
proc bl_main_phy_up(): CpsFuture[cint] =
  calls.add("phy")
  completedLocalFuture(0.cint)
proc wifi_mgmr_pm_ops_register(): cint =
  calls.add("pm-register")
  pmRegisterStatus
proc wifi_mgmr_fw_affair_ops(): cint =
  calls.add("pm-affair")
  pmAffairStatus
proc bl_rx_sm_connect_ind_cb_register(env, callback: pointer): cint =
  calls.add("connect")
  0
proc bl_rx_sm_disconnect_ind_cb_register(env, callback: pointer): cint =
  calls.add("disconnect")
  0
proc bl_rx_beacon_ind_cb_register(env, callback: pointer): cint =
  calls.add("beacon")
  0
proc bl_rx_event_register(env, callback: pointer): cint =
  calls.add("event")
  0
'''


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_public_backend_rejects_failed_firmware_start(tmp_path: Path, mode: str) -> None:
    implementation = procedure(
        (FW.parent / "support/mgmr_facade_parts/backend_init.nim").read_text(),
        "wifiBackendBeginInit",
    )
    finish = procedure(
        (FW.parent / "support/mgmr_facade_parts/backend_init.nim").read_text(),
        "wifiBackendFinishInit",
    )
    run_program(tmp_path, mode, f'import "{ROOT / "src/bl808/kernel/runtime.nim"}"\nimport "{ROOT / "src/bl808/kernel/transform.nim"}"\n' + API_PLATFORM + implementation + finish + r'''
fwReady = false
hostPollEnabled = true
staInterface.marker = 1
apInterface.marker = 2
doAssert wifiBackendBeginInit(nil).read() != 0
doAssert not fwStarted and not wifiStarted and not hostPollEnabled
doAssert staInterface.marker == 0 and apInterface.marker == 0
doAssert calls == @["firmware"]
fwReady = true
calls.setLen(0)
doAssert wifiBackendBeginInit(nil).read() == 0
doAssert wifiBackendFinishInit()
doAssert fwStarted and wifiStarted and hostPollEnabled
doAssert calls == @["firmware", "host", "phy", "pm-register", "pm-affair",
                   "connect", "disconnect", "beacon", "event"]
let before = calls
doAssert wifiBackendBeginInit(nil).read() == 0 and calls == before
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_public_backend_retries_after_pm_registration_failure(tmp_path: Path, mode: str) -> None:
    implementation = procedure(
        (FW.parent / "support/mgmr_facade_parts/backend_init.nim").read_text(),
        "wifiBackendBeginInit",
    )
    finish = procedure(
        (FW.parent / "support/mgmr_facade_parts/backend_init.nim").read_text(),
        "wifiBackendFinishInit",
    )
    run_program(tmp_path, mode, f'import "{ROOT / "src/bl808/kernel/runtime.nim"}"\nimport "{ROOT / "src/bl808/kernel/transform.nim"}"\n' + API_PLATFORM + implementation + finish + r'''
fwReady = true
pmRegisterStatus = -1
doAssert wifiBackendBeginInit(nil).read() == 0
doAssert not wifiBackendFinishInit()
doAssert not wifiStarted and not hostPollEnabled
doAssert calls == @["firmware", "host", "phy", "pm-register"]
pmRegisterStatus = 0
calls.setLen(0)
doAssert wifiBackendBeginInit(nil).read() == 0
doAssert wifiBackendFinishInit()
doAssert wifiStarted and hostPollEnabled
doAssert calls == @["firmware", "host", "phy", "pm-register",
  "pm-affair", "connect", "disconnect",
  "beacon", "event"]
''')

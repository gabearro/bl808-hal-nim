"""Exercise actual deauth construction, queue outcome, and callback contracts."""

from pathlib import Path
import re
import shutil
import subprocess

import pytest


ROOT = Path(__file__).resolve().parents[1]
FW = ROOT / "src/bl808/wifi/fw"

PLATFORM = r"""
var deauthClock: uint32
proc macTimeNow(): uint32 = deauthClock
const
  MgmtTxHardwareDone = 1'u32 shl 31
  MgmtTxSoftwareDone = 1'u32 shl 30
  MgmtTxHardwareAck = 1'u32 shl 23
  MgmtTxRetryLimit = 1'u32 shl 16
  MAX_VIFS = 2
  STA_INFO_TAB_ENTRIES = 7
  TASK_SM = 4'u8
  SmIdleState = 0'u16
  SmDisconnectingState = 10'u16
type
  Header {.packed.} = object
    frameControl, duration: uint16
    addr1, addr2, addr3: array[6, uint8]
    seqCtrl: uint16
  Hw = object
    payloadStart, payloadEnd, frameLen: uint32
  Link = object
    before: array[16, uint8]
    macHeader: array[512, uint8]
    after: array[16, uint8]
  HostTxDescView = object
    bufDesc, hwDesc, callback, callbackArg: pointer
    vifIdx, staInfoIdx, hdrLen, secTailLen: uint8
    frameLen, seqPassthrough: uint16
  Vif = object
    vifType, state, staIdx, vifIdx, probeCount: uint8
    macAddr: array[6, uint8]
    bssid: array[6, uint8]
  Sta = object
    macAddr: array[6, uint8]
    instNbr, controlPortState: uint8
  ConnectInfo = object
    vifIdx: uint8
    bssid: array[6, uint8]
  SmEnv = object
    connectInfo: pointer
    saQueryActive, saQueryRetryCount, saQueryStaIdx, saQueryStaIdxTransIdPadding: uint8
    saQueryTransId, saQueryReason: uint16
  Event = tuple[kind: string, vif: pointer, status, reason: uint16]
  ManagementReasonBodyView {.packed.} = object
    reason: uint16
var
  vifs: array[2, Vif]
  stations: array[7, Sta]
  link: Link
  hw: Hw
  desc: HostTxDescView
  env: SmEnv
  connectInfo: ConnectInfo
  allocFail, pushFail, protectionFail, micFail, noLink, noHw: bool
  mode: uint32
  getCalls, pushCalls, releases, protectCalls, micCalls: int
  events: seq[Event]

proc vifChannelForIdx(i: uint8): ptr Vif = addr vifs[i]
proc staInfoForIdx(i: uint8): ptr Sta = addr stations[i]
proc hostTxDescAt(p: pointer): ptr HostTxDescView = cast[ptr HostTxDescView](p)
proc hostTxLinkDescAt(p: pointer): ptr Link = cast[ptr Link](p)
proc hostTxDataHeader(d: ptr HostTxDescView): ptr Header =
  cast[ptr Header](addr hostTxLinkDescAt(d.bufDesc).macHeader[0])
proc hostTxHwDescAt(p: pointer): ptr Hw = cast[ptr Hw](p)
proc smEnvView(): ptr SmEnv = addr env
proc connectInfoView(p: pointer): ptr ConnectInfo = cast[ptr ConnectInfo](p)
proc smDisconnectReasonOrDefault(p: pointer): uint16 = 3
proc managementReasonBodyAt(p: pointer): ptr ManagementReasonBodyView =
  cast[ptr ManagementReasonBodyView](p)
proc c_memcpy(dst, src: pointer; size: csize_t): pointer =
  copyMem(dst, src, size.int)
  dst
proc ke_state_set(task: uint8; state: uint16) =
  doAssert task == TASK_SM
  events.add(("state", nil, state, 0'u16))
proc txl_get_seq_ctrl(): uint16 = 0x4560
proc tpc_update_frame_tx_power(vif, frame: pointer) =
  doAssert frame == addr desc
  events.add(("power", vif, 0'u16, 0'u16))
proc txl_frame_get(size: uint32): pointer =
  doAssert size == 512
  inc getCalls
  if allocFail: return nil
  desc.bufDesc = if noLink: nil else: addr link
  desc.hwDesc = if noHw: nil else: addr hw
  addr desc
proc txl_frame_release(p: pointer; callback: bool) =
  doAssert p == (addr desc) and not callback
  inc releases
proc txl_frame_push(p: pointer; ac: uint8): uint8 {.discardable.} =
  doAssert p == (addr desc) and ac == 3
  inc pushCalls
  if pushFail:
    inc releases # Failed push consumes/releases the descriptor itself.
    return 0
  1
proc sm_disconnect_process(vif: pointer; status, reason: uint16) {.cdecl.} =
  events.add(("disconnect", vif, status, reason))
proc smConnectEnd(status, reason: uint16) =
  events.add(("abort", nil, status, reason))
proc smTeardown(vif: pointer; indication: pointer = nil; disconnected = false;
                status = 0'u16; reason = 0'u16): bool {.discardable.} =
  events.add(("teardown", vif, status, reason))
proc failed(vif: pointer; status, reason: uint16) {.cdecl.} =
  events.add(("failure", vif, status, reason))
proc mfp_protect_mgmt_frame(frame: pointer; fc: uint32; category: uint32 = 0): uint32 =
  doAssert frame == (addr desc) and fc == 0xC0 and category == 0
  let header = hostTxDataHeader(addr desc)
  doAssert header.frameControl == 0xC0 and header.duration == 0
  doAssert header.addr1 == stations[desc.staInfoIdx].macAddr
  doAssert header.addr2 == vifs[desc.vifIdx].macAddr
  doAssert header.addr3 == header.addr1
  doAssert desc.hdrLen == 0 and desc.secTailLen == 0
  mode
proc txu_cntrl_protect_mgmt_frame(frame, bytes: pointer; length: uint32) =
  doAssert frame == (addr desc) and bytes == hostTxDataHeader(addr desc) and length == 24
  inc protectCalls
  if protectionFail: return
  hostTxDataHeader(addr desc).frameControl = hostTxDataHeader(addr desc).frameControl or 0x4000
  for i in 0 ..< 8: link.macHeader[24 + i] = (0xE0 + i).uint8
  desc.hdrLen = 8
  desc.secTailLen = 8
proc mfp_add_mgmt_mic(frame, bytes: pointer; length: uint32): uint32 =
  doAssert frame == (addr desc) and bytes == hostTxDataHeader(addr desc) and length == 26
  doAssert link.macHeader[24] == 3 and link.macHeader[25] == 0
  inc micCalls
  if micFail: return 0
  for i in 0 ..< 18: link.macHeader[26 + i] = (0x80 + i).uint8
  18

proc reset(vifIndex, staIndex: uint8) =
  vifs = default(typeof(vifs))
  stations = default(typeof(stations))
  for i in 0 ..< 2:
    vifs[i] = Vif(vifIdx: i.uint8, state: 1, staIdx: staIndex,
      macAddr: [0x02'u8, 1, 2, 3, 4, i.uint8])
  for i in 0 ..< 7:
    stations[i].macAddr = [0x04'u8, 5, 6, 7, 8, i.uint8]
  desc = HostTxDescView(hdrLen: 0xEE, secTailLen: 0xDD)
  hw = Hw(payloadStart: 0x1000, payloadEnd: 0x11FF, frameLen: 516)
  for b in link.before.mitems: b = 0xA5
  for b in link.after.mitems: b = 0x5A
  for b in link.macHeader.mitems: b = 0xCC
  # Deliberately disagree with the requested VIF/peer: disconnect must not
  # fetch its destination or VIF from the old connection-info pointer.
  connectInfo = ConnectInfo(vifIdx: 1 - vifIndex,
    bssid: [0x10'u8, 0x11, 0x12, 0x13, 0x14, 0x15])
  env.connectInfo = addr connectInfo
  allocFail = false
  pushFail = false
  protectionFail = false
  micFail = false
  noLink = false
  noHw = false
  getCalls = 0
  pushCalls = 0
  releases = 0
  protectCalls = 0
  micCalls = 0
  events.setLen(0)
"""

CHECKS = r"""
proc resetAll(vif, station: uint8) =
  reset(vif, station)
  deauthClock = 0
  smOwn = default(typeof(smOwn))
  smGo(SmIdleState)  # SM's live operation, as after sm_init
  events.setLen(0)

for vif in 0'u8 .. 1'u8:
  for station in 0'u8 .. 6'u8:
    for requestedMode in 0'u32 .. 2'u32:
      for direct in [false, true]:
        resetAll(vif, station)
        mode = requestedMode
        if direct:
          sm_disconnect(vif)
        else:
          sm_handle_connection(vif, 0x1234'u16,
            cast[pointer](sm_disconnect_deauth_cfm), cast[pointer](failed))
        doAssert getCalls == 1 and pushCalls == 1 and releases == 0
        # State 10 is entered once the frame is built, just before the push.
        doAssert events.len == 2 and events[0].kind == "power" and
          events[1] == ("state", nil, SmDisconnectingState, 0'u16),
          "cleanup happened before TX confirmation"
        doAssert desc.vifIdx == vif and desc.staInfoIdx == station
        # The frame carries the deauthentication wait's stamp, not the VIF.
        doAssert smOwn.teardown == tdDeauthWait and smDeauthConfirmed(desc.callbackArg)
        doAssert smGuardArmed
        let header = hostTxDataHeader(addr desc)
        doAssert header.seqCtrl == 0x4560
        let bodyOffset = if requestedMode == 1: 32 else: 24
        let frameLen = case requestedMode
          of 1: 42'u32
          of 2: 44'u32
          else: 26'u32
        doAssert header.frameControl == (if requestedMode == 1: 0x40C0'u16 else: 0x00C0'u16)
        doAssert link.macHeader[bodyOffset] == 3 and link.macHeader[bodyOffset + 1] == 0
        doAssert protectCalls == (if requestedMode == 1: 1 else: 0)
        doAssert micCalls == (if requestedMode == 2: 1 else: 0)
        doAssert hw.payloadStart == 0x1000 and hw.payloadEnd == 0x1000 + frameLen - 1
        doAssert hw.frameLen == frameLen + 4
        for i in 0 ..< 16:
          doAssert link.before[i] == 0xA5 and link.after[i] == 0x5A
        let callback = cast[proc(p: pointer; status: uint32) {.cdecl.}](desc.callback)
        callback(desc.callbackArg, 0x80000001'u32)
        doAssert events.len == 3
        doAssert events[2] == ("disconnect", cast[pointer](addr vifs[vif]), 19'u16, 3'u16)
        # A confirmation of an earlier wait is stale once SM moved on.
        smGo(SmIdleState)
        doAssert not smGuardArmed
        callback(desc.callbackArg, 0x80000001'u32)
        doAssert events.len == 4 and events[3].kind == "state"

for failure in 0 .. 5:
  for direct in [false, true]:
    resetAll(1, 4)
    mode = if failure == 2: 1 else: 2
    case failure
    of 0: allocFail = true
    of 1: pushFail = true
    of 2: protectionFail = true
    of 3: micFail = true
    of 4: noLink = true
    of 5: noHw = true
    else: discard
    if direct: sm_disconnect(1)
    else: sm_handle_connection(1, 0xABCD, cast[pointer](sm_disconnect_deauth_cfm), cast[pointer](failed))
    doAssert pushCalls == (if failure == 1: 1 else: 0)
    doAssert releases == (if failure == 0: 0 else: 1)
    doAssert events[^1] == ((if direct: "disconnect" else: "failure"),
      cast[pointer](addr vifs[1]), (if direct: 20'u16 else: 0xABCD'u16), 3'u16)
    var notifications = 0
    for event in events:
      if event.kind in ["failure", "disconnect"]: inc notifications
    doAssert notifications == 1

for invalid in [2'u8, 255'u8]:
  resetAll(0, 0)
  sm_disconnect(invalid)
  doAssert getCalls == 0 and events.len == 0
for kind in 0 .. 2:
  resetAll(0, 0)
  case kind
  of 0: vifs[0].state = 0
  of 1: vifs[0].vifType = 2
  else: vifs[0].staIdx = 255
  sm_disconnect(0)
  doAssert getCalls == 0 and pushCalls == 0

# A teardown in progress already ends the link: no second deauthentication.
resetAll(1, 4)
sm_disconnect(1)
doAssert pushCalls == 1
sm_disconnect(1)
doAssert pushCalls == 1 and getCalls == 1

# The guard ends a wait whose frame never confirms, as a flush would.
resetAll(1, 4)
sm_disconnect(1)
smDeauthGuardExpired(desc.callbackArg)
doAssert events[^1] == ("disconnect", cast[pointer](addr vifs[1]), 19'u16, 3'u16)
smDeauthGuardExpired(desc.callbackArg)
doAssert events[^1].kind == "disconnect"

# The shared abort path can still queue deauth while connection is incomplete.
resetAll(1, 3)
vifs[1].state = 0
mode = 0
sm_handle_connection(1, 24, cast[pointer](sm_connect_abort_deauth_cfm), cast[pointer](failed))
doAssert getCalls == 1 and pushCalls == 1 and releases == 0
let abortCallback = cast[proc(p: pointer; status: uint32) {.cdecl.}](desc.callback)
abortCallback(desc.callbackArg, 0xFFFFFFFF'u32)
doAssert events[^1] == ("abort", nil, 23'u16, 3'u16)

for recoverAfter in 1 .. 3:
  resetAll(1, 4)
  mode = 1
  sm_disconnect(1)
  for attempt in 1 .. recoverAfter:
    let callback = cast[proc(p: pointer; status: uint32) {.cdecl.}](desc.callback)
    let stamp = desc.callbackArg
    callback(stamp, if recoverAfter < 3 and attempt == recoverAfter:
      0x80800000'u32 else: 0x80010700'u32)
    if attempt < recoverAfter:
      doAssert smOwn.teardown == tdDeauthWait and not smDeauthConfirmed(stamp)
      doAssert smGuardArmed and pushCalls == attempt
      let retry = cast[proc(env: pointer) {.cdecl.}](smOwn.guard.callback)
      retry(opStampEnv(smOwn.guard.env))
      doAssert pushCalls == attempt + 1 and protectCalls == pushCalls
  doAssert events[^1] == ("disconnect", cast[pointer](addr vifs[1]), 19'u16, 3'u16)

resetAll(1, 4)
mode = 1
sm_disconnect(1)
let noAck = cast[proc(p: pointer; status: uint32) {.cdecl.}](desc.callback)
noAck(desc.callbackArg, 0x80010700'u32)
let retryStamp = opStampEnv(smOwn.guard.env)
let retry = cast[proc(env: pointer) {.cdecl.}](smOwn.guard.callback)
allocFail = true
retry(retryStamp)
doAssert pushCalls == 1 and getCalls == 2
doAssert events[^1] == ("disconnect", cast[pointer](addr vifs[1]), 19'u16, 3'u16)

resetAll(1, 4)
mode = 1
sm_disconnect(1)
deauthClock = SmDeauthGuardLimitUs - 1
noAck(desc.callbackArg, 0x80010700'u32)
doAssert pushCalls == 1 and getCalls == 1
doAssert events[^1] == ("disconnect", cast[pointer](addr vifs[1]), 19'u16, 3'u16)
"""


FAKE_EVENT_DISPATCH = r'''
proc keInvokeEvent(index: uint32): bool =
  let entry = keEvtHandlers[index]
  if entry.handler == nil: return false
  cast[proc(param: pointer) {.cdecl.}](entry.handler)(entry.param)
  true
'''


def procedure(source: str, name: str) -> str:
    start = re.search(rf"^proc {name}\*?\(", source, re.M)
    assert start
    end = re.search(r"^(?:proc|template|func|\{\.emit:) ", source[start.end():], re.M)
    return source[start.start():start.end() + end.start() if end else len(source)]


def tx_host_completion_source(source: str) -> str:
    start = source.index("type TxHostCompletion = enum")
    end = source.index("proc txl_cfm_evt*(", start)
    return source[start:end]


def tx_completion_event_source(source: str) -> str:
    # The preceding procedure's source includes the completion-kind declaration.
    start = source.index("proc txlCfmPending(")
    end = source.index("proc txl_cfm_flush*(", start)
    return source[start:end]


def scan_machine_source(*names: str, record: bool = True) -> str:
    """scan_machine.nim's owner records (scanOwn, scanuOwn; `record`) and its
    named procs, in file order. op.nim must already be in the program; the
    fixture supplies the kernel calls the procs make."""
    machine = (FW / "scan_machine.nim").read_text().replace(" {.wifiCtrl.}", "")
    code = ""
    if record:
        code += machine[machine.index("type\n  ScanOwner"):machine.index("template stampOf")]
        code += machine[machine.index("template stampOf"):machine.index("\n", machine.index("template stampOf")) + 1]
    order = re.findall(r"^proc (\w+)", machine, re.M)
    for name in order:
        if name in names:
            code += procedure(machine, name)
    missing = set(names) - set(order)
    assert not missing, missing
    return code


def ps_machine_source(*names: str, record: bool = True) -> str:
    """ps_machine.nim's owner record (PsKind, PsOwner, psOwn; `record`) and its
    named procs, in file order. op.nim and the MmVifIdentity layout must
    already be in the program; the fixture supplies the calls the procs make."""
    machine = (FW / "ps_machine.nim").read_text().replace(" {.wifiCtrl.}", "")
    code = ""
    if record:
        code += machine[machine.index("type\n  PsKind"):machine.index("proc psStart")]
    order = re.findall(r"^proc (\w+)", machine, re.M)
    for name in order:
        if name in names:
            code += procedure(machine, name)
    missing = set(names) - set(order)
    assert not missing, missing
    return code


def ps_pm_source(declare: bool = True) -> str:
    """ps_machine.nim's PM-bit procs (psDwellBegin, psDwellEnd, psAwake) over a
    minimal record, for channel fixtures: `psOwn.pm = true` is a station PS
    keeps asleep. The fixture supplies psEnvView (statusFlags), irqSave,
    irqRestore and blmac_pwr_mgt_setf, and `psOwn` itself unless `declare`."""
    return (("\nvar psOwn: tuple[pm: bool]\n" if declare else "\n")
            + ps_machine_source("psDwellBegin", "psDwellEnd", "psAwake", record=False))


def scanu_request_current() -> str:
    """scan_machine.nim's scanuRequestCurrent, for fixtures that model SCANU's
    operation as `scanuOwn: tuple[op: tuple[serial: uint32]]`: a new SCANU
    request is `inc scanuOwn.op.serial`."""
    machine = (FW / "scan_machine.nim").read_text()
    return ("\nwhen not compiles(opCurrent((serial: 0'u32), 0'u32)):\n"
            "  proc opCurrent(op: tuple[serial: uint32]; stamp: uint32): bool = stamp == op.serial\n"
            + procedure(machine, "scanuRequestCurrent"))


# The platform station_sm.nim needs, for fixtures that do not model it.
SM_TIMER = r'''
when not declared(MmTimerView):
  type MmTimerView = object
    link, callback: pointer
    env, expiry: uint32
when not declared(mm_timer_clear):
  var smGuardArmed: bool
  proc mm_timer_clear(timer: pointer) = smGuardArmed = false
'''
SM_WAIT = r'''
when not declared(mm_timer_set):
  proc mm_timer_set(timer: pointer; target: uint32) = smGuardArmed = true
when not declared(macTimeNow):
  proc macTimeNow(): uint32 = 0
when not declared(smDeauthPostponed):
  var smDeauthOffChannel: bool  # the VIF is away from its channel
  proc smDeauthPostponed(): bool = smDeauthOffChannel
'''
# smGo frees a reply SM reserved and no replier took, and a deferred
# auth/assoc request still parked (station_sm.nim).
SM_FREE = r'''
when not declared(keMsgHdrFromPayload):
  proc keMsgHdrFromPayload(p: pointer): pointer = p
when not declared(ke_msg_free):
  proc ke_msg_free(p: pointer) = doAssert false, "no reply was reserved"
when not declared(smDeferredCancel):
  proc smDeferredCancel() = discard
'''
SM_SA_QUERY = r'''
when not declared(smSaQueryEnd):
  proc smSaQueryEnd() = discard
'''
SM_RELEASE = r'''
when not declared(smActivationCancel):
  proc smActivationCancel() = discard
when not declared(smBssCancel):
  proc smBssCancel() = discard
when not declared(smCleanupCancel):
  proc smCleanupCancel() = discard
when not declared(ke_msg_free):
  proc ke_msg_free(p: pointer) = doAssert false, "an abandoned attempt released a message"
'''

SM_TEARDOWN = ("smGo", "smDeauthConfirmed", "smDeauthVif", "smAbandon",
               "smTeardown", "smDeauthGuardExpired", "smDeauthWait")


def station_sm_source(*names: str, record: bool = True) -> str:
    """op.nim, station_sm.nim's record and its named procs (default: smGo).

    The fixture supplies TASK_SM, the SM states, ke_state_set and, for the
    teardown procs, smCleanupBegin and what smAbandon releases."""
    names = names or ("smGo",)
    sm = (FW / "station_sm.nim").read_text().replace(" {.wifiCtrl.}", "")
    code = ""
    if record:
        code += (FW / "op.nim").read_text() + SM_TIMER + sm[sm.index("type\n"):sm.index("proc smGo(")]
    if "smGo" in names:
        code += SM_FREE
    if "smDeauthWait" in names:
        code += SM_WAIT
    if "smDeauthWait" in names or "smTeardown" in names:
        code += SM_SA_QUERY
    if "smAbandon" in names:
        code += SM_RELEASE
    if "smDeauthWait" in names:
        index = names.index("smDeauthWait")
        names = names[:index] + ("smArmDeauthGuard",) + names[index:]
    return code + "".join(procedure(sm, name) for name in names)


def test_disconnect_frame_and_completion(tmp_path: Path) -> None:
    nim = shutil.which("nim")
    if nim is None:
        pytest.skip("nim is not installed")
    sm = (FW / "scan_station_ap_me.nim").read_text()
    tasks = (FW / "task_handlers.nim").read_text()
    source = PLATFORM + "proc txlFrameCallbackCurrent(): bool = true\n"
    source += "const VIF_TYPE_STA = 0'u8\n" + station_sm_source(
        "smGo", "smDeauthConfirmed", "smDeauthVif", "smDeauthGuardExpired", "smDeauthWait")
    source += procedure(sm, "me_build_deauthenticate")
    source += "type MacDataFrameHeaderView = Header\n" + procedure(sm, "copyTxMacHeaderAddresses")
    source += procedure(sm, "smSendDisconnectDeauth")
    source += procedure(sm, "smRetryProtectedDeauth")
    source += procedure(sm, "smScheduleProtectedDeauthRetry")
    source += procedure(sm, "sm_disconnect_deauth_cfm")
    source += procedure(sm, "sm_connect_abort_deauth_cfm")
    source += procedure(sm, "sm_handle_connection")
    source += procedure(tasks, "sm_disconnect") + CHECKS
    path = tmp_path / "disconnect.nim"
    path.write_text(source)
    result = subprocess.run(
        [nim, "c", "-r", "--skipParentCfg:on", "--skipProjCfg:on", "--skipUserCfg:on",
         "--checks:on", f"--nimcache:{tmp_path / 'nimcache'}", f"-o:{tmp_path / 'check'}", str(path)],
        cwd=ROOT, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    )
    assert result.returncode == 0, result.stdout

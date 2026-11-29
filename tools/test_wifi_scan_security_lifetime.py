"""Check directed scan security updates across SM, SCANU and cache retirement.

scanu_frame_handler's directed-scan block calls the supplicant's parse and
notify callbacks, the trace, the BSS helpers and the WPS callback; any of
them may run SM code that ends the attempt (smGo: a new SM operation), and a
host prune may replace the cached result. After each such call the block
re-checks frameOwnerCurrent: the result slot's generation, SCANU's request
(scanuRequestCurrent) and, for a directed scan, SM's operation stamp taken
before the block. These programs extract
the real templates and the real security section and WPS tail.
"""

from pathlib import Path
import re
import textwrap

import pytest

from test_wifi_disconnect_tx import FW, procedure
from test_wifi_message_allocation import WIFI_WORD_LAYOUT, run_program
from test_wifi_scan_credentials import PLATFORM, WRAPPER
from test_wifi_scan_rx_admission import scanu_forward_frame, scanu_frame_owner_type


def owner_check(scan: str, name: str) -> str:
    body = procedure(scan, name)
    start = body.index("  template requireFrameOwner() =")
    end = start + len(body[start:].splitlines()[0]) + 1
    while body[end:].startswith("    "):
        end += len(body[end:].splitlines()[0]) + 1
    return body[start:end]


def base() -> str:
    layout = (FW / "layout_types.nim").read_text()
    scan = (FW / "scan_station_ap_me.nim").read_text()
    types = WIFI_WORD_LAYOUT + "type\n"
    for name in ["ConnectInfoView", "ConnectInfoCredentialOverlay", "VifSecurityOverlay",
                 "ScanuCachedSsid",
                 "ScanuResultEntry", "ScanSsidSlotView", "WpsScanCallbackView",
                 "WpsScanCallbackBuffer"]:
        types += re.search(rf"(?ms)^  {name}[^\n]*\n.*?(?=\n\n)", layout).group(0) + "\n"
    code = types + "var hook: proc(point: string)\nproc fire(point: string) =\n  if hook != nil: hook(point)\n"
    platform = PLATFORM.replace("vifIdx, vifType: uint8", "vifIdx, vifType, staIdx: uint8")
    platform = platform.replace("  Env = object\n", "  Env = object\n    paramPtr: pointer\n")
    code += platform
    code = code.replace("  if parseFails: cast[pointer](1) else: nil", "  fire(\"parse\")\n  if parseFails: cast[pointer](1) else: nil", 1)
    for name, replacement in {
        "notifySecurity": 'proc notifySecurity(data: pointer) {.cdecl.} =\n  inc notifications\n  fire("notify")\n',
        "nimFwTrace2U32": 'proc nimFwTrace2U32(tag: string; a, b: uint32) = fire("trace")\n',
        "me_bw_check": 'proc me_bw_check(p: pointer) =\n  inc finalized\n  fire("bw")\n',
        "me_extract_power_constraint": 'proc me_extract_power_constraint(data: pointer; length: uint32; output: pointer) = fire("power")\n',
        "me_extract_country_reg": 'proc me_extract_country_reg(data: pointer; length: uint32; output: pointer) = fire("country")\n',
    }.items():
        code = code.replace(procedure(code, name), replacement, 1)
    code += (FW / "op.nim").read_text() + r'''
const TASK_SM = 4'u8
const WifiKeyMgmtSae = 1024'u32
const WifiAuthMaskSae = 1024'u32
var
  smOwn: tuple[op: Op]        # SM's operation (station_sm.nim)
  scanuOwn: tuple[op: Op]     # SCANU's operation (scan_machine.nim)
  cached: ScanuCachedSsid
  request: uint32
  replacementConnection: ConnectInfoCredentialOverlay
  forwards, published: int
  wpsFunction, wps_cbs: pointer
  entry: ScanuResultEntry
proc smEnvView(): ptr SmEnvView = addr station
proc vifChannelForIdx(index: uint8): ptr Vif = addr vif
proc ke_state_get(task: uint8): uint16 = station.state.uint16
proc ke_msg_forward_and_change_id(p: pointer; id: uint16; dst, src: uint8) = inc forwards
proc wpsNotify(p: pointer) {.cdecl.} = fire("wps")
proc prepare() =
  hook = nil
  setup(8, true)
  protocol = "rsn"
  selectedAuth = 2
  vif.vifType = VIF_TYPE_STA
  vif.staIdx = 0xFF
  scanu_env.paramPtr = addr request
  discard opGo(scanuOwn.op)
  discard opGo(smOwn.op)
  cached = ScanuCachedSsid(generation: 9)
  replacementConnection = connection
  forwards = 0
  published = 0
  wpsFunction = cast[pointer](wpsNotify)
  wps_cbs = addr wpsFunction
proc replaceOwner(action: int) =
  ## What a callback can do: SM ends the attempt and a new one starts on a
  ## new connection (0), SM moves on (1), the STA VIF is removed (2: SM
  ## abandons the attempt), SM changes state (3) - each an smGo, a new SM
  ## operation; SCANU's request ends (4); a host prune replaces the result
  ## slot (5).
  case action
  of 0:
    discard opGo(smOwn.op)
    station.connectInfo = addr replacementConnection.base
  of 1, 2: discard opGo(smOwn.op)
  of 3:
    discard opGo(smOwn.op)
    station.state = 2
  of 4: discard opGo(scanuOwn.op)
  else: inc cached.generation
  security.cipher = 0x55
  security.keyMgmt = 0x11223344
  vif.capabilityInfo = 0x1234
  ap.securityFlags = 0x12340000
  assoc.rsnIeLen = 99
  connection.base.channelDuration = 0xAABBCC00'u32
  replacementConnection.base.channelDuration = 0xAABBCC00'u32
  scanu_env.directedFound = 77
proc snapshot(): auto =
  (connection, replacementConnection, security, station, vif, ap, assoc,
   assocSecIeStore, scanu_env, notifications, finalized)
'''
    code += procedure((FW / "scan_machine.nim").read_text(), "scanuRequestCurrent")
    code += procedure(scan, "scanuConnectionKeyLength") + procedure(scan, "scanuApplyLegacyCredentialPolicy")
    code += scanu_frame_owner_type(scan) + scanu_forward_frame(scan)
    for name in ("scanuFrameOwnerCurrent", "scanuParseSecurityIe"):
        code += procedure(scan, name)
    return code


def context(scan: str, name: str, check_sm: str = "true") -> str:
    return f'''
  let owner = ScanuFrameOwner(request: scanu_env.paramPtr, cached: addr cached,
    epoch: scanuOwn.op.serial, generation: cached.generation,
    checkSm: {check_sm}, smStamp: if {check_sm}: smOwn.op.serial else: 0'u32)
''' + owner_check(scan, name)


def security_source() -> str:
    scan = (FW / "scan_station_ap_me.nim").read_text()
    body = procedure(scan, "scanuConfigureDirected")
    section = body[body.index("    securityState.connected = connectInfo.authRetryGate\n"):]
    section = section[:section.index("\n  true")]
    wrapper = WRAPPER.replace("  template requireFrameOwner() = discard\n", "")
    wrapper = wrapper.replace("proc exercise() =\n", "proc configure(): bool =\n" +
                              context(scan, "scanuConfigureDirected"), 1)
    return base() + wrapper + textwrap.indent(textwrap.dedent(section), "  ") + r'''
  true
proc exercise() =
  if not configure(): scanuForwardFrame(addr request)
'''


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_security_callbacks_stop_retired_updates(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, security_source() + r'''
for point in ["parse", "trace", "notify", "bw", "power", "country"]:
  for action in 0 .. 5:
    prepare()
    var fired = false
    var expected: typeof(snapshot())
    hook = proc(at: string) =
      if at != point or fired: return
      fired = true
      replaceOwner(action)
      expected = snapshot()
    exercise()
    doAssert fired and snapshot() == expected, "retired update after " & point
    doAssert forwards == 1
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_current_security_owner_completes(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, security_source() + r'''
for family in ["wpa", "rsn"]:
  for failure in [false, true]:
    prepare()
    protocol = family
    parseFails = failure
    exercise()
    doAssert forwards == 0
    doAssert notifications == (not failure).int
    doAssert finalized == (not failure).int
    doAssert scanu_env.directedFound == (not failure).uint8
''')


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_security_ie_copy_preserves_complete_length(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, security_source() + r'''
for size in [6, 128, 129, 255, 256, 257]:
  prepare()
  protocol = "rsn"
  informationElement[0] = 48
  informationElement[1] = (size - 2).uint8
  for i in 2 ..< size: informationElement[i] = (i mod 251).uint8
  parserLength = size.uint8
  assocSecIeStore = default(typeof(assocSecIeStore))
  exercise()
  if size <= 255:
    doAssert forwards == 0 and parserCalls == 1 and notifications == 1
    doAssert assoc.rsnIeLen == size.uint8
    for i in 0 ..< size:
      doAssert assocSecIeStore[0][i] == informationElement[i]
    for i in size ..< assocSecIeStore[0].len:
      doAssert assocSecIeStore[0][i] == 0
  else:
    # The parser callback takes a uint8 total length, so these IEs are
    # rejected before the copy branch and never forwarded as accepted BSSes.
    doAssert forwards == 0 and parserCalls == 0 and notifications == 0
    doAssert assoc.rsnIeLen == 0
    for byte in assocSecIeStore[0]: doAssert byte == 0
''')


def test_directed_owner_is_bound_before_use() -> None:
    scan = (FW / "scan_station_ap_me.nim").read_text()
    body = procedure(scan, "scanuConfigureDirected")
    assert body.index("directedConnection = smEnvView().connectInfo") < \
        body.index("owner.smStamp = smOwn.op.serial") < \
        body.index("owner.checkSm = true") < body.index("let connectInfoPtr = directedConnection")
    assert "connectInfoView(directedConnection).vifIdx != scanVifIdx" in body
    publisher = procedure(scan, "scanuPublishFrameResult")
    assert "scanuFrameOwnerCurrent(owner)" in publisher
    receiver = procedure(scan, "scanuReceiveFrame")
    assert "if bfOn != 0:" in receiver and "not scanuConfigureDirected(owner," in receiver


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_callback_releases_connection(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, security_source() + r'''
proc malloc(n: csize_t): pointer {.importc, header: "<stdlib.h>".}
proc free(p: pointer) {.importc, header: "<stdlib.h>".}
for point in ["parse", "notify"]:
  prepare()
  let retired = cast[ptr ConnectInfoCredentialOverlay](malloc(sizeof(ConnectInfoCredentialOverlay).csize_t))
  retired[] = connection
  station.connectInfo = addr retired.base
  var fired = false
  var expected: typeof(snapshot())
  hook = proc(at: string) =
    if at != point or fired: return
    fired = true
    replaceOwner(0)
    free(retired)
    expected = snapshot()
  exercise()
  doAssert fired and snapshot() == expected and forwards == 1
''')


def wps_source() -> str:
    scan = (FW / "scan_station_ap_me.nim").read_text()
    body = procedure(scan, "scanuReceiveFrame").split("  # WPS callback\n", 1)[1]
    support = r'''
const WPS_OUI = [0'u8, 0x50, 0xF2, 4]
proc mac_vsie_find(p: pointer; n: uint32; oui: pointer; size: uint32): pointer = addr informationElement[0]
proc scanuPublishFrameResult(frame: pointer; frameLen: uint16; payloadLen: uint32;
    item: ptr ScanuResultEntry;
    owner {.byref.}: ScanuFrameOwner; count, bfOn: uint8) =
  if bfOn != 0: doAssert owner.checkSm and opCurrent(smOwn.op, owner.smStamp)
  else: doAssert not owner.checkSm and owner.smStamp == 0
  inc published
proc exerciseWps(directed: bool) =
'''
    wrapper = context(scan, "scanuReceiveFrame", "directed") + r'''
  let frame = cast[pointer](addr request)
  let bfOn = directed.uint8
  let scanResultEntry = addr entry
  var ssidScratch = ScanSsidSlotView(length: 4)
  let ieStart = cast[pointer](addr informationElement[0])
  let ieLen = informationElement.len.uint32
  let wpaIePtr = if protocol == "wpa": ieStart else: nil
  let rsnIePtr = if protocol == "rsn": ieStart else: nil
  let numSsids = 1'u8
  let totalLen = 36'u16
  let len = 68'u32
'''
    return base() + support + wrapper + body


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_wps_callback_respects_owners(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, wps_source() + r'''
for directed in [false, true]:
  for action in 0 .. 5:
    prepare()
    var fired = false
    hook = proc(point: string) =
      if point == "wps":
        fired = true
        replaceOwner(action)
    exerciseWps(directed)
    let retired = directed or action >= 4
    doAssert fired
    doAssert published == (not retired).int and forwards == retired.int
''')


SM_CHECK = "(not owner.checkSm or opCurrent(smOwn.op, owner.smStamp))"
MUTANTS = {
    # The directed scan no longer checks SM's operation after the callbacks.
    "sm_stamp": (SM_CHECK, "true"),
    # Nor SCANU's request or the result slot.
    "owns_result": (
        "scanuRequestCurrent(owner.request, owner.epoch) and owner.cached != nil and\n"
        "    owner.cached.generation == owner.generation and",
        "true and",
    ),
}


@pytest.mark.parametrize("mutant", MUTANTS)
@pytest.mark.parametrize("program", ["security", "wps"])
def test_owner_rechecks_are_load_bearing(tmp_path: Path, mutant: str, program: str) -> None:
    """Each part of frameOwnerCurrent is what stops a retired update: drop it
    and the callback tests fail."""
    old, new = MUTANTS[mutant]
    if program == "security":
        code = security_source() + r'''
for point in ["parse", "notify"]:
  for action in 0 .. 5:
    prepare()
    var fired = false
    var expected: typeof(snapshot())
    hook = proc(at: string) =
      if at != point or fired: return
      fired = true
      replaceOwner(action)
      expected = snapshot()
    exercise()
    doAssert fired and snapshot() == expected, "retired update after " & point
'''
    else:
        code = wps_source() + r'''
for action in 0 .. 5:
  prepare()
  hook = proc(point: string) =
    if point == "wps": replaceOwner(action)
  exerciseWps(true)
  doAssert published == 0 and forwards == 1, "retired directed result published"
'''
    assert code.count(old) == 1, mutant
    with pytest.raises(AssertionError, match="AssertionDefect"):
        run_program(tmp_path, "checked", code.replace(old, new, 1))

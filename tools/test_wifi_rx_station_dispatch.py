"""AP indications have no host handler in a station-only image."""

from pathlib import Path

import pytest

from test_wifi_disconnect_tx import procedure
from test_wifi_message_allocation import run_program


ROOT = Path(__file__).resolve().parents[1]
DISPATCH = ROOT / "src/bl808/wifi/rx/dispatch.nim"

PLATFORM = r'''
type MsgCbProc = proc(hw, cmd, msg: pointer): cint {.cdecl.}
const
  TaskMM = 0'u16
  TaskScanu = 1'u16
  TaskMe = 2'u16
  TaskSm = 3'u16
  TaskApm = 4'u16
  TaskCfg = 5'u16
  MmChannelSwitchI = 1'u16
  MmChannelPreSwitchI = 2'u16
  MmRemainOnChannelExpI = 3'u16
  MmPsChangeI = 4'u16
  MmTrafficReqI = 5'u16
  MmChannelSurveyI = 6'u16
  MmRssiStatusI = 7'u16
  ScanuStartCfmI = 1'u16
  ScanuJoinCfmI = 2'u16
  ScanuResultI = 3'u16
  MeTkipMicFailureI = 1'u16
  MeTxCreditsUpdateI = 2'u16
  SmConnectI = 1'u16
  SmDisconnectI = 2'u16
  SmStaAddI = 3'u16
  ApmStaAddI = 1'u16
  ApmStaDelI = 2'u16
proc msgTask(id: uint16): uint16 = id shr 8
proc msgIndex(id: uint16): uint16 = id and 255
proc blCommonInd(hw, cmd, msg: pointer): cint {.cdecl.} = 1
proc blRxChanSwitchInd(hw, cmd, msg: pointer): cint {.cdecl.} = 2
proc blRxRssiStatusInd(hw, cmd, msg: pointer): cint {.cdecl.} = 3
proc blRxScanuStartCfm(hw, cmd, msg: pointer): cint {.cdecl.} = 4
proc blRxScanuJoinCfm(hw, cmd, msg: pointer): cint {.cdecl.} = 5
proc blRxScanuResultInd(hw, cmd, msg: pointer): cint {.cdecl.} = 6
proc blRxSmConnectInd(hw, cmd, msg: pointer): cint {.cdecl.} = 7
proc blRxSmDisconnectInd(hw, cmd, msg: pointer): cint {.cdecl.} = 8
proc blRxSmStaAddInd(hw, cmd, msg: pointer): cint {.cdecl.} = 9
proc blRxApmStaAddInd(hw, cmd, msg: pointer): cint {.cdecl.} = 10
proc blRxApmStaDelInd(hw, cmd, msg: pointer): cint {.cdecl.} = 11
'''

CHECKS = r'''
proc id(task, index: uint16): uint16 = (task shl 8) or index
doAssert rxHandlerFor(id(TaskSm, SmConnectI)) == blRxSmConnectInd
doAssert rxHandlerFor(id(TaskApm, 99)) == nil
when defined(bl808WifiStationOnly):
  doAssert rxHandlerFor(id(TaskApm, ApmStaAddI)) == nil
  doAssert rxHandlerFor(id(TaskApm, ApmStaDelI)) == nil
else:
  doAssert rxHandlerFor(id(TaskApm, ApmStaAddI)) == blRxApmStaAddInd
  doAssert rxHandlerFor(id(TaskApm, ApmStaDelI)) == blRxApmStaDelInd
'''


@pytest.mark.parametrize("mode", ["checked", "firmware"])
@pytest.mark.parametrize("station_only", [False, True])
def test_ap_indications_are_station_only_dead_paths(
    tmp_path: Path, mode: str, station_only: bool
) -> None:
    code = PLATFORM + procedure(DISPATCH.read_text(), "rxHandlerFor") + CHECKS
    defines = ("bl808WifiStationOnly",) if station_only else ()
    run_program(tmp_path, mode, code, defines=defines)

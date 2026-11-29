"""Check ME startup calls only the managers available in each Wi-Fi image."""

from pathlib import Path
import shutil
import subprocess

import pytest

from test_wifi_disconnect_tx import procedure


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "src/bl808/wifi/fw/scan_station_ap_me.nim"

PLATFORM = r"""
type MeEnv = object
  requesterId: uint8
const
  TASK_NONE = 255'u8
  TASK_ME = 3'u8
  MeIdleState = 0'u16
var
  me_env: array[136, uint8]
  calls: seq[string]
  apInitCount: int
proc meControlReset() = calls.add("control")
proc c_memset(p: pointer; value: cint; length: csize_t): pointer =
  for index in 0 ..< length.int:
    cast[ptr UncheckedArray[uint8]](p)[index] = value.uint8
  p
proc meEnvView(): ptr MeEnv = cast[ptr MeEnv](addr me_env[0])
proc ke_state_set(task: uint8; state: uint16) =
  doAssert task == TASK_ME and state == MeIdleState
  calls.add("state")
proc nimFwTrace(message: cstring) = discard
proc scanu_init() = calls.add("scan")
proc apm_init() =
  inc apInitCount
  calls.add("ap")
proc sm_init() = calls.add("station")
proc bam_init() = calls.add("ba")
"""

CHECKS = r"""
me_env[4] = 77
me_init()
doAssert me_env[4] == 0
doAssert meEnvView().requesterId == TASK_NONE
when defined(bl808WifiStationOnly):
  doAssert apInitCount == 0
  doAssert calls == @["control", "state", "scan", "station", "ba"]
else:
  doAssert apInitCount == 1
  doAssert calls == @["control", "state", "scan", "ap", "station", "ba"]
"""


@pytest.mark.parametrize("station_only", [False, True])
def test_me_init_manager_set(tmp_path: Path, station_only: bool) -> None:
    nim = shutil.which("nim")
    if nim is None:
        pytest.skip("Nim is required")
    code = PLATFORM + procedure(SOURCE.read_text(), "me_init") + CHECKS
    source = tmp_path / "me_init.nim"
    source.write_text(code)
    defines = ["-d:bl808WifiStationOnly"] if station_only else []
    result = subprocess.run([
        nim, "c", "-r", "--skipParentCfg:on", "--skipProjCfg:on",
        "--skipUserCfg:on", *defines, f"--nimcache:{tmp_path / 'cache'}",
        f"-o:{tmp_path / 'test'}", str(source),
    ], cwd=ROOT, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        timeout=120)
    assert result.returncode == 0, result.stdout

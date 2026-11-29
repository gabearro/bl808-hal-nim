from pathlib import Path
import shutil
import subprocess

import pytest


ROOT = Path(__file__).resolve().parents[1]
NIM = shutil.which("nim")


@pytest.mark.skipif(not NIM, reason="needs Nim")
def test_sec_dma_waits_for_hardware_ownership(tmp_path: Path) -> None:
    source = tmp_path / "lease.nim"
    policy = ROOT / "src/bl808/mbedtls/sec_dma_lease.nim"
    source.write_text(r'''
type SecBlock = enum
  secBlkSha, secBlkAes, secBlkTrng, secBlkPka, secBlkCdet, secBlkGmac
const
  SecEngBase = 0x20004000'u
  ClicMtimeBase = 0x2000e000'u
var
  irq = 8'u32
  owners: array[SecBlock, uint8] # free, local group, other group
  statuses: array[SecBlock, uint32]
  tick, pollCount, releaseAt: uint32
  completedEngine = secBlkSha

proc secIrqSave(): uint32 =
  result = irq
  irq = 0

proc secIrqRestore(value: uint32) = irq = value

proc secClaimGroup0(engine: SecBlock; release: var bool): bool =
  doAssert irq == 0
  release = owners[engine] == 0
  if release: owners[engine] = 1
  owners[engine] == 1

proc secReleaseGroup0(engine: SecBlock; release: bool) =
  doAssert irq == 0 and release and owners[engine] == 1
  owners[engine] = 0

proc regRead(address: uint): uint32 =
  if address == ClicMtimeBase:
    doAssert irq == 8
    inc pollCount
    if pollCount == releaseAt:
      doAssert owners[secBlkAes] != 1 or completedEngine == secBlkAes
      if owners[completedEngine] == 2: owners[completedEngine] = 0
      statuses[completedEngine] = 0
    tick += 100
    return tick
  doAssert irq == 0
  statuses[SecBlock((address - SecEngBase) div 0x100)]

include "POLICY"

var lease: SecDmaLease
owners[secBlkGmac] = 2
completedEngine = secBlkGmac
releaseAt = 3
doAssert acquireSecDma({secBlkAes, secBlkGmac}, lease)
doAssert pollCount == 3 and irq == 0 and owners[secBlkAes] == 1 and owners[secBlkGmac] == 1
releaseSecDma(lease)
doAssert irq == 8 and owners[secBlkAes] == 0 and owners[secBlkGmac] == 0

statuses[secBlkAes] = 1'u32 shl 2
owners[secBlkAes] = 1
completedEngine = secBlkAes
releaseAt = pollCount + 2
doAssert acquireSecDma({secBlkAes}, lease)
releaseSecDma(lease)
doAssert pollCount == releaseAt and irq == 8 and owners[secBlkAes] == 1

owners[secBlkGmac] = 2
let before = pollCount
doAssert not acquireSecDma({secBlkGmac}, lease)
doAssert pollCount > before and irq == 8 and owners[secBlkGmac] == 2
let timedOut = pollCount
irq = 0
doAssert not acquireSecDma({secBlkGmac}, lease)
doAssert pollCount == timedOut and irq == 0 and owners[secBlkGmac] == 2

irq = 8
doAssert acquireSecDma({secBlkSha}, lease)
statuses[secBlkSha] = 1
releaseSecDma(lease)
doAssert irq == 8 and owners[secBlkSha] == 1
'''.replace("POLICY", policy.as_posix()))
    result = subprocess.run(
        [NIM, "c", "-r", "--skipParentCfg:on", f"--nimcache:{tmp_path / 'cache'}", str(source)],
        capture_output=True, text=True, timeout=90,
    )
    assert result.returncode == 0, result.stdout + result.stderr

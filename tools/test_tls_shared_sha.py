"""Exercise shared SHA DMA ownership, mode changes, and failure handling."""

import hashlib
from pathlib import Path

import pytest

from test_wifi_disconnect_tx import ROOT
from test_wifi_message_allocation import run_program


PLATFORM = r'''
type
  SecBlock = enum secBlkSha, secBlkAes, secBlkTrng, secBlkPka, secBlkCdet, secBlkGmac
  TzcSeBlock = enum tzcSeSha, tzcSeAes, tzcSeTrng, tzcSePka, tzcSeCdet, tzcSeGmac
const
  SecEngBase = 0x1000'u
  ClicMtimeBase = 0x2000'u
{.pragma: shaDma.}
var control: uint32
var linkRegister = 0xABCDEF00'u32
var interrupts = true
var hwWrites, triggers: int
var groupClaims: int
var hang, missingDone, corruptKnownAnswer: bool
var timerReads, releaseAt: uint32
var privateWindowReady = true
var shaGroupOnly = true
proc wifiCryptoDmaWindowReady(): bool = privateWindowReady
proc tzcSeBlockGroupField(blockId: TzcSeBlock): uint32 =
  doAssert blockId == tzcSeSha
  if shaGroupOnly: 1'u32 else: 3'u32
proc secClaimGroup0(engine: SecBlock; release: var bool): bool =
  doAssert engine in {secBlkSha, secBlkAes} and not interrupts
  inc groupClaims
  release = false
  true
proc secReleaseGroup0(engine: SecBlock; release: bool) = doAssert false
proc secIrqSave(): uint32 =
  result = if interrupts: 8'u32 else: 0'u32
  interrupts = false
proc secIrqRestore(stash: uint32) =
  doAssert not interrupts
  interrupts = stash != 0
proc fenceIo() = discard
proc dmaVisible(address,size:uint): bool = address != 0 and size <= 128
proc regRead(address:uint):uint32 =
  case address
  of SecEngBase: control
  of SecEngBase+0x50: linkRegister
  of SecEngBase+0x100: 0
  of ClicMtimeBase:
    doAssert interrupts
    inc timerReads
    if timerReads == releaseAt: control = 0
    timerReads * 20
  else: cast[ptr uint32](address)[]
proc regWrite(address:uint; word:uint32)
'''
CHECKS = r'''
proc regWrite(address:uint; word:uint32) =
  doAssert not interrupts
  inc hwWrites
  case address
  of ShaControl:
    control = word and not (Trigger or ClearDone)
    if (word and Trigger) != 0:
      inc triggers
      doAssert linkRegister == cast[uint](addr link).uint32
      doAssert link.source == cast[uint](addr input).uint32
      doAssert (link.control shr 16) == 1
      if hang:
        control = Active or Busy
        return
      if missingDone: return
      let mode = if (link.control and 0x3000) == 0x1000:
        8'u32
      else:
        (link.control shr 2) and 7
      let words = case mode
        of 0: 8
        of 2: 5
        of 4: 16
        of 8: 4
        else: 0
      if input[0] == 128'u32:
        doAssert input[1] == 0
        case mode
HASH_CASES
        else: doAssert false
        if corruptKnownAnswer:
          link.digest[0] = link.digest[0] xor 1
      else:
        doAssert input[0] == 0x44332211'u32
        for i in 0 ..< words:
          let seedWord = if mode == 8: link.digest[i] else: swapWord(link.digest[i])
          let shift = int(mode == 4)
          doAssert seedWord == (i xor shift).uint32
          link.digest[i] = if mode == 8: 0xA5 + seedWord else: swapWord(0xA5 + seedWord)
      control = Active or Done
  of ShaLinkAddress: linkRegister = word
  else: cast[ptr uint32](address)[] = word

var data: array[128,uint8]
data[0] = 0x11
data[1] = 0x22
data[2] = 0x33
data[3] = 0x44
var states: array[16,uint32]
var sha1, sha2, sha5, md5: array[4,uint32]
when defined(bl808MbedTlsProtectedDma):
  privateWindowReady = false
  doAssert processSha(sha1Mode, addr data[0], addr states[0], sha1) == HardwareFailed
  privateWindowReady = true
  shaGroupOnly = false
  doAssert processSha(sha1Mode, addr data[0], addr states[0], sha1) == HardwareFailed
  shaGroupOnly = true
  doAssert hwWrites == 0 and triggers == 0 and interrupts and sha1[0] == 0
for foreignOwner in [Busy, Enable, Done]:
  control = foreignOwner
  doAssert processSha(sha1Mode, addr data[0], addr states[0], sha1) == HardwareFailed
  doAssert control == foreignOwner and linkRegister == 0xABCDEF00'u32
  doAssert hwWrites == 0 and triggers == 0 and interrupts and sha1[0] == 0
releaseAt = timerReads + 3 # Foreign owner releases during the foreground wait.
for mode in [md5Mode, sha1Mode, sha512Mode, sha256Mode, md5Mode, sha1Mode]:
  for i in 0 ..< states.len: states[i] = i.uint32
  let profile = case mode
    of sha1Mode: addr sha1
    of sha256Mode: addr sha2
    of sha512Mode: addr sha5
    of md5Mode: addr md5
  doAssert processSha(mode, addr data[0], addr states[0], profile[]) == 0
  for i in 0 ..< StateWordCount[mode.ord]: doAssert states[i] == uint32(i+0xA5)
  doAssert profile[][0] == 2 and profile[][2] == 0 and profile[][3] == 0
  doAssert linkRegister == 0xABCDEF00'u32 and control == 0 and interrupts
  doAssert input == default(typeof(input)) and link == default(typeof(link))
doAssert triggers == 10 and sha1[1] == 2 and sha2[1] == 1 and sha5[1] == 1 and md5[1] == 2

var unchecked: array[4,uint32]
let initialState = states
corruptKnownAnswer = true
doAssert processSha(sha1Mode, addr data[0], addr states[0], unchecked) == HardwareFailed
doAssert states == initialState and unchecked == [3'u32, 0, 0, 1]
doAssert triggers == 11 and secDmaQuarantined == {} and interrupts
corruptKnownAnswer = false

interrupts = false
for i in 0 ..< states.len: states[i] = i.uint32
let previous = states
missingDone = true
doAssert processSha(sha1Mode, addr data[0], addr states[0], sha1) == HardwareFailed
doAssert states == previous and sha1[3] == 1 and secDmaQuarantined == {}
doAssert linkRegister == 0xABCDEF00'u32 and control == 0 and not interrupts
doAssert input == default(typeof(input)) and link == default(typeof(link))

missingDone = false
hang = true
doAssert processSha(sha256Mode, addr data[0], addr states[0], sha2) == HardwareFailed
doAssert secDmaQuarantined == {secBlkSha} and states == previous and
  sha2[3] == 1 and not interrupts
let heldLink = link
let heldInput = input
let previousWrites = hwWrites
doAssert processSha(sha512Mode, addr data[0], addr states[0], sha5) == HardwareFailed
doAssert states == previous and link == heldLink and input == heldInput
doAssert previousWrites == hwWrites and not interrupts
# A later idle status must not reopen the workspace or start a busy wait.
control = 0
interrupts = true
let previousTimerReads = timerReads
let previousClaims = groupClaims
doAssert processSha(sha512Mode, addr data[0], addr states[0], sha5) == HardwareFailed
doAssert hwWrites == previousWrites and timerReads == previousTimerReads and interrupts
var otherLease: SecDmaLease
doAssert not acquireSecDma({secBlkSha, secBlkAes}, otherLease)
doAssert groupClaims == previousClaims and interrupts
when not defined(bl808MbedTlsProtectedDma):
  doAssert acquireSecDma({secBlkAes}, otherLease)
  doAssert groupClaims == previousClaims + 1 and not interrupts
  releaseSecDma(otherLease)
  doAssert interrupts
'''

def known_answers() -> str:
    vectors = []
    for mode, algorithm in ((0, "sha256"), (2, "sha1"), (4, "sha512"), (8, "md5")):
        digest = hashlib.new(algorithm).digest()
        words = [int.from_bytes(digest[i:i + 4], "little")
                 for i in range(0, len(digest), 4)]
        expected = ", ".join(f"0x{word:08x}'u32" for word in words)
        vectors.extend((f"        of {mode}:",
                        f"          for i, word in [{expected}]: link.digest[i] = word"))
    return "\n".join(vectors)


@pytest.mark.parametrize("mode", ["checked", "firmware"])
@pytest.mark.parametrize("protected", [False, True])
def test_shared_sha_ownership(tmp_path: Path, mode: str, protected: bool) -> None:
    port = ROOT / "src/bl808/mbedtls"
    source = (port / "shared_sha.nim").read_text()
    declarations, storage = source.split("when defined(bl808MbedTlsProtectedDma):", 1)
    declarations = declarations[declarations.index("type\n"):]
    driver = declarations + "\nvar\n  link" + storage.split("\nvar\n  link", 1)[1]
    driver = driver.split("\ntype\n  Md5Context", 1)[0]
    lease = (port / "sec_dma_lease.nim").read_text()
    checks = CHECKS.replace("HASH_CASES", known_answers())
    defines = ("bl808MbedTlsProtectedDma",) if protected else ()
    run_program(tmp_path, mode, PLATFORM + lease + "\n" + driver + "\n" + checks,
                defines=defines)

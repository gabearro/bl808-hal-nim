## Single owner of the M0 SEC_ENG hash registers and their DMA workspace.
import ../[core, memmap, mmio, sec]
import build, sec_borrow

type
  ShaMode = enum
    sha256Mode, sha1Mode, sha512Mode, md5Mode
  ShaLink = object
    control, source: uint32
    digest: array[16, uint32]
  ShaResult = enum
    shaBlockFailed, shaBlockForeignOwner, shaBlockDone

const
  ShaControl = SecEngBase
  ShaLinkAddress = SecEngBase + 0x50'u
  Busy = 1'u32 shl 0
  Trigger = 1'u32 shl 1
  Enable = 1'u32 shl 5
  Continue = 1'u32 shl 6
  Done = 1'u32 shl 8
  ClearDone = 1'u32 shl 9
  SignalDone = 1'u32 shl 10
  MaskIrq = 1'u32 shl 11
  LinkMode = 1'u32 shl 15
  OneBlock = 1'u32 shl 16
  Active = Enable or MaskIrq or LinkMode
  HardwareFailed = -0x0070.cint # MBEDTLS_ERR_PLATFORM_HW_ACCEL_FAILED
  ModeBits = [0'u32, 2'u32 shl 2, 4'u32 shl 2, 1'u32 shl 12]
  StateWordCount = [8, 5, 16, 4]

static:
  doAssert offsetof(ShaLink, digest) == 8
  doAssert sizeof(ShaLink) == 72
  doAssert cpuEndian == littleEndian

when defined(bl808MbedTlsProtectedDma):
  {.pragma: shaDma, codegenDecl: "$# $# __attribute__((section(\".wifi_sha_dma.shared_sha\"), aligned(16), used))".}
elif defined(bl808WifiNimFw):
  {.pragma: shaDma, codegenDecl: "$# $# __attribute__((section(\".wifibss.shared_sha\"), aligned(16), used))".}
else:
  {.pragma: shaDma, codegenDecl: "$# $# __attribute__((section(\".sec_dma.sha\"), aligned(16), used))".}
var
  link {.shaDma.}: ShaLink
  input {.shaDma.}: array[32, uint32]

when defined(bl808WifiMbedTlsSha1Profile):
  var sha1Profile {.exportc: "nim_mbedtls_sha1_profile".}: array[5, uint32]

proc swapWord(word: uint32): uint32 {.inline.} =
  (word shl 24) or ((word and 0xFF00'u32) shl 8) or
    ((word and 0xFF0000'u32) shr 8) or (word shr 24)

proc runBlock(mode: ShaMode; data: ptr uint8; state: pointer): ShaResult =
  ## The caller holds the M0 interrupt mask through DMA completion.
  ## A foreign enabled engine may be owned by interrupted or external code.
  when defined(bl808WifiMbedTlsSha1Profile):
    let enteredAt = if mode == sha1Mode: regRead(ClicMtimeBase) else: 0'u32
  let descriptor = cast[uint](addr link)
  let source = cast[uint](addr input)
  if not dmaVisible(descriptor, sizeof(link).uint) or
      not dmaVisible(source, sizeof(input).uint): return shaBlockFailed
  let original = regRead(ShaControl)
  if (original and (Busy or Enable or Done)) != 0: return shaBlockForeignOwner
  let previousLink = regRead(ShaLinkAddress)
  let wide = mode == sha512Mode
  let inputWords = if wide: 32 else: 16
  let digestWords = StateWordCount[mode.ord]
  # SHA-512 DMA stores the high and low halves of each state word in order.
  let halfSwap = int(wide)
  # MD5 stores its digest words in the same byte order as Mbed TLS.
  let swapDigestBytes = mode != md5Mode
  let bytes = cast[ptr UncheckedArray[uint8]](data)
  let words = cast[ptr UncheckedArray[uint32]](state)
  for i in 0 ..< inputWords:
    let byte = 4 * i
    input[i] = bytes[byte].uint32 or (bytes[byte + 1].uint32 shl 8) or
      (bytes[byte + 2].uint32 shl 16) or (bytes[byte + 3].uint32 shl 24)
  link.control = ModeBits[mode.ord] or Continue or SignalDone or OneBlock
  link.source = source.uint32
  for i in 0 ..< digestWords:
    let word = words[i xor halfSwap]
    link.digest[i] = if swapDigestBytes: swapWord(word) else: word
  fenceIo()
  regWrite(ShaLinkAddress, descriptor.uint32)
  regWrite(ShaControl, Active)
  when defined(bl808WifiMbedTlsSha1Profile):
    let triggeredAt = if mode == sha1Mode: regRead(ClicMtimeBase) else: 0'u32
  regWrite(ShaControl, Active or Trigger)
  var status: uint32
  for _ in 0 ..< (if wide: 512 else: 256):
    status = regRead(ShaControl)
    if (status and (Busy or Done)) == Done:
      result = shaBlockDone
      break
  when defined(bl808WifiMbedTlsSha1Profile):
    let completedAt = if mode == sha1Mode: regRead(ClicMtimeBase) else: 0'u32
  if (status and Busy) != 0:
    # DMA may still own both buffers. Leave them reserved until reset.
    quarantineSecDma(secBlkSha)
    return shaBlockFailed
  fenceIo()
  if result == shaBlockDone:
    let digest = descriptor + offsetof(ShaLink, digest).uint
    for i in 0 ..< digestWords:
      let word = regRead(digest + 4'u * i.uint)
      words[i xor halfSwap] = if swapDigestBytes: swapWord(word) else: word
  regWrite(ShaControl, Active or ClearDone)
  regWrite(ShaControl, original)
  regWrite(ShaLinkAddress, previousLink)
  for i in 0 ..< sizeof(ShaLink) div 4:
    regWrite(descriptor + i.uint * 4, 0)
  for i in 0 ..< inputWords:
    regWrite(source + i.uint * 4, 0)
  fenceIo()
  when defined(bl808WifiMbedTlsSha1Profile):
    if mode == sha1Mode:
      let cleanedAt = regRead(ClicMtimeBase)
      inc sha1Profile[0]
      sha1Profile[1] += triggeredAt - enteredAt
      sha1Profile[2] += completedAt - triggeredAt
      sha1Profile[3] += cleanedAt - completedAt
      sha1Profile[4] = max(sha1Profile[4], completedAt - triggeredAt)

proc checkShaMode(mode: ShaMode): ShaResult =
  # The padded empty string gives one known-answer block for each hash mode.
  var padding: array[128, uint8]
  padding[0] = 0x80'u8
  case mode
  of md5Mode:
    var state = [0x67452301'u32, 0xefcdab89'u32, 0x98badcfe'u32, 0x10325476'u32]
    const expected = [0xd98c1dd4'u32, 0x04b2008f'u32, 0x980980e9'u32, 0x7e42f8ec'u32]
    result = runBlock(mode, addr padding[0], addr state[0])
    if result == shaBlockDone and state != expected: result = shaBlockFailed
  of sha1Mode:
    var state = [0x67452301'u32, 0xefcdab89'u32, 0x98badcfe'u32,
                 0x10325476'u32, 0xc3d2e1f0'u32]
    const expected = [0xda39a3ee'u32, 0x5e6b4b0d'u32, 0x3255bfef'u32,
                      0x95601890'u32, 0xafd80709'u32]
    result = runBlock(mode, addr padding[0], addr state[0])
    if result == shaBlockDone and state != expected: result = shaBlockFailed
  of sha256Mode:
    var state = [0x6a09e667'u32, 0xbb67ae85'u32, 0x3c6ef372'u32, 0xa54ff53a'u32,
                 0x510e527f'u32, 0x9b05688c'u32, 0x1f83d9ab'u32, 0x5be0cd19'u32]
    const expected = [0xe3b0c442'u32, 0x98fc1c14'u32, 0x9afbf4c8'u32, 0x996fb924'u32,
                      0x27ae41e4'u32, 0x649b934c'u32, 0xa495991b'u32, 0x7852b855'u32]
    result = runBlock(mode, addr padding[0], addr state[0])
    if result == shaBlockDone and state != expected: result = shaBlockFailed
  of sha512Mode:
    var state = [0x6a09e667f3bcc908'u64, 0xbb67ae8584caa73b'u64, 0x3c6ef372fe94f82b'u64,
                 0xa54ff53a5f1d36f1'u64, 0x510e527fade682d1'u64, 0x9b05688c2b3e6c1f'u64,
                 0x1f83d9abfb41bd6b'u64, 0x5be0cd19137e2179'u64]
    const expected = [0xcf83e1357eefb8bd'u64, 0xf1542850d66d8007'u64, 0xd620e4050b5715dc'u64,
                      0x83f4a921d36ce9ce'u64, 0x47d0d13c5d85f2b0'u64, 0xff8318d2877eec2f'u64,
                      0x63b931bd47417a81'u64, 0xa538327af927da3e'u64]
    result = runBlock(mode, addr padding[0], addr state[0])
    if result == shaBlockDone and state != expected: result = shaBlockFailed

proc processSha(mode: ShaMode; data: ptr uint8; state: pointer;
                backend: var array[4, uint32]): cint =
  ## The diagnostic layout matches the other providers. Slot 2 counts
  ## software blocks and stays at zero for the shared engine.
  var lease: SecDmaLease
  if not acquireSecDma({secBlkSha}, lease): return HardwareFailed
  defer: releaseSecDma(lease)
  if backend[0] == 0:
    case checkShaMode(mode)
    of shaBlockDone: backend[0] = 2
    of shaBlockForeignOwner: return HardwareFailed
    of shaBlockFailed:
      backend[0] = 3
      inc backend[3]
      return HardwareFailed
  if backend[0] != 2: return HardwareFailed
  case runBlock(mode, data, state)
  of shaBlockDone:
    inc backend[1]
    0.cint
  of shaBlockForeignOwner: HardwareFailed
  of shaBlockFailed:
    backend[0] = 3
    inc backend[3]
    HardwareFailed

type
  Md5Context {.importc: "mbedtls_md5_context", header: "<mbedtls/md5.h>".} = object
    state: array[4, uint32]
  Sha1Context {.importc: "mbedtls_sha1_context", header: "<mbedtls/sha1.h>".} = object
    state: array[5, uint32]

var
  md5Backend {.exportc: "nim_mbedtls_md5_backend".}: array[4, uint32]
  sha1Backend {.exportc: "nim_mbedtls_sha1_backend".}: array[4, uint32]

proc mbedtlsMd5Process(ctx: ptr Md5Context; data: ptr uint8): cint
    {.exportc: "bl808_mbedtls_md5_process", cdecl.} =
  if ctx == nil or data == nil: return -0x5100.cint # MBEDTLS_ERR_MD_BAD_INPUT_DATA
  processSha(md5Mode, data, addr ctx.state[0], md5Backend)

proc mbedtlsSha1Process(ctx: ptr Sha1Context; data: ptr uint8): cint
    {.exportc: "bl808_mbedtls_sha1_process", cdecl.} =
  if ctx == nil or data == nil: return -0x0073.cint
  processSha(sha1Mode, data, addr ctx.state[0], sha1Backend)

when MbedTlsHwSha256:
  type Sha256Context {.importc: "mbedtls_sha256_context", header: "<mbedtls/sha256.h>".} = object
    state: array[8, uint32]
  var sha256Backend {.exportc: "nim_mbedtls_sha256_backend".}: array[4, uint32]

  proc mbedtlsSha256Process(ctx: ptr Sha256Context; data: ptr uint8): cint
      {.exportc: "bl808_mbedtls_sha256_process", cdecl.} =
    if ctx == nil or data == nil: return -0x0074.cint
    processSha(sha256Mode, data, addr ctx.state[0], sha256Backend)

  proc mbedTlsSha256Backend*(): array[4, uint32] = sha256Backend

when MbedTlsHwSha512:
  type Sha512Context {.importc: "mbedtls_sha512_context", header: "<mbedtls/sha512.h>".} = object
    state: array[8, uint64]
  var sha512Backend {.exportc: "nim_mbedtls_sha512_backend".}: array[4, uint32]

  proc mbedtlsSha512Process(ctx: ptr Sha512Context; data: ptr uint8): cint
      {.exportc: "bl808_mbedtls_sha512_process", cdecl.} =
    if ctx == nil or data == nil: return -0x0075.cint
    processSha(sha512Mode, data, addr ctx.state[0], sha512Backend)

  proc mbedTlsSha512Backend*(): array[4, uint32] = sha512Backend

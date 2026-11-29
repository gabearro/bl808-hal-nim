## RSA public-key exponentiation (x = a^e mod n) on the BL808 PKA.
##
## Included by rsa_alt.nim and by tools/test_tls_rsa_alt.py. The includer
## provides the PKA driver (the bflb_pka_* calls of pka.nim with the
## PkaRegSize* codes and pkaTimeoutCount, and the device as `rsaPka`),
## claimTlsPka and releaseTlsPka. Numbers are big-endian byte
## strings as long as the PKA register they go into: 64, 96, 128, 192 or 256
## bytes (512- to 2048-bit moduli).
##
## The register program is the one of Bouffalo's own Mbed TLS port
## (bignum_alt.c, the branch for exponents up to 23 bits, which covers 3 and
## 65537): the modulus in register 0 and its Montgomery constant -n^-1 mod R
## in register 1, where the PKA looks for it; the base taken into Montgomery
## form; one modular-exponent command; one multiplication by 1 to come back.
##
## Only public exponents arrive here (rsa_exp_mod_hook.c wraps the function
## Mbed TLS uses for public values), so nothing secret is in the PKA: the
## ladder is not constant-time. That is every RSA signature check of a TLS
## handshake and of a certificate chain.
##
## The first use of each register size runs a known-answer test. Every
## result is checked to be below the modulus. A timeout or incorrect result
## retires the failing register size.

const
  RsaMaxBytes = 256                 # the largest register the program fits in
  RsaMaxWords = RsaMaxBytes div 4
  RsaMaxExponentBits = 23
  RsaHardwareFailed = -0x0070.cint # MBEDTLS_ERR_PLATFORM_HW_ACCEL_FAILED
  # Registers, in units of the modulus size (as bignum_alt.c numbers them).
  RsaRegModulus = 0'u8
  RsaRegPrime = 1'u8
  RsaRegBase = 2'u8                 # as a double-size register, the conversion's scratch
  RsaRegMont = 3'u8
  RsaRegResult = 4'u8

type
  RsaWords = array[RsaMaxWords, uint32]   # aligned for the PKA

var
  ## [0] state of the size last used: 0 unchecked, 2 usable,
  ## 3 unavailable; [1] hardware results; [2] reserved;
  ## [3] hardware failures.
  rsaBackend {.exportc: "nim_mbedtls_rsa_backend".}: array[4, uint32]
  rsaSizeState: array[5, uint8]     # per register size, the values of [0]

proc rsaSizeIndex(bytes: int): int =
  case bytes
  of 64: 0
  of 96: 1
  of 128: 2
  of 192: 3
  of 256: 4
  else: -1

proc rsaRegSize(bytes: int): uint8 =
  ## The PKA size code of a `bytes`-byte register.
  case bytes
  of 8: PkaRegSize8
  of 64: PkaRegSize64
  of 96: PkaRegSize96
  of 128: PkaRegSize128
  of 192: PkaRegSize192
  of 256: PkaRegSize256
  of 384: PkaRegSize384
  else: PkaRegSize512

proc rsaMulLow(a, b: RsaWords; limbs: int): RsaWords =
  ## a * b mod 2^(32 * limbs), little-endian limbs.
  for i in 0 ..< limbs:
    var carry = 0'u64
    for j in 0 ..< limbs - i:
      let t = a[i].uint64 * b[j].uint64 + result[i + j].uint64 + carry
      result[i + j] = uint32(t and 0xFFFF_FFFF'u64)
      carry = t shr 32

proc rsaMontConstant(n: RsaWords; limbs: int): RsaWords =
  ## -n^-1 mod 2^(32 * limbs) for odd n, little-endian limbs. Newton's
  ## iteration x <- x * (2 - n * x) doubles the number of correct low bits;
  ## x = 1 is right to one bit.
  var x: RsaWords
  x[0] = 1
  var bits = 1
  while bits < 32 * limbs:
    bits *= 2
    let have = min((bits + 31) div 32, limbs)
    var t = rsaMulLow(n, x, have)             # n * x
    var borrow = 0'u64                        # t <- 2 - t
    for i in 0 ..< have:
      let d = (if i == 0: 2'u64 else: 0'u64) - t[i].uint64 - borrow
      t[i] = uint32(d and 0xFFFF_FFFF'u64)
      borrow = (d shr 32) and 1
    x = rsaMulLow(x, t, have)
  var borrow = 0'u64                          # result <- 0 - x
  for i in 0 ..< limbs:
    let d = 0'u64 - x[i].uint64 - borrow
    result[i] = uint32(d and 0xFFFF_FFFF'u64)
    borrow = (d shr 32) and 1

proc rsaBytes(words: var RsaWords): ptr UncheckedArray[uint8] {.inline.} =
  cast[ptr UncheckedArray[uint8]](addr words[0])

proc rsaBelow(a, b: ptr UncheckedArray[uint8]; bytes: int): bool =
  ## a < b, both big-endian.
  for i in 0 ..< bytes:
    if a[i] != b[i]: return a[i] < b[i]
  false

proc rsaHardwareExpMod(n, a: ptr uint8; e: uint32; x: ptr uint8; bytes: int): bool =
  let words = bytes div 4
  let size = rsaRegSize(bytes)
  let nBytes = cast[ptr UncheckedArray[uint8]](n)
  var modulus, prime, work: RsaWords
  var exponent: array[2, uint32]
  copyMem(addr modulus, n, bytes)
  # The Montgomery constant, from and to the big-endian layout the PKA takes.
  for i in 0 ..< words:
    let at = bytes - 4 * i
    work[i] = nBytes[at - 1].uint32 or (nBytes[at - 2].uint32 shl 8) or
      (nBytes[at - 3].uint32 shl 16) or (nBytes[at - 4].uint32 shl 24)
  work = rsaMontConstant(work, words)
  for i in 0 ..< words:
    let at = bytes - 4 * i
    rsaBytes(prime)[at - 1] = uint8(work[i] and 0xFF)
    rsaBytes(prime)[at - 2] = uint8((work[i] shr 8) and 0xFF)
    rsaBytes(prime)[at - 3] = uint8((work[i] shr 16) and 0xFF)
    rsaBytes(prime)[at - 4] = uint8(work[i] shr 24)
  let exponentBytes = cast[ptr UncheckedArray[uint8]](addr exponent[0])
  for i in 0 ..< 4: exponentBytes[7 - i] = uint8((e shr (8 * i)) and 0xFF)
  # The exponent goes into an 8-byte register just above the four registers
  # in use by then; indices count in units of the register's own size.
  let exponentReg = uint8(RsaRegResult.int * bytes div 8)
  let timeouts = pkaTimeoutCount()

  bflb_pka_init(rsaPka)
  bflb_pka_write(rsaPka, RsaRegModulus, size, addr modulus[0], words.uint16, 1)
  copyMem(addr work, a, bytes)
  bflb_pka_write(rsaPka, RsaRegBase, size, addr work[0], words.uint16, 1)
  bflb_pka_gf2mont(rsaPka, RsaRegBase, size, RsaRegMont, size,
                   RsaRegBase, rsaRegSize(2 * bytes), RsaRegModulus, size, uint32(8 * bytes))
  bflb_pka_write(rsaPka, RsaRegPrime, size, addr prime[0], words.uint16, 1)
  bflb_pka_write(rsaPka, exponentReg, PkaRegSize8, addr exponent[0], 2, 1)
  bflb_pka_mexp(rsaPka, RsaRegMont, size, RsaRegBase, size, exponentReg, PkaRegSize8,
                RsaRegModulus, size, 1)
  zeroMem(addr work, bytes)                 # the number 1
  rsaBytes(work)[bytes - 1] = 1
  bflb_pka_write(rsaPka, RsaRegMont, size, addr work[0], words.uint16, 1)
  bflb_pka_mmul(rsaPka, RsaRegBase, size, RsaRegResult, size, RsaRegMont, size,
                RsaRegModulus, size, 1)
  bflb_pka_read(rsaPka, RsaRegResult, size, addr work[0], words.uint16)
  bflb_pka_deinit(rsaPka)

  # A command that timed out left no result to read. Whatever else went
  # wrong inside the PKA, a residue is below the modulus.
  if pkaTimeoutCount() == timeouts and rsaBelow(rsaBytes(work), nBytes, bytes):
    copyMem(x, addr work, bytes)
    result = true

proc probeRsaSize(bytes: int): bool =
  # With n = 2^(8*bytes) - 159, base 2 and exponent 8*bytes + 17,
  # the residue is 159 * 2^17 = 0x013e0000 at every supported size.
  var modulus, blockData: array[RsaMaxBytes, uint8]
  for i in 0 ..< bytes - 1: modulus[i] = 0xff
  modulus[bytes - 1] = 0x61
  blockData[bytes - 1] = 2
  if not rsaHardwareExpMod(addr modulus[0], addr blockData[0], uint32(8 * bytes + 17),
                          addr blockData[0], bytes):
    return false
  for i in 0 ..< bytes - 4:
    if blockData[i] != 0: return false
  blockData[bytes - 4] == 1 and blockData[bytes - 3] == 0x3e and
    blockData[bytes - 2] == 0 and blockData[bytes - 1] == 0

proc rsaExpMod(n, a: ptr uint8; e: uint32; x: ptr uint8; length: csize_t): cint =
  ## 0 on success, 1 for an unsupported parameter, negative on failure.
  let bytes = length.int
  let index = rsaSizeIndex(bytes)
  if index < 0 or e < 3 or (e shr RsaMaxExponentBits) != 0: return 1
  rsaBackend[0] = rsaSizeState[index]
  if rsaSizeState[index] == 3: return RsaHardwareFailed
  var releaseGroup: bool
  if not claimTlsPka(releaseGroup): return RsaHardwareFailed
  defer: releaseTlsPka(releaseGroup)
  if (rsaSizeState[index] == 0 and not probeRsaSize(bytes)) or
      not rsaHardwareExpMod(n, a, e, x, bytes):
    inc rsaBackend[3]
    rsaSizeState[index] = 3
    rsaBackend[0] = 3
    return RsaHardwareFailed
  rsaSizeState[index] = 2
  rsaBackend[0] = 2
  inc rsaBackend[1]
  0

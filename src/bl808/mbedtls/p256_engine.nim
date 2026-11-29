## P-256 scalar multiplication policy for the BL808 PKA.
##
## Included by p256_alt.nim and by tools/test_tls_p256_alt.py. The includer
## provides claimTlsPka, releaseTlsPka and pkaScalarMul. Coordinates and
## scalars are 32 big-endian bytes.
##
## The PKA is a single, non-reentrant resource with per-block group ownership.
## A known-answer test checks the engine on first use. Every product is
## checked to lie on the curve in ecp_p256_hook.c.

type
  P256Words = array[8, uint32]   # 32 bytes, aligned for the PKA

const P256HardwareFailed = -0x0070.cint # MBEDTLS_ERR_PLATFORM_HW_ACCEL_FAILED

var
  ## [0] 0 unchecked, 2 usable, 3 unavailable;
  ## [1] hardware products; [2] software products; [3] hardware failures.
  p256Backend {.exportc: "nim_mbedtls_p256_backend".}: array[4, uint32]
proc p256HardwareMul(scalar, px, py, rx, ry: ptr uint8): bool =
  var k, x, y, outX, outY: P256Words
  copyMem(addr k, scalar, 32)
  copyMem(addr x, px, 32)
  copyMem(addr y, py, 32)
  if pkaScalarMul(addr k[0], addr x[0], addr y[0], addr outX[0], addr outY[0]):
    copyMem(rx, addr outX, 32)
    copyMem(ry, addr outY, 32)
    result = true
  for word in k.mitems: word = 0
  for word in outX.mitems: word = 0
  for word in outY.mitems: word = 0

const
  Gx = [0x6B'u8, 0x17, 0xD1, 0xF2, 0xE1, 0x2C, 0x42, 0x47, 0xF8, 0xBC, 0xE6, 0xE5,
        0x63, 0xA4, 0x40, 0xF2, 0x77, 0x03, 0x7D, 0x81, 0x2D, 0xEB, 0x33, 0xA0,
        0xF4, 0xA1, 0x39, 0x45, 0xD8, 0x98, 0xC2, 0x96]
  Gy = [0x4F'u8, 0xE3, 0x42, 0xE2, 0xFE, 0x1A, 0x7F, 0x9B, 0x8E, 0xE7, 0xEB, 0x4A,
        0x7C, 0x0F, 0x9E, 0x16, 0x2B, 0xCE, 0x33, 0x57, 0x6B, 0x31, 0x5E, 0xCE,
        0xCB, 0xB6, 0x40, 0x68, 0x37, 0xBF, 0x51, 0xF5]

proc probeP256Backend(): bool =
  ## Full-width scalar times G, with fixed expected affine coordinates.
  const
    expectedX = [0xec'u8, 0x52, 0xe0, 0x1c, 0xfc, 0x54, 0x3b, 0xa5,
      0xc5, 0x82, 0xe9, 0xe2, 0xec, 0xe2, 0x1b, 0xe8, 0x4b, 0x2f, 0xcb,
      0xa3, 0x1f, 0x13, 0x5d, 0xf0, 0x04, 0x00, 0x5b, 0x2f, 0x2e, 0x1d, 0x12, 0xdb]
    expectedY = [0xfe'u8, 0xfb, 0x71, 0xa4, 0xc3, 0xca, 0x91, 0xd3,
      0x31, 0xba, 0x4b, 0x49, 0xa9, 0x09, 0x96, 0xa2, 0x66, 0x41, 0x23,
      0xb1, 0x81, 0xa4, 0x99, 0x23, 0x8c, 0xad, 0xc6, 0x0b, 0x39, 0x67, 0xe7, 0x2b]
  var scalar, actualX, actualY: array[32, uint8]
  var px = Gx
  var py = Gy
  for i in 0 ..< scalar.len: scalar[i] = uint8(0x1D + 9 * i)
  p256HardwareMul(addr scalar[0], addr px[0], addr py[0],
                  addr actualX[0], addr actualY[0]) and
    actualX == expectedX and actualY == expectedY

proc p256Mul(scalar, px, py, rx, ry: ptr uint8): cint =
  ## 0 on success, 1 for the software base-point path, negative on failure.
  # Multiples of the base point (key generation, half of a signature check)
  # stay in software: Mbed TLS has G's table built in, and on this chip that
  # takes 26 ms against the PKA's 41 ms. Any other point takes 73 ms in
  # software, so those go to the PKA.
  var gx = Gx
  var gy = Gy
  if equalMem(px, addr gx[0], 32) and equalMem(py, addr gy[0], 32):
    inc p256Backend[2]
    return 1
  var releaseGroup: bool
  if not claimTlsPka(releaseGroup): return P256HardwareFailed
  defer: releaseTlsPka(releaseGroup)
  if p256Backend[0] == 3: return P256HardwareFailed
  if (p256Backend[0] == 0 and not probeP256Backend()) or
      not p256HardwareMul(scalar, px, py, rx, ry):
    inc p256Backend[3]
    p256Backend[0] = 3
    return P256HardwareFailed
  p256Backend[0] = 2
  inc p256Backend[1]
  0

proc p256Reject() =
  ## The product just handed out was not a point on the curve. Retire the PKA.
  dec p256Backend[1]
  inc p256Backend[3]
  p256Backend[0] = 3

# SPDX-License-Identifier: Apache-2.0
## ADTS and single-program, single-layer LOAS/LATM streaming. The LATM
## configuration and payload layout follow ISO 14496-3 and rusty_aac 2.3.0.

import ./tables

const MaxAacFrameBytes* = 8194 # 13-bit LOAS payload length + 3-byte header

type
  Transport* = enum
    adts, loas

  Profile* = enum
    lc, eld

  Config* = object
    profile*: Profile
    rateIndex*, channels*, samples*: int
    extensionRate*: int
    sbrAbsent*, parametricStereo*: bool

  Header* = object
    transport*: Transport
    size*, headerSize*: int
    config*: Config
    supported*: bool

  Bits* = object
    data: ptr UncheckedArray[byte]
    pos*, limit*: int
    failed*: bool

  SbrExtension* = object
    present*, crc*: bool
    payload*: Bits

  MuxConfig* = object
    audio*: Config
    fixedLength: int
    valid*: bool

  ParseResult* = enum
    invalid, unsupported, ok

func initBits*(data: openArray[byte]): Bits =
  Bits(data: cast[ptr UncheckedArray[byte]](unsafeAddr data[0]), limit: data.len * 8)

func remaining*(b: Bits): int {.inline.} = b.limit - b.pos

proc skip*(b: var Bits; n: int): bool {.inline.} =
  if n < 0 or n > b.remaining:
    b.failed = true
    return false
  b.pos += n
  true

proc read*(b: var Bits; n: int): int {.inline.} =
  if n == 0: return 0
  let pos = b.pos
  if not b.skip(n):
    return 0
  var at = pos shr 3
  var bits = 8 - (pos and 7)
  var word = uint32(b.data[at])
  while bits < n:
    inc at
    word = (word shl 8) or b.data[at].uint32
    bits += 8
  int((word shr (bits - n)) and ((1'u32 shl n) - 1))

proc bit*(b: var Bits): bool {.inline.} =
  let pos = b.pos
  b.skip(1) and ((b.data[pos shr 3] shr (7 - (pos and 7))) and 1) != 0

func header*(data: openArray[byte]; at: int): Header =
  let left = data.len - at
  if left >= 3 and data[at] == 0x56 and (data[at + 1] and 0xe0) == 0xe0:
    let bytes = ((int(data[at + 1] and 31) shl 8) or int(data[at + 2]))
    if bytes > 0:
      return Header(transport: loas, size: bytes + 3, headerSize: 3, supported: true)
  if left < 7 or data[at] != 0xff or (data[at + 1] and 0xf6) != 0xf0:
    return
  let rateIndex = int((data[at + 2] shr 2) and 15)
  let channels = int((data[at + 2] and 1) shl 2 or (data[at + 3] shr 6))
  let size = (int(data[at + 3] and 3) shl 11) or
             (int(data[at + 4]) shl 3) or int(data[at + 5] shr 5)
  let headerSize = if (data[at + 1] and 1) == 0: 9 else: 7
  if size <= headerSize or rateIndex >= SampleRates.len:
    return
  Header(transport: adts, size: size, headerSize: headerSize,
         config: Config(profile: lc, rateIndex: rateIndex, channels: channels, samples: 1024),
         supported: (data[at + 2] shr 6) == 1 and channels in 1..2 and
                    (data[at + 6] and 3) == 0)

proc latmValue(b: var Bits): uint32 =
  let bytes = b.read(2) + 1
  for i in 0 ..< bytes:
    result = (result shl 8) or b.read(8).uint32

proc audioObjectType(b: var Bits): int =
  result = b.read(5)
  if result == 31:
    result = b.read(6) + 32

proc sampleRateIndex(b: var Bits): int =
  result = b.read(4)
  if result == 15:
    result = SampleRates.find(b.read(24))

proc readExtensionRate(b: var Bits; c: var Config): bool =
  let index = b.sampleRateIndex()
  if b.failed or index notin 0 ..< SampleRates.len:
    return false
  c.extensionRate = SampleRates[index]
  let core = SampleRates[c.rateIndex]
  c.extensionRate == core or c.extensionRate == 2 * core

proc audioConfig(b: var Bits; c: var Config; lengthKnown: bool): ParseResult =
  var profile = b.audioObjectType()
  c.rateIndex = b.sampleRateIndex()
  c.channels = b.read(4)
  if c.rateIndex notin 0 ..< SampleRates.len or c.channels notin 1..2:
    return unsupported
  if profile in {5, 29}: # HE-AAC signalling, followed by the core object type
    c.parametricStereo = profile == 29
    if not b.readExtensionRate(c):
      return if b.failed: invalid else: unsupported
    profile = b.audioObjectType()
    if profile != 2 or (c.parametricStereo and c.channels != 1):
      return unsupported
  case profile
  of 2:
    c.samples = if b.bit(): 960 else: 1024
    if b.bit() and not b.skip(14): # dependsOnCoreCoder
      return invalid
    if b.bit() and b.bit(): # extensionFlag3
      return unsupported
    if lengthKnown and c.extensionRate == 0:
      # Only a length-delimited ASC can carry the compatibility sync
      # extension here. LATM version 0 immediately follows it with mux fields.
      while b.remaining >= 17:
        var extension = b
        if extension.read(11) == 0x2b7 and extension.audioObjectType() == 5:
          c.sbrAbsent = not extension.bit()
          if not c.sbrAbsent:
            if not extension.readExtensionRate(c):
              return if extension.failed: invalid else: unsupported
            if extension.remaining >= 12 and extension.read(11) == 0x548:
              c.parametricStereo = extension.bit()
              if c.parametricStereo and c.channels != 1:
                return unsupported
          b = extension
          break
        discard b.skip(1)
  of 39:
    c.profile = eld
    c.samples = if b.bit(): 480 else: 512
    if c.rateIndex notin 3..7:
      return unsupported
    if b.read(3) != 0: # error-resilient section, scalefactor, and spectrum modes
      return unsupported
    if b.bit(): # ldSbrPresentFlag
      # A mono or stereo core carries one SBR header. Decode the ELD core
      # at its own sample rate, leaving the trailing LD-SBR payload unused.
      if not b.skip(2 + 14): return invalid # SBR sampling/CRC flags and header
      let extra1 = b.bit()
      let extra2 = b.bit()
      if extra1 and not b.skip(5): return invalid
      if extra2 and not b.skip(6): return invalid
    while b.read(4) != 0:
      var bytes = b.read(4)
      if bytes == 15:
        bytes += b.read(8)
        if bytes == 270:
          bytes += b.read(16)
      if not b.skip(bytes * 8):
        return invalid
    if b.read(2) != 0: # epConfig
      return unsupported
  else:
    return unsupported
  if b.failed: invalid else: ok

proc streamMuxConfig(b: var Bits; mux: var MuxConfig): ParseResult =
  let versionOne = b.bit()
  if versionOne:
    if b.bit(): return unsupported
    discard b.latmValue() # taraBufferFullness
  if not b.bit() or b.read(6) != 0 or b.read(4) != 0 or b.read(3) != 0:
    return unsupported
  let limit = b.limit
  if versionOne:
    let ascLen = b.latmValue()
    if ascLen > b.remaining.uint32:
      return invalid
    b.limit = b.pos + int(ascLen)
  result = b.audioConfig(mux.audio, versionOne)
  if result != ok:
    return
  if versionOne:
    b.pos = b.limit
    b.limit = limit
  case b.read(3)
  of 0:
    mux.fixedLength = 0
    discard b.read(8) # latmBufferFullness
  of 1:
    mux.fixedLength = b.read(9)
    if mux.fixedLength == 0: return invalid
  else:
    return unsupported
  # Ancillary data follows the payload. Only its length is in the config.
  if b.bit():
    if versionOne:
      discard b.latmValue()
    else:
      var more = true
      while more and not b.failed:
        more = b.bit()
        discard b.read(8)
  if b.bit():
    discard b.read(8) # crcCheckSum
  mux.valid = not b.failed
  return if b.failed: invalid else: ok

proc payload*(b: var Bits; h: Header; mux: var MuxConfig;
              config: var Config): ParseResult =
  if not h.supported:
    return unsupported
  if h.transport == adts:
    config = h.config
    return ok
  if not b.bit():
    var fresh: MuxConfig
    result = streamMuxConfig(b, fresh)
    if result != ok:
      mux.valid = false
      return
    mux = fresh
  if not mux.valid:
    return invalid
  var bytes = mux.fixedLength
  if bytes == 0:
    var part = 255
    while part == 255 and not b.failed:
      part = b.read(8)
      bytes += part
  if b.failed or bytes == 0 or bytes * 8 > b.remaining:
    return invalid
  b.limit = b.pos + bytes * 8
  config = mux.audio
  return ok


proc looksLikeAac*(data: openArray[byte]): bool =
  ## Sniff consecutive headers for an ambiguous MIME type. LOAS has only
  ## 11 sync bits, so also validate its in-band configuration.
  for at in 0 .. data.len - 3:
    let first = header(data, at)
    if not first.supported or first.size > data.len - at - 3:
      continue
    let next = header(data, at + first.size)
    if not next.supported or first.transport != next.transport:
      continue
    if first.transport == adts:
      if first.config == next.config: return true
    else:
      var bits = initBits(data.toOpenArray(at + first.headerSize, at + first.size - 1))
      var mux: MuxConfig
      var config: Config
      if bits.payload(first, mux, config) == ok: return true

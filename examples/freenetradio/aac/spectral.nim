# SPDX-License-Identifier: Apache-2.0
## AAC-LC and ER AAC-ELD spectral reconstruction. The channel syntax and
## spectral tools are adapted from rusty_aac 2.3.0 (Mata Network).

import std/math
import ./filterbank, ./tables, ./transport
from ../eq import sqrtApprox


const
  Noise = 13
  IntensityInverted = 14
  Intensity = 15
  TnsLong = [31, 31, 34, 40, 42, 51, 46, 46, 42, 42, 42, 39, 39]
  TnsShort = [9, 9, 10, 14, 14, 14, 14, 14, 14, 14, 14, 14, 14]
  MaxBands = 52
  MaxTnsOrder = 12

type
  BandTable = tuple[data: ptr UncheckedArray[uint16], count: int]

  WindowInfo = object
    sequence: WindowSequence
    kbd: bool
    bands: BandTable
    activeBands, winSize, tnsBands, groups: int
    groupSize: array[8, uint8]

  TnsFilter = object
    start, stop, order: int
    reversed: bool
    lpc: array[MaxTnsOrder, float32]

  Channel* = object
    win: WindowInfo
    coeffs*: array[1024, float32]
    book: array[8, array[MaxBands, uint8]]
    gains: array[8, array[MaxBands, float32]]
    filters: array[8, TnsFilter]
    nFilters: int

  Pulse = object
    line, amplitude: int

func bandAt(w: WindowInfo; i: int): int {.inline.} = int(w.bands.data[i])

template bands(table: untyped): BandTable =
  (cast[ptr UncheckedArray[uint16]](unsafeAddr table[0]), table.len - 1)

func bandTable(c: Config; short: bool): BandTable =
  # Match the window length and sampling-frequency index before any
  # section data can index the band table.
  case c.samples
  of 1024:
    if short:
      case c.rateIndex
      of 0..2: bands(Short96)
      of 3..5: bands(Short48)
      of 6..7: bands(Short24)
      of 8..10: bands(Short16)
      else: bands(Short8)
    else:
      case c.rateIndex
      of 0..1: bands(Long96)
      of 2: bands(Long64)
      of 3..4: bands(Long48)
      of 5: bands(Long32)
      of 6..7: bands(Long24)
      of 8..10: bands(Long16)
      else: bands(Long8)
  of 960:
    if short:
      case c.rateIndex
      of 0..2: bands(Swb12096)
      of 3..5: bands(Swb12048)
      of 6..7: bands(Swb12024)
      of 8..10: bands(Swb12016)
      else: bands(Swb1208)
    else:
      case c.rateIndex
      of 0..1: bands(Swb96096)
      of 2: bands(Swb96064)
      of 3..5: bands(Swb96048)
      of 6..7: bands(Swb96024)
      of 8..10: bands(Swb96016)
      else: bands(Swb9608)
  of 512:
    case c.rateIndex
    of 3..4: bands(Swb51248)
    of 5: bands(Swb51232)
    else: bands(Swb51224)
  else:
    case c.rateIndex
    of 3..4: bands(Swb48048)
    of 5: bands(Swb48032)
    else: bands(Swb48024)

proc readWindow(b: var Bits; w: var WindowInfo; c: Config): bool =
  w.sequence = longOnly
  w.kbd = false
  if c.profile == lc:
    if b.bit(): return false # reserved
    w.sequence = WindowSequence(b.read(2))
    w.kbd = b.bit()
  let short = w.sequence == eightShort
  w.activeBands = b.read(if short: 4 else: 6)
  w.bands = bandTable(c, short)
  if w.activeBands > w.bands.count or w.activeBands > MaxBands:
    return false
  w.groups = 1
  w.groupSize[0] = 1
  if short:
    for i in 1..7:
      if b.bit():
        inc w.groupSize[w.groups - 1]
      else:
        w.groupSize[w.groups] = 1
        inc w.groups
    w.winSize = c.samples div 8
    w.tnsBands = TnsShort[c.rateIndex]
  else:
    if c.profile == lc and b.bit(): return false # prediction is forbidden in LC
    w.winSize = c.samples
    w.tnsBands = case c.samples
      of 480: TnsMaxBands480[c.rateIndex]
      of 512: TnsMaxBands512[c.rateIndex]
      else: TnsLong[c.rateIndex]
  not b.failed

const HuffPrefixBits = 6

func huffPrefixTable(): array[12, array[1 shl HuffPrefixBits, int16]] =
  for book in 0 ..< HuffRoots.len:
    for prefix in 0 ..< (1 shl HuffPrefixBits):
      var node = HuffRoots[book]
      var used = 0
      while node >= 0 and used < HuffPrefixBits:
        let next = (prefix shr (HuffPrefixBits - 1 - used)) and 1
        node = int(HuffEdges[2 * node + next])
        inc used
      result[book][prefix] =
        if node < 0: int16(((used - 1) shl 9) or (-node - 1))
        else: int16(-node - 1)

const HuffPrefixes = huffPrefixTable()

proc huffman(b: var Bits; book: int): int {.inline.} =
  var node = HuffRoots[book]
  if b.remaining >= HuffPrefixBits:
    let start = b.pos
    let entry = int(HuffPrefixes[book][b.read(HuffPrefixBits)])
    if entry >= 0:
      b.pos = start + (entry shr 9) + 1
      return entry and 511
    node = -entry - 1
  while node >= 0:
    node = int(HuffEdges[2 * node + ord(b.bit())])
  -node - 1

proc sections(b: var Bits; ch: var Channel): bool =
  let bits = if ch.win.sequence == eightShort: 3 else: 5
  let esc = (1 shl bits) - 1
  for g in 0 ..< ch.win.groups:
    var at = 0
    while at < ch.win.activeBands:
      let book = b.read(4)
      if book == 12:
        return false
      var run = 0
      var part = esc
      while part == esc:
        part = b.read(bits)
        run += part
        if run > ch.win.activeBands - at:
          return false
      if run == 0 or b.failed:
        return false
      for i in at ..< at + run:
        ch.book[g][i] = uint8(book)
      at += run
  true

func gainsTable(): array[256, float32] =
  for i in 0 ..< result.len:
    result[i] = pow(2.0, (i - 100).float64 * 0.25).float32

const Gains = gainsTable()

proc scaleFactors(b: var Bits; ch: var Channel; globalGain: int): bool =
  var gain = globalGain
  var noiseGain = globalGain - 90
  var position = 0
  var firstNoise = true
  for g in 0 ..< ch.win.groups:
    for sfb in 0 ..< ch.win.activeBands:
      let scale = case ch.book[g][sfb]
        of 0: 0.0'f32
        of Noise:
          if firstNoise:
            noiseGain += b.read(9) - 256
            firstNoise = false
          else:
            noiseGain += b.huffman(0) - 60
          if noiseGain notin -100..155: return false
          Gains[noiseGain + 100]
        of IntensityInverted, Intensity:
          position += b.huffman(0) - 60
          if position notin -155..100: return false
          Gains[100 - position]
        else:
          gain += b.huffman(0) - 60
          if gain notin 0..255: return false
          Gains[gain]
      ch.gains[g][sfb] = scale
  not b.failed

func tnsReflection(): array[2, array[16, float32]] =
  for resolution in 0..1:
    let half = 1 shl (2 + resolution)
    for v in -half ..< half:
      let divisor = half.float64 + (if v < 0: 0.5 else: -0.5)
      result[resolution][v + 8] = sin(PI * 0.5 * v.float64 / divisor).float32

const TnsReflection = tnsReflection()

proc readTns(b: var Bits; ch: var Channel): bool =
  let short = ch.win.sequence == eightShort
  let windows = if short: 8 else: 1
  let maxBand = min(ch.win.tnsBands, ch.win.activeBands)
  for w in 0 ..< windows:
    let count = b.read(if short: 1 else: 2)
    if count == 0:
      continue
    let resolution = ord(b.bit())
    var bottom = ch.win.bands.count
    for i in 0 ..< count:
      let top = bottom
      bottom = max(0, top - b.read(if short: 4 else: 6))
      let order = b.read(if short: 3 else: 5)
      if order == 0:
        continue
      if order > MaxTnsOrder:
        return false
      let f = addr ch.filters[ch.nFilters]
      inc ch.nFilters
      f.start = w * ch.win.winSize + ch.win.bandAt(min(bottom, maxBand))
      f.stop = w * ch.win.winSize + ch.win.bandAt(min(top, maxBand))
      f.order = order
      f.reversed = b.bit()
      let width = 3 + resolution - ord(b.bit())
      let sign = 1 shl (width - 1)
      for n in 0 ..< order:
        let raw = b.read(width)
        let signed = (raw xor sign) - sign
        let coef = TnsReflection[resolution][signed + 8]
        # The update is symmetric around the middle LPC coefficient.
        for j in 0 ..< n div 2:
          let k = n - 1 - j
          let left = f.lpc[j]
          let right = f.lpc[k]
          f.lpc[j] = left + coef * right
          f.lpc[k] = right + coef * left
        if (n and 1) != 0:
          let mid = n div 2
          f.lpc[mid] += coef * f.lpc[mid]
        f.lpc[n] = coef
  not b.failed

proc applyTns(ch: var Channel) =
  for i in 0 ..< ch.nFilters:
    let f = addr ch.filters[i]
    let step = if f.reversed: -1 else: 1
    var at = if f.reversed: f.stop - 1 else: f.start
    for j in 0 ..< f.stop - f.start:
      var x = ch.coeffs[at]
      for k in 0 ..< min(j, f.order):
        x -= ch.coeffs[at - step * (k + 1)] * f.lpc[k]
      ch.coeffs[at] = x
      at += step

const QuantExact = 1024
const QuantStep = 8
const QuantLimit = 8192

func inverseQuantTable(): array[QuantExact + (QuantLimit - QuantExact) div QuantStep + 1, float32] =
  for i in 0 ..< result.len:
    let q = if i < QuantExact: i else: QuantExact + (i - QuantExact) * QuantStep
    result[i] = pow(q.float64, 4.0 / 3.0).float32

const
  InverseQuant = inverseQuantTable()
  Radices = [0, 3, 3, 3, 3, 9, 9, 8, 8, 13, 13, 17]

func dequantize(q: int): float32 {.inline.} =
  if q < QuantExact:
    return InverseQuant[q]
  # Large escape values are sparse. Above 1024, interpolating eight
  # steps at a time bounds the relative error below 4e-6.
  let at = QuantExact + (q - QuantExact) div QuantStep
  let fraction = ((q - QuantExact) mod QuantStep).float32 / QuantStep.float32
  InverseQuant[at] + (InverseQuant[at + 1] - InverseQuant[at]) * fraction

proc codeword(b: var Bits; book: int; coeffs: var array[4, int]): bool =
  let dim = if book <= 4: 4 else: 2
  let base = Radices[book]
  var symbol = b.huffman(book)
  let signed = book in {1, 2, 5, 6}
  let center = if signed: base div 2 else: 0
  for i in countdown(dim - 1, 0):
    coeffs[i] = symbol mod base - center
    symbol = symbol div base
  if not signed:
    var signs: array[4, bool]
    for i in 0 ..< dim:
      signs[i] = coeffs[i] != 0 and b.bit()
    for i in 0 ..< dim:
      if book == 11 and coeffs[i] == 16:
        var width = 4
        while b.bit():
          inc width
          if width > 12: return false
        coeffs[i] = (1 shl width) + b.read(width)
      if signs[i]:
        coeffs[i] = -coeffs[i]
  not b.failed

proc noiseBand(ch: var Channel; seed: var uint32; start, stop: int; gain: float32) =
  var power = 0.0'f32
  for i in start ..< stop:
    seed = seed * 1664525'u32 + 1013904223'u32
    let v = cast[int32](seed).float32
    ch.coeffs[i] = v
    power += v * v
  let scale = if power > 0: gain / sqrtApprox(power) else: 0.0'f32
  for i in start ..< stop:
    ch.coeffs[i] *= scale

proc readSpectrum(b: var Bits; ch: var Channel; seed: var uint32;
                  pulses: openArray[Pulse]): bool =
  var window = 0
  var pulse = 0
  for g in 0 ..< ch.win.groups:
    for band in 0 ..< ch.win.activeBands:
      let book = ch.book[g][band].int
      let gain = ch.gains[g][band]
      let dim = if book <= 4: 4 else: 2
      for w in window ..< window + int(ch.win.groupSize[g]):
        let start = w * ch.win.winSize + ch.win.bandAt(band)
        let stop = w * ch.win.winSize + ch.win.bandAt(band + 1)
        if book == Noise:
          ch.noiseBand(seed, start, stop, gain)
        elif book in 1..11:
          for at in countup(start, stop - 1, dim):
            var quant: array[4, int]
            if not b.codeword(book, quant):
              return false
            for i in 0 ..< dim:
              var q = quant[i]
              while pulse < pulses.len and pulses[pulse].line <= at + i:
                if pulses[pulse].line == at + i:
                  let amp = pulses[pulse].amplitude
                  q += (if q > 0: amp else: -amp)
                inc pulse
              if abs(q) >= QuantLimit:
                return false
              let value = dequantize(abs(q)) * gain
              ch.coeffs[at + i] = if q < 0: -value else: value
        else:
          for at in start ..< stop:
            ch.coeffs[at] = 0
    for w in window ..< window + int(ch.win.groupSize[g]):
      let base = w * ch.win.winSize
      for i in ch.win.bandAt(ch.win.activeBands) ..< ch.win.winSize:
        ch.coeffs[base + i] = 0
    window += int(ch.win.groupSize[g])
  not b.failed

proc readChannel(b: var Bits; ch: var Channel; c: Config;
                 commonWindow: bool; seed: var uint32): bool =
  let gain = b.read(8)
  if not commonWindow and not b.readWindow(ch.win, c): return false
  if not b.sections(ch) or not b.scaleFactors(ch, gain): return false
  var pulses: array[4, Pulse]
  var pulseCount = 0
  if c.profile == lc and b.bit():
    if ch.win.sequence == eightShort:
      return false
    pulseCount = b.read(2) + 1
    let band = b.read(6)
    if band >= ch.win.bands.count:
      return false
    var at = ch.win.bandAt(band)
    for i in 0 ..< pulseCount:
      at += b.read(5)
      if at >= c.samples:
        return false
      pulses[i] = Pulse(line: at, amplitude: b.read(4))
  ch.nFilters = 0
  if b.bit() and not b.readTns(ch): return false
  if c.profile == lc and b.bit(): return false # gain control belongs to SSR
  b.readSpectrum(ch, seed, pulses.toOpenArray(0, pulseCount - 1))

proc jointStereo(ch: var array[2, Channel]; mask: array[8, array[MaxBands, bool]]) =
  var window = 0
  let w = addr ch[0].win
  for g in 0 ..< w.groups:
    for sfb in 0 ..< w.activeBands:
      let left = ch[0].book[g][sfb]
      let right = ch[1].book[g][sfb]
      let ms = mask[g][sfb]
      for j in window ..< window + w.groupSize[g].int:
        let base = j * w.winSize
        let start = base + w[].bandAt(sfb)
        let stop = base + w[].bandAt(sfb + 1)
        if right >= IntensityInverted:
          let gain = ch[1].gains[g][sfb]
          let signed = if ms == (right == Intensity): -gain else: gain
          for i in start ..< stop:
            ch[1].coeffs[i] = ch[0].coeffs[i] * signed
        elif ms and left == Noise and right == Noise:
          let ratio = ch[1].gains[g][sfb] / ch[0].gains[g][sfb]
          for i in start ..< stop:
            ch[1].coeffs[i] = ch[0].coeffs[i] * ratio
        elif ms and left < Noise and right < Noise:
          for i in start ..< stop:
            let mid = ch[0].coeffs[i]
            let side = ch[1].coeffs[i]
            ch[0].coeffs[i] = mid + side
            ch[1].coeffs[i] = mid - side
    window += w.groupSize[g].int

proc readPair(b: var Bits; ch: var array[2, Channel]; c: Config; seed: var uint32): bool =
  let common = c.profile == eld or b.bit()
  var mask: array[8, array[MaxBands, bool]]
  if common:
    if not b.readWindow(ch[0].win, c):
      return false
    ch[1].win = ch[0].win
    let present = b.read(2)
    if present == 3:
      return false
    if present != 0:
      for g in 0 ..< ch[0].win.groups:
        for sfb in 0 ..< ch[0].win.activeBands:
          mask[g][sfb] = present == 2 or b.bit()
  if not b.readChannel(ch[0], c, common, seed) or
      not b.readChannel(ch[1], c, common, seed):
    return false
  if common:
    ch.jointStereo(mask)
  not b.failed

proc readRaw(b: var Bits; ch: var array[2, Channel]; c: Config;
             seed: var uint32; sbr: var SbrExtension): bool =
  if c.profile == eld:
    return if c.channels == 1: b.readChannel(ch[0], c, false, seed)
           else: b.readPair(ch, c, seed)
  var hasAudio = false
  let alignment = b.pos and 7
  while b.remaining >= 3 and not b.failed:
    case b.read(3)
    of 0:
      discard b.read(4) # element_instance_tag
      if hasAudio or c.channels != 1 or not b.readChannel(ch[0], c, false, seed):
        return false
      hasAudio = true
    of 1:
      discard b.read(4)
      if hasAudio or c.channels != 2 or not b.readPair(ch, c, seed):
        return false
      hasAudio = true
    of 4: # data_stream_element
      discard b.read(4)
      let byteAlign = b.bit()
      var bytes = b.read(8)
      if bytes == 255:
        bytes += b.read(8)
      if byteAlign and not b.skip((alignment - b.pos) and 7):
        return false
      if not b.skip(bytes * 8):
        return false
    of 6: # fill_element
      var bytes = b.read(4)
      if bytes == 15:
        bytes += b.read(8) - 1
      var extension = b
      if not b.skip(bytes * 8):
        return false
      if hasAudio and not c.sbrAbsent and not sbr.present and bytes > 0:
        extension.limit = b.pos
        let kind = extension.read(4)
        if kind in {13, 14}:
          sbr = SbrExtension(present: true, crc: kind == 14, payload: extension)
    of 7: return hasAudio
    else: return false
  false

proc reconstruct*(b: var Bits; ch: var array[2, Channel]; c: Config;
                  seed: var uint32; sbr: var SbrExtension): bool =
  if not b.readRaw(ch, c, seed, sbr) or b.failed:
    return false
  for i in 0 ..< c.channels:
    ch[i].applyTns()
  true

func windowSequence*(ch: var Channel): WindowSequence {.inline.} = ch.win.sequence
func kbd*(ch: var Channel): bool {.inline.} = ch.win.kbd
func windowSize*(ch: var Channel): int {.inline.} = ch.win.winSize

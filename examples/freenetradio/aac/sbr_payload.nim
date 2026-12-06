# SPDX-License-Identifier: Apache-2.0
## AAC spectral band replication frequency tables and fill-element syntax.
## Adapted from rusty_aac 2.3.0 (Mata Network), following ISO 14496-3.

import std/math
import ./ps
import ./sbr_tables
import ./transport

type
  SbrSpectrum* = tuple[startFreq, stopFreq, crossover, freqScale, alterScale,
                       noiseBands: int]
  SbrHeader* = object
    spectrum*: SbrSpectrum
    ampRes*, interpolFreq*, smoothingMode*: bool
    limiterBands*, limiterGains*: int
  SbrFrequency* = object
    k0*, kx*, m*, nMaster*, nLow*, nHigh*, nQ*, nLim*: int
    fMaster*, fHigh*: array[49, int]
    fLow*: array[25, int]
    fNoise*: array[6, int]
    fLim*: array[30, int]
    patchCount*: int
    patchStart*, patchSize*: array[6, int]
  SbrChannelData* = object
    numEnv*, tEnvOld*, numNoise*: int
    freqRes*: array[6, int]    ## Envelope e uses freqRes[e+1].
    tEnv*: array[6, int]      ## Envelope e uses tEnv[e] ..< tEnv[e+1].
    tQ*: array[3, int]
    ampRes*: bool
    eA*: array[2, int]
    invfMode*: array[2, array[5, int]]
    env*: array[6, array[48, float32]]
    noise*: array[3, array[5, float32]]
    addHarmonicFlag*: bool
    addHarmonic*: array[48, bool]
    envQ: array[6, array[48, uint8]]
    noiseQ: array[3, array[5, uint8]]
    dfEnv: array[5, bool]
    dfNoise: array[2, bool]
  SbrPayload* = object
    started*, reset*, ready*, coupling*: bool
    header*: SbrHeader
    freq*: SbrFrequency
    ch*: array[2, SbrChannelData]
    rate, channels, slots: int

func roundEven(value: float32): int =
  let lo = int(floor(value))
  let fraction = value - lo.float32
  lo + ord(fraction > 0.5'f32 or (fraction == 0.5'f32 and (lo and 1) != 0))

proc sortWidths(values: var openArray[int]) =
  for k in 1 ..< values.len:
    let value = values[k]
    var at = k
    while at > 0 and values[at - 1] > value:
      values[at] = values[at - 1]
      dec at
    values[at] = value

const BandLogs = block:
  var values: array[65, float64]
  for k in 1 .. 64: values[k] = ln(k.float64)
  values

func log2Ratio(numerator, denominator: int): float32 =
  ((BandLogs[numerator] - BandLogs[denominator]) / BandLogs[2]).float32

proc makeBands(width: var openArray[int]; first, last: int) =
  # The geometric step is exp(log(last/first)/bands). SBR uses small
  # integer boundaries and the largest exponent here is below one.
  let exponent = (BandLogs[last] - BandLogs[first]) / width.len.float64
  var step = 1.0
  var term = 1.0
  for k in 1 .. 12:
    term *= exponent / k.float64
    step += term
  let base = step.float32
  var product = first.float32
  var previous = first
  for k in 0 ..< width.high:
    product *= base
    let next = roundEven(product)
    width[k] = next - previous
    previous = next
  width[width.high] = last - previous

proc masterTable(f: var SbrFrequency; sp: SbrSpectrum; rate: int): bool =
  let row = case rate
    of 16000: 0
    of 22050: 1
    of 24000: 2
    of 32000: 3
    of 44100, 48000, 64000: 4
    of 88200, 96000, 128000, 176400, 192000: 5
    else: return false
  let offset = if rate < 32000: 3000 elif rate < 64000: 4000 else: 5000
  let startMin = ((offset shl 7) + (rate shr 1)) div rate
  let stopMin = ((offset shl 8) + (rate shr 1)) div rate
  let k0 = startMin + SbrOffset[row][sp.startFreq]
  var k2: int
  if sp.stopFreq < 14:
    var width: array[13, int]
    makeBands(width, stopMin, 64)
    sortWidths(width)
    k2 = stopMin
    for k in 0 ..< sp.stopFreq: k2 += width[k]
  else:
    k2 = min(64, (sp.stopFreq - 12) * k0)
  let maxBands = if rate <= 32000: 48 elif rate == 44100: 35 else: 32
  if k0 <= 0 or k2 - k0 > maxBands or k2 <= k0:
    return false
  f.k0 = k0
  f.fMaster[0] = k0

  if sp.freqScale == 0:
    let dk = sp.alterScale + 1
    let bands = ((k2 - k0 + (dk and 2)) shr dk) shl 1
    if bands <= sp.crossover or bands > 48:
      return false
    let difference = k2 - k0 - bands * dk
    for k in 1 .. bands:
      let tweak = if difference < 0:
        -ord(k == 1 or (k == 2 and difference < -1))
      else:
        ord(difference != 0 and k == bands)
      f.fMaster[k] = f.fMaster[k - 1] + dk + tweak
    f.nMaster = bands
    return true

  let halfBands = (7 - sp.freqScale).float32
  let split = 49 * k2 > 110 * k0
  let k1 = if split: 2 * k0 else: k2
  let bands0 = roundEven(halfBands * log2Ratio(k1, k0)) * 2
  if bands0 <= 0 or bands0 > 48: return false
  var width: array[48, int]
  makeBands(width.toOpenArray(0, bands0 - 1), k0, k1)
  sortWidths(width.toOpenArray(0, bands0 - 1))
  if width[0] <= 0: return false
  let largest = width[bands0 - 1]
  for k in 1 .. bands0:
    f.fMaster[k] = f.fMaster[k - 1] + width[k - 1]
  f.nMaster = bands0

  if split:
    let warp = if sp.alterScale != 0: 0.76923077'f32 else: 1'f32
    let bands1 = roundEven(halfBands * warp * log2Ratio(k2, k1)) * 2
    if bands1 <= 0 or bands0 + bands1 > 48: return false
    makeBands(width.toOpenArray(0, bands1 - 1), k1, k2)
    sortWidths(width.toOpenArray(0, bands1 - 1))
    if width[0] < largest:
      let change = min(largest - width[0], (width[bands1 - 1] - width[0]) shr 1)
      width[0] += change
      width[bands1 - 1] -= change
      sortWidths(width.toOpenArray(0, bands1 - 1))
    if width[0] <= 0: return false
    for k in 1 .. bands1:
      f.fMaster[bands0 + k] = f.fMaster[bands0 + k - 1] + width[k - 1]
    f.nMaster += bands1
  sp.crossover < f.nMaster

proc makePatches(f: var SbrFrequency; rate: int): bool =
  let goal = ((1000 shl 11) + (rate shr 1)) div rate
  let top = f.kx + f.m
  var k = f.nMaster
  if goal < top:
    k = 0
    while f.fMaster[k] < goal: inc k
  var msb = f.k0
  var usb = f.kx
  var lastK = -1
  var lastMsb = -1
  f.patchCount = 0
  while true:
    if (k == lastK and msb == lastMsb) or f.patchCount == f.patchSize.len:
      return false
    lastK = k
    lastMsb = msb
    var i = k
    var sb = f.fMaster[i]
    var odd = (sb + f.k0) and 1
    while sb > f.k0 - 1 + msb - odd and i > 0:
      dec i
      sb = f.fMaster[i]
      odd = (sb + f.k0) and 1
    let size = max(sb - usb, 0)
    if size > 0:
      f.patchSize[f.patchCount] = size
      f.patchStart[f.patchCount] = max(f.k0 - odd - size, 0)
      inc f.patchCount
      usb = sb
      msb = sb
    else:
      msb = f.kx
    if f.fMaster[k] - sb < 3: k = f.nMaster
    if sb == top: break
  if f.patchCount > 1 and f.patchSize[f.patchCount - 1] < 3:
    dec f.patchCount
  true

proc limiterTable(f: var SbrFrequency; limiterBands: int) =
  if limiterBands == 0:
    f.fLim[0] = f.fLow[0]
    f.fLim[1] = f.fLow[f.nLow]
    f.nLim = 1
    return
  const Warp = [1.3271518'f32, 1.1850928'f32, 1.1198716'f32]
  let warp = Warp[limiterBands - 1]
  var borders: array[7, int]
  borders[0] = f.kx
  for k in 1 .. f.patchCount:
    borders[k] = borders[k - 1] + f.patchSize[k - 1]
  var count = f.nLow + 1
  for k in 0 .. f.nLow: f.fLim[k] = f.fLow[k]
  for k in 1 ..< f.patchCount:
    f.fLim[count] = borders[k]
    inc count
  sortWidths(f.fLim.toOpenArray(0, count - 1))
  template isBorder(value: int): bool = value in borders.toOpenArray(0, f.patchCount)
  var outp = 0
  for inp in 1 ..< count:
    if f.fLim[inp].float32 >= f.fLim[outp].float32 * warp:
      inc outp
      f.fLim[outp] = f.fLim[inp]
    elif f.fLim[inp] != f.fLim[outp] and isBorder(f.fLim[inp]):
      if isBorder(f.fLim[outp]): inc outp
      f.fLim[outp] = f.fLim[inp]
  f.nLim = outp

proc frequencyTables(f: var SbrFrequency; header: SbrHeader; rate: int): bool =
  if not f.masterTable(header.spectrum, rate):
    return false
  let crossover = header.spectrum.crossover
  f.nHigh = f.nMaster - crossover
  f.nLow = (f.nHigh + 1) shr 1
  for k in 0 .. f.nHigh: f.fHigh[k] = f.fMaster[crossover + k]
  f.kx = f.fHigh[0]
  f.m = f.fHigh[f.nHigh] - f.kx
  if f.kx > 32 or f.kx == 0 or f.kx + f.m > 64: return false
  let odd = f.nHigh and 1
  f.fLow[0] = f.kx
  for k in 1 .. f.nLow: f.fLow[k] = f.fHigh[2 * k - odd]
  f.nQ = max(1, roundEven(header.spectrum.noiseBands.float32 *
                         log2Ratio(f.kx + f.m, f.kx)))
  if f.nQ > 5: return false
  f.fNoise[0] = f.kx
  var at = 0
  for k in 1 .. f.nQ:
    at += (f.nLow - at) div (f.nQ + 1 - k)
    f.fNoise[k] = f.fLow[at]
  if not f.makePatches(rate): return false
  f.limiterTable(header.limiterBands)
  true

proc readHeader(r: var Bits): SbrHeader =
  result.ampRes = r.bit()
  result.spectrum.startFreq = r.read(4)
  result.spectrum.stopFreq = r.read(4)
  result.spectrum.crossover = r.read(3)
  discard r.skip(2)
  let freqParams = r.bit()
  let limitParams = r.bit()
  result.spectrum.freqScale = 2
  result.spectrum.alterScale = 1
  result.spectrum.noiseBands = 2
  result.limiterBands = 2
  result.limiterGains = 2
  result.interpolFreq = true
  result.smoothingMode = true
  if freqParams:
    result.spectrum.freqScale = r.read(2)
    result.spectrum.alterScale = r.read(1)
    result.spectrum.noiseBands = r.read(2)
  if limitParams:
    result.limiterBands = r.read(2)
    result.limiterGains = r.read(2)
    result.interpolFreq = r.bit()
    result.smoothingMode = r.bit()

proc readGrid(d: var SbrChannelData; r: var Bits; nts: int; ampRes: bool): bool =
  const
    FixFix = 0
    FixVar = 1
    VarFix = 2
    CeilLog2 = [0, 1, 2, 2, 3, 3]
  let oldCount = d.numEnv
  # Row zero refers to the last envelope of the preceding frame.
  d.freqRes[0] = d.freqRes[oldCount]
  d.env[0] = d.env[oldCount]
  d.noise[0] = d.noise[d.numNoise]
  d.tEnvOld = d.tEnv[oldCount]
  d.ampRes = ampRes
  let frameClass = r.read(2)
  var n, pointer: int
  if frameClass == FixFix:
    n = 1 shl r.read(2)
    if n > 5: return false
    if n == 1: d.ampRes = false
    let step = (nts + (n shr 1)) div n
    for k in 0 ..< n: d.tEnv[k] = step * k
    d.tEnv[n] = nts
    let resolution = r.read(1)
    for k in 1 .. n: d.freqRes[k] = resolution
  else:
    let lead = if frameClass >= VarFix: r.read(2) else: 0
    let trail = nts + (if (frameClass and 1) != 0: r.read(2) else: 0)
    let relLead = if frameClass >= VarFix: r.read(2) else: 0
    let relTrail = if (frameClass and 1) != 0: r.read(2) else: 0
    n = relLead + relTrail + 1
    if n > 5: return false
    d.tEnv[0] = lead
    d.tEnv[n] = trail
    for k in 1 .. relLead:
      d.tEnv[k] = d.tEnv[k - 1] + 2 * r.read(2) + 2
    for k in 1 .. relTrail:
      d.tEnv[n - k] = d.tEnv[n - k + 1] - 2 * r.read(2) - 2
    pointer = r.read(CeilLog2[n])
    for k in 1 .. n:
      let idx = if frameClass == FixVar: n - k + 1 else: k
      d.freqRes[idx] = r.read(1)
  if pointer > n + 1 or r.failed: return false
  for k in 0 ..< n:
    if d.tEnv[k] >= d.tEnv[k + 1]: return false
  d.numEnv = n
  d.numNoise = 1 + ord(n > 1)
  d.tQ[0] = d.tEnv[0]
  d.tQ[d.numNoise] = d.tEnv[n]
  if d.numNoise == 2:
    let middle = if frameClass == FixFix: n shr 1
                 elif (frameClass and 1) != 0: n - max(pointer - 1, 1)
                 elif pointer == 0: 1
                 elif pointer == 1: n - 1
                 else: pointer - 1
    d.tQ[1] = d.tEnv[middle]
  d.eA[0] = -ord(d.eA[1] != oldCount)
  d.eA[1] = if (frameClass and 1) != 0 and pointer != 0: n + 1 - pointer
            elif frameClass == VarFix and pointer > 1: pointer - 1
            else: -1
  true

proc copyGrid(src: SbrChannelData; dst: var SbrChannelData) =
  let oldRes = dst.freqRes[dst.numEnv]
  dst.env[0] = dst.env[dst.numEnv]
  dst.noise[0] = dst.noise[dst.numNoise]
  dst.tEnvOld = dst.tEnv[dst.numEnv]
  dst.eA[0] = -ord(dst.eA[1] != dst.numEnv)
  dst.freqRes = src.freqRes
  dst.freqRes[0] = oldRes
  dst.tEnv = src.tEnv
  dst.tQ = src.tQ
  dst.numEnv = src.numEnv
  dst.ampRes = src.ampRes
  dst.numNoise = src.numNoise
  dst.eA[1] = src.eA[1]

proc readDtdf(d: var SbrChannelData; r: var Bits) =
  for e in 0 ..< d.numEnv: d.dfEnv[e] = r.bit()
  for e in 0 ..< d.numNoise: d.dfNoise[e] = r.bit()

proc readInvf(d: var SbrChannelData; r: var Bits; nQ: int) =
  d.invfMode[1] = d.invfMode[0]
  for k in 0 ..< nQ: d.invfMode[0][k] = r.read(2)

type HuffNode = array[2, int16]

proc readDelta(r: var Bits; tree: openArray[HuffNode]): int {.inline.} =
  var node = 0
  while not r.failed:
    node = int(tree[node][ord(r.bit())])
    if node < 0: return node + 128
  0

proc readEnvelope(d: var SbrChannelData; r: var Bits; f: SbrFrequency;
                  delta, absBits: int; timeBook, freqBook: openArray[HuffNode]): bool =
  let odd = f.nHigh and 1
  for e in 1 .. d.numEnv:
    let res = d.freqRes[e]
    let count = if res == 1: f.nHigh else: f.nLow
    if d.dfEnv[e - 1]:
      for k in 0 ..< count:
        let prior = if res == d.freqRes[e - 1]: k
                    elif res == 1: (k + odd) shr 1
                    elif k == 0: 0
                    else: 2 * k - odd
        let q = d.envQ[e - 1][prior].int + delta * r.readDelta(timeBook)
        if q notin 0 .. 127: return false
        d.envQ[e][k] = q.uint8
    else:
      d.envQ[e][0] = (delta * r.read(absBits)).uint8
      for k in 1 ..< count:
        let q = d.envQ[e][k - 1].int + delta * r.readDelta(freqBook)
        if q notin 0 .. 127: return false
        d.envQ[e][k] = q.uint8
  d.envQ[0] = d.envQ[d.numEnv]
  not r.failed

proc readEnvelope(d: var SbrChannelData; r: var Bits; f: SbrFrequency;
                  balance: bool): bool =
  if balance:
    if d.ampRes: d.readEnvelope(r, f, 2, 5, HuffEnvBal30dbT, HuffEnvBal30dbF)
    else: d.readEnvelope(r, f, 2, 6, HuffEnvBal15dbT, HuffEnvBal15dbF)
  elif d.ampRes:
    d.readEnvelope(r, f, 1, 6, HuffEnv30dbT, HuffEnv30dbF)
  else:
    d.readEnvelope(r, f, 1, 7, HuffEnv15dbT, HuffEnv15dbF)

proc readNoise(d: var SbrChannelData; r: var Bits; nQ, delta: int;
               timeBook, freqBook: openArray[HuffNode]): bool =
  for e in 1 .. d.numNoise:
    if d.dfNoise[e - 1]:
      for k in 0 ..< nQ:
        let q = d.noiseQ[e - 1][k].int + delta * r.readDelta(timeBook)
        if q notin 0 .. 30: return false
        d.noiseQ[e][k] = q.uint8
    else:
      d.noiseQ[e][0] = (delta * r.read(5)).uint8
      for k in 1 ..< nQ:
        let q = d.noiseQ[e][k - 1].int + delta * r.readDelta(freqBook)
        if q notin 0 .. 30: return false
        d.noiseQ[e][k] = q.uint8
  d.noiseQ[0] = d.noiseQ[d.numNoise]
  not r.failed

proc readHarmonics(d: var SbrChannelData; r: var Bits; nHigh: int) =
  d.addHarmonicFlag = r.bit()
  if d.addHarmonicFlag:
    for k in 0 ..< nHigh: d.addHarmonic[k] = r.bit()

proc readExtension(r: var Bits; ps: var PsState; slots: int; psAllowed: bool): bool =
  if not r.bit(): return not r.failed
  var bytes = r.read(4)
  if bytes == 15: bytes += r.read(8)
  if bytes * 8 > r.remaining or r.failed: return false
  let limit = r.limit
  r.limit = r.pos + bytes * 8
  defer: r.limit = limit
  while r.remaining > 7:
    if r.read(2) != 2 or not psAllowed: break
    var psBits = r
    if not ps.readPs(psBits, slots): break
    r = psBits
  r.skip(r.remaining)

proc readData(s: var SbrPayload; ps: var PsState; r: var Bits): bool =
  let pair = s.channels == 2
  let nQ = s.freq.nQ
  let amp = s.header.ampRes
  let nts = s.slots shr 1
  if r.bit(): discard r.skip(if pair: 8 else: 4)
  s.coupling = pair and r.bit()
  if not s.ch[0].readGrid(r, nts, amp): return false
  if s.coupling:
    copyGrid(s.ch[0], s.ch[1])
  elif pair and not s.ch[1].readGrid(r, nts, amp):
    return false
  for ch in 0 ..< s.channels: s.ch[ch].readDtdf(r)
  s.ch[0].readInvf(r, nQ)
  if s.coupling:
    s.ch[1].invfMode[1] = s.ch[1].invfMode[0]
    s.ch[1].invfMode[0] = s.ch[0].invfMode[0]
  elif pair:
    s.ch[1].readInvf(r, nQ)
  template readLevelNoise(channel: int): bool =
    s.ch[channel].readNoise(r, nQ, 1, HuffNoise30dbT, HuffEnv30dbF)
  if not s.ch[0].readEnvelope(r, s.freq, false): return false
  if s.coupling:
    if not readLevelNoise(0) or not s.ch[1].readEnvelope(r, s.freq, true) or
        not s.ch[1].readNoise(r, nQ, 2, HuffNoiseBal30dbT, HuffEnvBal30dbF):
      return false
  else:
    if pair and not s.ch[1].readEnvelope(r, s.freq, false): return false
    for ch in 0 ..< s.channels:
      if not readLevelNoise(ch): return false
  for ch in 0 ..< s.channels: s.ch[ch].readHarmonics(r, s.freq.nHigh)
  r.readExtension(ps, s.slots, not pair)

func exp2(exponent: int): float32 {.inline.} =
  # All production callers constrain exponent to at least -126.
  cast[float32](min(exponent + 127, 255).uint32 shl 23)

func envelopePower(q, offset: int; coarse: bool): float32 {.inline.} =
  if coarse:
    exp2(q + offset)
  else:
    let odd = if (q and 1) == 0: 1'f64 else: 1.4142135623730951
    (exp2((q shr 1) + offset).float64 * odd).float32

proc dequantize(s: var SbrPayload) =
  let nQ = s.freq.nQ
  let bandCounts = [s.freq.nLow, s.freq.nHigh]
  if s.coupling:
    let coarse = s.ch[0].ampRes
    let panOffset = if coarse: 12 else: 24
    for e in 1 .. s.ch[0].numEnv:
      for k in 0 ..< bandCounts[s.ch[0].freqRes[e]]:
        let level = envelopePower(s.ch[0].envQ[e][k].int, 7, coarse)
        let pan = envelopePower(panOffset - s.ch[1].envQ[e][k].int, 0, coarse)
        let fac = (if level > 1e20'f32: 1'f32 else: level) / (1'f32 + pan)
        s.ch[0].env[e][k] = fac
        s.ch[1].env[e][k] = fac * pan
    for e in 1 .. s.ch[0].numNoise:
      for k in 0 ..< nQ:
        let level = exp2(7 - s.ch[0].noiseQ[e][k].int)
        let pan = exp2(12 - s.ch[1].noiseQ[e][k].int)
        let fac = level / (1'f32 + pan)
        s.ch[0].noise[e][k] = fac
        s.ch[1].noise[e][k] = fac * pan
  else:
    for ch in 0 ..< s.channels:
      template d: untyped = s.ch[ch]
      for e in 1 .. d.numEnv:
        for k in 0 ..< bandCounts[d.freqRes[e]]:
          let value = envelopePower(d.envQ[e][k].int, 6, d.ampRes)
          d.env[e][k] = if value > 1e20'f32: 1'f32 else: value
      for e in 1 .. d.numNoise:
        for k in 0 ..< nQ:
          d.noise[e][k] = exp2(6 - d.noiseQ[e][k].int)

proc disableSbrPayload*(s: var SbrPayload) =
  ## Invalid data requires a new SBR header. The owning decoder can
  ## still run the QMF in pure-upsampling mode and preserve PS state.
  s.started = false
  s.ready = false
  s.freq.kx = 32
  s.freq.m = 0
  for ch in 0 ..< 2: s.ch[ch].eA[1] = -1

proc readSbrPayload*(s: var SbrPayload; ps: var PsState; r: var Bits;
                     sampleRate, slots, channels: int; crc: bool): bool =
  ## The caller bounds r.limit to this FIL element. sampleRate is the
  ## SBR output rate and slots is the QMF time-slot count (30 or 32).
  if slots notin {30, 32} or channels notin {1, 2}: return false
  if s.rate != sampleRate or s.slots != slots or s.channels != channels:
    s = default(SbrPayload)
    s.disableSbrPayload()
    s.rate = sampleRate
    s.slots = slots
    s.channels = channels
  s.reset = false
  s.ready = false
  defer:
    if not result: s.disableSbrPayload()
  if crc and not r.skip(10): return false
  if r.bit():
    let header = r.readHeader()
    if r.failed: return false
    s.reset = not s.started or header.spectrum != s.header.spectrum
    if s.reset:
      if not s.freq.frequencyTables(header, sampleRate): return false
    elif header.limiterBands != s.header.limiterBands:
      s.freq.limiterTable(header.limiterBands)
    s.header = header
    s.started = true
  if r.failed: return false
  if s.started:
    if not s.readData(ps, r): return false
    s.dequantize()
    s.ready = true
  true

# SPDX-License-Identifier: Apache-2.0
## Spectral band replication for AAC-LC. The frequency patches, covariance
## filter and envelope adjustment follow rusty_aac 2.3.0 (Mata Network).

import ./[math32, qmf, ps, sbr_payload, sbr_tables, transport]

const
  Lookahead = 6
  AnalysisHistory = 8
  MaxBands = 48

type
  BandLevels = array[MaxBands, float32]
  SbrHistory = object
    analysis: QmfAnalysis
    synthesis: QmfSynthesis
    lowTail: array[AnalysisHistory, array[32, Complex]]
    highTail: array[Lookahead, array[MaxBands, Complex]]
    gainHistory, noiseHistory: array[5, BandLevels]
    smoothAt: int
    hadHarmonic: array[MaxBands, bool]
    chirp: array[5, float32]
    tailSlots: int
    noiseAt, sineAt: int

  SbrDecoder* = ref object
    core*: array[2, array[1024, float32]]
    payload: SbrPayload
    ps: PsState
    history: array[2, SbrHistory]
    low: QmfLow
    frames: array[2, QmfFrame]
    previousKx, previousM: int

func add(a, b: Complex): Complex {.inline.} =
  (a.re + b.re, a.im + b.im)

func scale(a: Complex; x: float32): Complex {.inline.} =
  (a.re * x, a.im * x)

func power(a: Complex): float32 {.inline.} =
  a.re * a.re + a.im * a.im

func correlate(a, b: Complex): Complex {.inline.} =
  (a.re * b.re + a.im * b.im, a.re * b.im - a.im * b.re)

proc inverseFilter(x: var QmfLow; k: int): tuple[a0, a1: Complex] =
  ## Order-2 complex covariance regression. Keep the accumulation order
  ## shared with the reference to reduce loss of precision on tonal bands.
  var p11, p22 = 0'f32
  var p00, p01, p12: Complex
  for i in 1 ..< 38:
    p11 += power(x[i][k])
    p00 = add(p00, correlate(x[i][k], x[i + 1][k]))
    p01 = add(p01, correlate(x[i][k], x[i + 2][k]))
  p22 = p11 + power(x[0][k])
  p11 += power(x[38][k])
  p12 = add(p00, correlate(x[0][k], x[1][k]))
  p00 = add(p00, correlate(x[38][k], x[39][k]))
  p01 = add(p01, correlate(x[0][k], x[2][k]))
  let det = p22 * p11 - power(p12) / 1.000001'f32
  if det != 0:
    let prod = complexMul(p00, p12)
    result.a1 = ((prod.re - p01.re * p11) / det, (prod.im - p01.im * p11) / det)
  if p11 != 0:
    let prod = complexMul(result.a1, (p12.re, -p12.im))
    result.a0 = ((-p00.re - prod.re) / p11, (-p00.im - prod.im) / p11)
  if power(result.a0) >= 16 or power(result.a1) >= 16:
    result = default(typeof(result))

proc generate(hi: var QmfFrame; x: var QmfLow;
              h: var SbrHistory; s: var SbrPayload; ch: int) =
  template f: untyped = s.freq
  template d: untyped = s.ch[ch]
  const Bandwidth = [0'f32, 0.75'f32, 0.9'f32, 0.98'f32]
  var alpha {.noinit.}: array[32, tuple[a0, a1: Complex]]
  for k in 0 ..< min(f.k0, 32):
    alpha[k] = inverseFilter(x, k)
  for n in 0 ..< f.nQ:
    var bw = if d.invfMode[0][n] + d.invfMode[1][n] == 1:
               0.6'f32 else: Bandwidth[d.invfMode[0][n]]
    let a = if bw < h.chirp[n]: 0.75'f32 else: 0.90625'f32
    bw = a * bw + (1 - a) * h.chirp[n]
    h.chirp[n] = if bw < 0.015625'f32: 0'f32 else: bw
  var k = f.kx
  var noiseBand = 0
  for patch in 0 ..< f.patchCount:
    for xBand in f.patchStart[patch] ..< f.patchStart[patch] + f.patchSize[patch]:
      while noiseBand + 1 < f.nQ and k >= f.fNoise[noiseBand + 1]:
        inc noiseBand
      let bw = h.chirp[noiseBand]
      let a0 = scale(alpha[xBand].a0, bw)
      let a1 = scale(alpha[xBand].a1, bw * bw)
      for t in 2 * d.tEnv[0] ..< 2 * d.tEnv[d.numEnv]:
        hi[t][k] = add(x[t + 2][xBand],
                       add(complexMul(x[t][xBand], a1),
                           complexMul(x[t + 1][xBand], a0)))
      inc k

proc estimate(hi: var QmfFrame; k, start, stop: int): float32 =
  for t in start ..< stop:
    result += power(hi[t][k])

proc adjust(hi: var QmfFrame; h: var SbrHistory; s: var SbrPayload; ch: int) =
  template f: untyped = s.freq
  template d: untyped = s.ch[ch]
  const
    Limiter = [0.70795'f32, 1'f32, 1.41254'f32, 1e10'f32]
    Smooth = [0.33333333'f32, 0.30150283'f32, 0.2181695'f32, 0.11516383'f32, 0.0318305'f32]
    Epsilon = 1.1920928955078125e-7'f32
    MinPositive = 1.17549435e-38'f32
  for e in 0 ..< d.numEnv:
    let t0 = 2 * d.tEnv[e]
    let t1 = 2 * d.tEnv[e + 1]
    let nEnv = int(d.numNoise > 1 and d.tEnv[e] >= d.tQ[1])
    let transient = e == d.eA[0] or e == d.eA[1]
    let frac = 1'f32 / (t1 - t0).float32
    let highRes = d.freqRes[e + 1] != 0
    let n = if highRes: f.nHigh else: f.nLow
    template edge(i: int): int =
      (if highRes: f.fHigh[i] else: f.fLow[i])
    var curr, orig, noise, gain, sine {.noinit.}: BandLevels
    var harmonic: array[MaxBands, bool]
    if d.addHarmonicFlag:
      for i in 0 ..< f.nHigh:
        let m = ((f.fHigh[i] + f.fHigh[i + 1]) shr 1) - f.kx
        harmonic[m] = d.addHarmonic[i] and (e >= d.eA[1] or h.hadHarmonic[m])
    var nBand = 0
    for i in 0 ..< n:
      let lo = edge(i)
      let hiBand = edge(i + 1)
      var hasHarmonic = false
      var groupEnergy = 0'f32
      for k in lo ..< hiBand:
        let m = k - f.kx
        let energy = estimate(hi, k, t0, t1)
        curr[m] = energy * frac
        groupEnergy += energy
        hasHarmonic = hasHarmonic or harmonic[m]
      groupEnergy *= frac / (hiBand - lo).float32
      for k in lo ..< hiBand:
        let m = k - f.kx
        if not s.header.interpolFreq: curr[m] = groupEnergy
        while nBand + 1 < f.nQ and k >= f.fNoise[nBand + 1]:
          inc nBand
        orig[m] = d.env[e + 1][i]
        let q = d.noise[nEnv + 1][nBand]
        let signal = orig[m] / (1 + q)
        noise[m] = root32(signal * q)
        sine[m] = if harmonic[m]: root32(signal) else: 0'f32
        gain[m] = if not hasHarmonic:
                    root32(orig[m] / ((1 + curr[m]) * (if transient: 1'f32 else: 1 + q)))
                  else:
                    root32(signal * q / (1 + curr[m]))
        gain[m] += MinPositive
    for band in 0 ..< f.nLim:
      let lo = f.fLim[band] - f.kx
      let hiBand = f.fLim[band + 1] - f.kx
      var wanted = 0'f32
      var measured = 0'f32
      for m in lo ..< hiBand:
        wanted += orig[m]
        measured += curr[m]
      let maxGain = min(100000'f32, Limiter[s.header.limiterGains] *
                        root32((Epsilon + wanted) / (Epsilon + measured)))
      var actual = 0'f32
      for m in lo ..< hiBand:
        noise[m] = min(noise[m], noise[m] * maxGain / gain[m])
        gain[m] = min(gain[m], maxGain)
        actual += curr[m] * gain[m] * gain[m] + sine[m] * sine[m]
        if not transient and sine[m] == 0:
          actual += noise[m] * noise[m]
      let boost = min(1.5848932'f32, root32((Epsilon + wanted) / (Epsilon + actual)))
      for m in lo ..< hiBand:
        gain[m] *= boost
        noise[m] *= boost
        sine[m] *= boost

    if e == 0 and s.reset:
      h.noiseAt = 0
      for j in 0 ..< 5:
        copyMem(addr h.gainHistory[j][0], addr gain[0], f.m * sizeof(float32))
        copyMem(addr h.noiseHistory[j][0], addr noise[0], f.m * sizeof(float32))
    for t in t0 ..< t1:
      let at = h.smoothAt
      copyMem(addr h.gainHistory[at][0], addr gain[0], f.m * sizeof(float32))
      copyMem(addr h.noiseHistory[at][0], addr noise[0], f.m * sizeof(float32))
      let phaseRe = [1'f32, 0'f32, -1'f32, 0'f32][h.sineAt]
      var phaseIm = [0'f32, 1'f32, 0'f32, -1'f32][h.sineAt]
      if (f.kx and 1) != 0: phaseIm = -phaseIm
      for m in 0 ..< f.m:
        var g = gain[m]
        var q = noise[m]
        if not s.header.smoothingMode and not transient:
          g = 0
          q = 0
          for j in 0 ..< 5:
            let past = (at + 5 - j) mod 5
            g += Smooth[j] * h.gainHistory[past][m]
            q += Smooth[j] * h.noiseHistory[past][m]
        h.noiseAt = (h.noiseAt + 1) and 511
        let k = f.kx + m
        var y = scale(hi[t][k], g)
        if sine[m] != 0:
          y = add(y, (sine[m] * phaseRe, sine[m] * phaseIm))
        elif not transient:
          y = add(y, (q * SbrNoise[2 * h.noiseAt], q * SbrNoise[2 * h.noiseAt + 1]))
        hi[t][k] = y
        phaseIm = -phaseIm
      h.smoothAt = (at + 1) mod 5
      h.sineAt = (h.sineAt + 1) and 3
    if e + 1 == d.numEnv:
      h.hadHarmonic = harmonic

proc prepare(s: SbrDecoder; ch, slots: int; active: bool) =
  template h: untyped = s.history[ch]
  template f: untyped = s.payload.freq
  template frame: untyped = s.frames[ch]
  let kx = if active: f.kx else: 32
  let previousKx = if s.previousKx == 0: 32 else: s.previousKx
  for t in 0 ..< AnalysisHistory:
    for k in 0 ..< 32:
      s.low[t][k] = if k < previousKx: h.lowTail[t][k] else: (0'f32, 0'f32)
  h.analysis.analyze(s.core[ch], slots, s.low)
  for t in 0 ..< slots:
    for k in kx ..< 32:
      s.low[AnalysisHistory + t][k] = (0'f32, 0'f32)
  if slots == 30:
    zeroMem(addr s.low[38][0], 2 * sizeof(s.low[0]))
  copyMem(addr h.lowTail[0][0], addr s.low[slots][0], sizeof(h.lowTail))

  zeroMem(addr frame[0][0], sizeof(frame))
  if active:
    generate(frame, s.low, h, s.payload, ch)
    adjust(frame, h, s.payload, ch)
  for t in 0 ..< slots + Lookahead:
    let endLow = if t < h.tailSlots: previousKx else: kx
    for k in 0 ..< endLow:
      frame[t][k] = s.low[t + 2][k]
    if t < h.tailSlots:
      for k in previousKx ..< previousKx + s.previousM:
        frame[t][k] = h.highTail[t][k - previousKx]
      for k in previousKx + s.previousM ..< kx + (if active: f.m else: 0):
        frame[t][k] = (0'f32, 0'f32)

  h.tailSlots = 0
  if active:
    h.tailSlots = max(0, 2 * s.payload.ch[ch].tEnv[s.payload.ch[ch].numEnv] - slots)
    for t in 0 ..< h.tailSlots:
      copyMem(addr h.highTail[t][0], addr frame[slots + t][kx], f.m * sizeof(Complex))
    for t in slots ..< slots + Lookahead:
      zeroMem(addr frame[t][kx], (64 - kx) * sizeof(Complex))

proc enhance*(s: SbrDecoder; extension: var SbrExtension; coreRate, extRate: int;
              signalledPs: bool; samples, channels: int; pcm: var openArray[int16]):
              tuple[samples, channels: int] =
  let slots = samples div 32
  let bands = if extRate == coreRate: 32 else: 64
  let active = extension.present and
    readSbrPayload(s.payload, s.ps, extension.payload, coreRate * 2, slots,
                   channels, extension.crc) and s.payload.ready
  if not active:
    disableSbrPayload(s.payload)
  let usePs = channels == 1 and (signalledPs or s.ps.psStarted())
  let outChannels = if usePs: 2 else: channels
  let outSamples = slots * bands
  if outSamples * outChannels > pcm.len:
    return
  for ch in 0 ..< channels:
    s.prepare(ch, slots, active)
  let top = if active: s.payload.freq.kx + s.payload.freq.m else: 32
  if usePs:
    if s.ps.psStarted():
      s.ps.applyPs(s.frames[0], s.frames[1], slots, min(bands, top))
    else:
      copyMem(addr s.frames[1][0][0], addr s.frames[0][0][0], sizeof(QmfFrame))
  for ch in 0 ..< outChannels:
    s.history[ch].synthesis.synthesize(s.frames[ch],
      cast[ptr UncheckedArray[int16]](addr pcm[ch]), outChannels, slots, bands)
  s.previousKx = if active: s.payload.freq.kx else: 32
  s.previousM = top - s.previousKx
  (outSamples, outChannels)

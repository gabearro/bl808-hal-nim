# SPDX-License-Identifier: Apache-2.0
## MPEG-4 Parametric Stereo syntax and QMF processing. Adapted from
## rusty_aac 2.3.0 (Mata Network).

import std/math
import ./[transport, qmf, ps_tables]

const
  MaxEnvelopes = 5
  MaxParameters = 34
  MaxHybridBands = 91
  AllpassBands = 50
  LongDelay = 14
  LongDelayBands = 12
  MaxSlots = 32
  Lookahead = 6
  ParameterCount = [10, 20, 34, 10, 20, 34]
  PhaseCount = [5, 11, 17, 5, 11, 17]

type
  Parameters = array[MaxParameters, int8]
  Envelopes = array[MaxEnvelopes, Parameters]
  Mixing = array[4, Complex]
  MixingBands = array[MaxParameters, Mixing]

  PsConfig = object
    iid, icc, extension: bool
    iidMode, iccMode, phaseCount: int

  PsFrame = object
    config: PsConfig
    envelopes: int
    border: array[MaxEnvelopes + 1, int]
    iid, icc, ipd, opd: Envelopes
    phase, bands34: bool

  PsState* = object
    frame: PsFrame
    started, mixedBands34: bool
    previousMix, currentMix, mixStep: MixingBands
    phaseCorrection: array[17, array[4, float32]]
    ipdHistory, opdHistory: array[MaxParameters, uint8]
    hybridInput: array[5, array[MaxSlots + 2 * Lookahead, Complex]]
    inputDelay: array[MaxHybridBands, Complex]
    secondDelay: array[AllpassBands, Complex]
    longDelay: array[LongDelayBands, array[LongDelay, Complex]]
    longIndex: int
    allpass0: array[AllpassBands, array[3, Complex]]
    allpass1: array[AllpassBands, array[4, Complex]]
    allpass2: array[AllpassBands, array[5, Complex]]
    allpassIndex: array[3, int]
    peak, power, transient: array[MaxParameters, float32]

func psStarted*(state: PsState): bool {.inline.} = state.started

proc delta(r: var Bits; book: int): int =
  var node = PsBookRoots[book]
  # Every branch is defined and the longest codeword has twenty bits.
  while node >= 0 and not r.failed:
    node = PsBookEdges[2 * node + ord(r.bit())].int
  -node - 33

proc readRow(r: var Bits; outRow: var Parameters; previous: Parameters;
             count, frequencyBook, bounds: int; wrap = false): bool =
  let timeDelta = r.bit()
  let book = frequencyBook + ord(timeDelta)
  var value = 0
  for i in 0 ..< count:
    if timeDelta:
      value = previous[i].int
    value += r.delta(book)
    if r.failed:
      return false
    if wrap:
      value = value and 7
    elif value notin -bounds .. bounds or (frequencyBook == 4 and value < 0):
      return false
    outRow[i] = value.int8
  true

template prior(rows, last: untyped; envelope: int): untyped =
  (if envelope == 0: last else: rows[envelope - 1])

proc phaseExtension(r: var Bits; f: var PsFrame; old: PsFrame): bool =
  f.phase = r.bit()
  if f.phase:
    let count = f.config.phaseCount
    for i in 0 ..< f.envelopes:
      let last = max(old.envelopes - 1, 0)
      if not r.readRow(f.ipd[i], prior(f.ipd, old.ipd[last], i), count, 6, 7, true) or
          not r.readRow(f.opd[i], prior(f.opd, old.opd[last], i), count, 8, 7, true):
        return false
  r.skip(1) # reserved_ps

proc extensions(r: var Bits; f: var PsFrame; old: PsFrame): bool =
  var bytes = r.read(4)
  if bytes == 15:
    bytes += r.read(8)
  if r.failed or bytes * 8 > r.remaining:
    return false
  let limit = r.limit
  r.limit = r.pos + bytes * 8
  defer: r.limit = limit
  while r.remaining > 7 and not r.failed:
    if r.read(2) == 0 and not r.phaseExtension(f, old):
      return false
  not r.failed and r.skip(r.remaining)

proc readPs*(state: var PsState; r: var Bits; slots: int): bool =
  ## The caller bounds r.limit to the enclosing SBR extension. Publish a
  ## complete frame together with the parsed header and delta history.
  if slots notin {30, 32}:
    return false
  var f = state.frame
  let header = r.bit()
  if header:
    f.config.iid = r.bit()
    if f.config.iid:
      f.config.iidMode = r.read(3)
      if f.config.iidMode > 5: return false
      f.config.phaseCount = PhaseCount[f.config.iidMode]
    f.config.icc = r.bit()
    if f.config.icc:
      f.config.iccMode = r.read(3)
      if f.config.iccMode > 5: return false
    f.config.extension = r.bit()
  elif not state.started:
    return false

  let variable = r.bit()
  const NumEnvelopes = [[0, 1, 2, 4], [1, 2, 3, 4]]
  f.envelopes = NumEnvelopes[ord(variable)][r.read(2)]
  f.border[0] = -1
  for i in 1 .. f.envelopes:
    f.border[i] = if variable: r.read(5) else: i * slots div f.envelopes - 1
    if f.border[i] < f.border[i - 1]: return false
  let last = max(state.frame.envelopes - 1, 0)
  if f.config.iid:
    let fine = f.config.iidMode >= 3
    let count = ParameterCount[f.config.iidMode]
    for i in 0 ..< f.envelopes:
      if not r.readRow(f.iid[i], prior(f.iid, state.frame.iid[last], i), count,
                       2 * ord(fine), (if fine: 15 else: 7)):
        return false
  else:
    f.iid = default(Envelopes)
  if f.config.icc:
    let count = ParameterCount[f.config.iccMode]
    for i in 0 ..< f.envelopes:
      if not r.readRow(f.icc[i], prior(f.icc, state.frame.icc[last], i), count, 4, 7):
        return false
  else:
    f.icc = default(Envelopes)
  if f.config.extension and not r.extensions(f, state.frame):
    return false
  if r.failed:
    return false
  if not f.phase:
    f.ipd = default(Envelopes)
    f.opd = default(Envelopes)

  let n = f.envelopes
  if n == 0 or f.border[n] < slots - 1:
    template fill(name: untyped; enabled: bool) =
      if enabled:
        f.name[n] = prior(f.name, state.frame.name[last], n)
    fill(iid, f.config.iid)
    fill(icc, f.config.icc)
    fill(ipd, f.phase)
    fill(opd, f.phase)
    if f.config.iid and f.config.iidMode < 3:
      for i in 0 ..< ParameterCount[f.config.iidMode]:
        if f.iid[n][i] notin -7'i8 .. 7'i8: return false
    inc f.envelopes
    f.border[f.envelopes] = slots - 1
  f.bands34 = if f.config.iid or f.config.icc:
    (f.config.iid and ParameterCount[f.config.iidMode] == 34) or
      (f.config.icc and ParameterCount[f.config.iccMode] == 34)
  else:
    state.frame.bands34
  state.frame = f
  state.started = true
  true

func add(a, b: Complex): Complex {.inline.} = (a.re + b.re, a.im + b.im)
func sub(a, b: Complex): Complex {.inline.} = (a.re - b.re, a.im - b.im)
func scale(a: Complex; g: float32): Complex {.inline.} = (a.re * g, a.im * g)
func conjugate(a: Complex): Complex {.inline.} = (a.re, -a.im)
func product(a, b: Complex): Complex {.inline.} =
  (a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re)

const
  # Parameter-band conversions from ISO Tables 8.46 and 8.47. Repeated
  # source indices in Downmix34 encode the weighted averages.
  Downmix34 = [[0,0,1,-1], [1,2,2,-1], [3,3,4,-1], [4,5,5,-1], [6,7,-1,-1],
               [8,9,-1,-1], [10,-1,-1,-1], [11,-1,-1,-1], [12,13,-1,-1],
               [14,15,-1,-1], [16,-1,-1,-1], [17,-1,-1,-1], [18,-1,-1,-1],
               [19,-1,-1,-1], [20,21,-1,-1], [22,23,-1,-1], [24,25,-1,-1],
               [26,27,-1,-1], [28,29,30,31], [32,33,-1,-1]]
  Expand20 = [[0,-1], [0,1], [1,-1], [2,-1], [2,3], [3,-1], [4,-1], [4,-1],
              [5,-1], [5,-1], [6,-1], [7,-1], [8,-1], [8,-1], [9,-1], [9,-1],
              [10,-1], [11,-1], [12,-1], [13,-1], [14,-1], [14,-1], [15,-1],
              [15,-1], [16,-1], [16,-1], [17,-1], [17,-1], [18,-1], [18,-1],
              [18,-1], [18,-1], [19,-1], [19,-1]]
  Expand10 = [0,0,0,1,1,1,2,2,2,2,3,3,4,4,4,4,5,5,6,6,7,7,7,7,8,8,8,8,9,9,9,9,9,9]

func remap(input: Parameters; count, band: int; is34: static bool): int {.inline.} =
  template get(i: int): int = (if i < count: int(input[i]) else: 0)
  if count == 0:
    return 0
  when is34:
    if count in {20, 11}:
      let row = Expand20[band]
      if row[1] < 0: get(row[0]) else: (get(row[0]) + get(row[1])) div 2
    elif count in {10, 5}:
      get(Expand10[band])
    else:
      get(band)
  else:
    if count in {34, 17}:
      let row = Downmix34[band]
      if row[1] < 0: get(row[0])
      elif row[2] < 0: (get(row[0]) + get(row[1])) div 2
      elif row[3] < 0: (get(row[0]) + get(row[1]) + get(row[2])) div 3
      else: (get(row[0]) + get(row[1]) + get(row[2]) + get(row[3])) div 4
    elif count in {10, 5}:
      get(band div 2)
    else:
      get(band)

proc remapHistory(s: var PsState; is34: static bool) =
  let priorMix = s.previousMix
  when is34:
    for b, row in Expand20:
      for i in 0 ..< 4:
        s.previousMix[b][i] = if row[1] < 0: priorMix[row[0]][i]
                             else: scale(add(priorMix[row[0]][i], priorMix[row[1]][i]), 0.5'f32)
  else:
    for b, row in Downmix34:
      for i in 0 ..< 4:
        let a = priorMix[row[0]][i]
        s.previousMix[b][i] = if row[1] < 0: a
          elif row[2] < 0: scale(add(a, priorMix[row[1]][i]), 0.5'f32)
          elif row[3] < 0: scale(add(add(a, priorMix[row[1]][i]), priorMix[row[2]][i]), 0.33333333'f32)
          else: scale(add(add(add(a, priorMix[row[1]][i]), priorMix[row[2]][i]), priorMix[row[3]][i]), 0.25'f32)

func hybridFilter(x: var array[MaxSlots + 2 * Lookahead, Complex]; at: int;
                  taps: array[7, Complex]): Complex {.inline.} =
  result = scale(x[at + 6], taps[6].re)
  for j in 0 ..< 6:
    let a = x[at + j]
    let b = x[at + 12 - j]
    let h = taps[j]
    result.re += h.re * (a.re + b.re) - h.im * (a.im - b.im)
    result.im += h.re * (a.im + b.im) + h.im * (a.re - b.re)

func split2(x: var array[MaxSlots + 2 * Lookahead, Complex]; at: int): array[2, Complex] =
  const OddTaps = [0.01899487526049'f32, -0.07293139167538'f32, 0.30596630545168'f32]
  let center = scale(x[at + 6], 0.5'f32)
  var odd: Complex
  for i, tap in OddTaps:
    let j = 2 * i + 1
    odd = add(odd, scale(add(x[at+j], x[at+12-j]), tap))
  [add(center, odd), sub(center, odd)]

proc analyze(s: var PsState; left: var QmfFrame; n: int; is34: static bool;
             outBands: var array[MaxHybridBands, Complex]) =
  when is34:
    for k in 0 ..< Filter34High.len:
      outBands[k] = hybridFilter(s.hybridInput[0], n, Filter34High[k])
    for k in 0 ..< Filter34Mid.len:
      outBands[12 + k] = hybridFilter(s.hybridInput[1], n, Filter34Mid[k])
    for i in 0 ..< 3:
      for k in 0 ..< Filter34Low.len:
        outBands[20 + 4 * i + k] = hybridFilter(s.hybridInput[2 + i], n, Filter34Low[k])
    for k in 32 ..< 91:
      outBands[k] = left[n][k - 27]
  else:
    var first: array[8, Complex]
    for k in 0 ..< first.len:
      first[k] = hybridFilter(s.hybridInput[0], n, Filter20High[k])
    outBands[0] = first[6]
    outBands[1] = first[7]
    outBands[2] = first[0]
    outBands[3] = first[1]
    outBands[4] = add(first[2], first[5])
    outBands[5] = add(first[3], first[4])
    let second = split2(s.hybridInput[1], n)
    let third = split2(s.hybridInput[2], n)
    outBands[6] = second[1]
    outBands[7] = second[0]
    outBands[8] = third[0]
    outBands[9] = third[1]
    for k in 10 ..< 71:
      outBands[k] = left[n][k - 7]

proc synthesize(outSlot: var array[64, Complex]; input: var array[MaxHybridBands, Complex];
                is34: static bool) =
  when is34:
    const Boundaries = [0, 12, 20, 24, 28, 32]
    for i in 0 ..< 5:
      var acc: Complex
      for j in Boundaries[i] ..< Boundaries[i + 1]:
        acc = add(acc, input[j])
      outSlot[i] = acc
    for k in 5 ..< 64:
      outSlot[k] = input[k + 27]
  else:
    var acc = input[0]
    for j in 1 ..< 6:
      acc = add(acc, input[j])
    outSlot[0] = acc
    outSlot[1] = add(input[6], input[7])
    outSlot[2] = add(input[8], input[9])
    for k in 3 ..< 64:
      outSlot[k] = input[k + 7]

func parameterBand(k: int; is34: static bool): int {.inline.} =
  when is34: BandMap34[k].int
  else: BandMap20[k].int

proc resetDelays(s: var PsState; start: int; is34: static bool) =
  const
    AllpassCount = if is34: 50 else: 30
    BandCount = if is34: 91 else: 71
    LongEnd = AllpassCount + LongDelayBands
  for k in start ..< BandCount:
    s.inputDelay[k] = default(Complex)
  for k in start ..< AllpassCount:
    s.secondDelay[k] = default(Complex)
    zeroMem(addr s.allpass0[k][0], sizeof(s.allpass0[k]))
    zeroMem(addr s.allpass1[k][0], sizeof(s.allpass1[k]))
    zeroMem(addr s.allpass2[k][0], sizeof(s.allpass2[k]))
  for k in max(start, AllpassCount) ..< LongEnd:
    zeroMem(addr s.longDelay[k - AllpassCount][0], sizeof(s.longDelay[0]))

proc transientGains(s: var PsState; input: var array[MaxHybridBands, Complex];
                    is34: static bool; gains: var array[MaxParameters, float32]) =
  const
    Bands = if is34: 91 else: 71
    Parameters = if is34: 34 else: 20
  var power: array[MaxParameters, float32]
  for k in 0 ..< Bands:
    let v = input[k]
    power[parameterBand(k, is34)] += v.re * v.re + v.im * v.im
  for k in 0 ..< Parameters:
    let value = power[k]
    s.peak[k] = max(s.peak[k] * 0.7659283'f32, value)
    s.power[k] += 0.25'f32 * (value - s.power[k])
    s.transient[k] += 0.25'f32 * (s.peak[k] - value - s.transient[k])
    let denom = 1.5'f32 * s.transient[k]
    gains[k] = if denom > s.power[k]: s.power[k] / denom else: 1'f32

proc allpass(input: Complex; delayed: var Complex; phase: Complex; gain: float32): Complex {.inline.} =
  result = sub(product(delayed, phase), scale(input, gain))
  delayed = add(input, scale(result, gain))

proc decorrelate(s: var PsState; input, output: var array[MaxHybridBands, Complex];
                 is34: static bool) =
  const
    BandCount = if is34: 91 else: 71
    AllpassCount = if is34: 50 else: 30
    DecayCutoff = if is34: 32 else: 10
    LongEnd = AllpassCount + LongDelayBands
    Delays = if is34: FractionalDelay34 else: FractionalDelay20
  var gains: array[MaxParameters, float32]
  s.transientGains(input, is34, gains)
  let longAt = s.longIndex
  let a0 = s.allpassIndex[0]
  let a1 = s.allpassIndex[1]
  let a2 = s.allpassIndex[2]
  for k in 0 ..< AllpassCount:
    let previous = s.secondDelay[k]
    s.secondDelay[k] = s.inputDelay[k]
    s.inputDelay[k] = input[k]
    let slope = clamp(1'f32 - 0.05'f32 * float32(k - DecayCutoff), 0'f32, 1'f32)
    let tap = Delays[k]
    var x = product(previous, tap[3])
    x = allpass(x, s.allpass0[k][a0], tap[0], 0.65143904'f32 * slope)
    x = allpass(x, s.allpass1[k][a1], tap[1], 0.5647181'f32 * slope)
    x = allpass(x, s.allpass2[k][a2], tap[2], 0.48954166'f32 * slope)
    output[k] = scale(x, gains[parameterBand(k, is34)])
  for k in AllpassCount ..< LongEnd:
    template delayed: untyped = s.longDelay[k - AllpassCount][longAt]
    output[k] = scale(delayed, gains[parameterBand(k, is34)])
    delayed = input[k]
  for k in LongEnd ..< BandCount:
    output[k] = scale(s.inputDelay[k], gains[parameterBand(k, is34)])
    s.inputDelay[k] = input[k]
  s.longIndex = if longAt == LongDelay - 1: 0 else: longAt + 1
  s.allpassIndex[0] = if a0 == 2: 0 else: a0 + 1
  s.allpassIndex[1] = (a1 + 1) and 3
  s.allpassIndex[2] = if a2 == 4: 0 else: a2 + 1

proc phaseVector(history: var uint8; current: int): Complex =
  const
    HalfRoot = 0.7071067811865475244'f32
    Cosine = [1'f32, HalfRoot, 0, -HalfRoot, -1, -HalfRoot, 0, HalfRoot]
    Sine = [0'f32, HalfRoot, 1, HalfRoot, 0, -HalfRoot, -1, -HalfRoot]
  let older = history.int shr 3
  let last = history.int and 7
  let re = 0.25'f32 * Cosine[older] + 0.5'f32 * Cosine[last] + Cosine[current]
  let im = 0.25'f32 * Sine[older] + 0.5'f32 * Sine[last] + Sine[current]
  history = uint8(last * 8 + current)
  let gain = 1'f32 / sqrt(re * re + im * im)
  (re * gain, im * gain)

proc prepareMix(s: var PsState; e: int; stepSize: float32; is34: static bool) =
  const
    ParameterBands = if is34: 34 else: 20
    PhaseBands = if is34: 17 else: 11
  template f: untyped = s.frame
  let c = f.config
  let fine = c.iid and c.iidMode >= 3
  let iidCount = if c.iid: ParameterCount[c.iidMode] else: 0
  let iccCount = if c.icc: ParameterCount[c.iccMode] else: 0
  let phaseCount = c.phaseCount
  for index in 0 ..< ParameterBands:
    let iid = f.iid[e].remap(iidCount, index, is34) + 7 + 23 * ord(fine)
    let icc = f.icc[e].remap(iccCount, index, is34)
    let real = if c.iccMode < 3: MixA[iid][icc] else: MixB[iid][icc]
    let left = if f.phase and index < PhaseBands:
      phaseVector(s.opdHistory[index], f.opd[e].remap(phaseCount, index, is34))
    else:
      (1'f32, 0'f32)
    let right = if f.phase and index < PhaseBands:
      product(left, conjugate(phaseVector(s.ipdHistory[index], f.ipd[e].remap(phaseCount, index, is34))))
    else:
      (1'f32, 0'f32)
    let target = [scale(left, real[0]), scale(right, real[1]),
                  scale(left, real[2]), scale(right, real[3])]
    s.currentMix[index] = s.previousMix[index]
    for i in 0 ..< target.len:
      s.mixStep[index][i] = scale(sub(target[i], s.currentMix[index][i]), stepSize)
      if f.phase and index < PhaseBands:
        s.phaseCorrection[index][i] = -2'f32 * s.currentMix[index][i].im
    s.previousMix[index] = target

proc stereo(s: var PsState; left, right: var array[MaxHybridBands, Complex];
            remaining: float32; is34, phase: static bool) =
  const
    Bands = if is34: 91 else: 71
    ParameterBands = if is34: 34 else: 20
  for i in 0 ..< ParameterBands:
    for j in 0 ..< 4:
      s.currentMix[i][j] = add(s.currentMix[i][j], s.mixStep[i][j])
  for k in 0 ..< Bands:
    let b = parameterBand(k, is34)
    let a = left[k]
    let d = right[k]
    var h = s.currentMix[b]
    when phase:
      if (is34 and k in 9..13) or (not is34 and k <= 1):
        # The selected hybrid bands start interpolation with conjugated
        # phase. The incoming envelope still has its ordinary phase.
        for i in 0 ..< 4:
          h[i].im += remaining * s.phaseCorrection[b][i]
      left[k] = add(product(h[0], a), product(h[2], d))
      right[k] = add(product(h[1], a), product(h[3], d))
    else:
      left[k] = add(scale(a, h[0].re), scale(d, h[2].re))
      right[k] = add(scale(a, h[1].re), scale(d, h[3].re))

proc applyMode(s: var PsState; left, right: var QmfFrame; slots, bands: int;
               is34: static bool) =
  when is34:
    const HybridExtra = 27
  else:
    const HybridExtra = 7
  if s.mixedBands34 != is34:
    s.remapHistory(is34)
    s.mixedBands34 = is34
    s.resetDelays(0, is34)
    zeroMem(addr s.peak[0], sizeof(s.peak))
    zeroMem(addr s.power[0], sizeof(s.power))
    zeroMem(addr s.transient[0], sizeof(s.transient))
    zeroMem(addr s.ipdHistory[0], sizeof(s.ipdHistory))
    zeroMem(addr s.opdHistory[0], sizeof(s.opdHistory))
  else:
    s.resetDelays(clamp(bands, 0, 64) + HybridExtra, is34)

  # Keep the low QMF bands intact until the FIR has used their six lookahead
  # slots. Higher bands only read the current slot, which can be overwritten.
  for k in 0 ..< s.hybridInput.len:
    for n in 0 ..< slots + Lookahead:
      s.hybridInput[k][n + Lookahead] = left[n][k]

  var hybridLeft, hybridRight: array[MaxHybridBands, Complex]
  for e in 0 ..< s.frame.envelopes:
    let start = s.frame.border[e] + 1
    let stop = s.frame.border[e + 1] + 1
    let step = 1'f32 / max(1, stop - start).float32
    s.prepareMix(e, step, is34)
    for n in start ..< min(stop, slots):
      s.analyze(left, n, is34, hybridLeft)
      s.decorrelate(hybridLeft, hybridRight, is34)
      if s.frame.phase:
        s.stereo(hybridLeft, hybridRight, (stop - n - 1).float32 * step, is34, true)
      else:
        s.stereo(hybridLeft, hybridRight, 0'f32, is34, false)
      synthesize(left[n], hybridLeft, is34)
      synthesize(right[n], hybridRight, is34)

  for k in 0 ..< s.hybridInput.len:
    for n in 0 ..< Lookahead:
      s.hybridInput[k][n] = s.hybridInput[k][slots + n]

proc applyPs*(state: var PsState; left, right: var QmfFrame; slots, bands: int) =
  ## Left carries the input before mixing. `bands` excludes the first
  ## inactive QMF band. Only the first `slots` output rows are synthesized.
  if slots notin {30, 32}:
    return
  if not state.started:
    for n in 0 ..< slots:
      right[n] = left[n]
  elif state.frame.bands34:
    state.applyMode(left, right, slots, bands, true)
  else:
    state.applyMode(left, right, slots, bands, false)

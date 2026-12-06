# SPDX-License-Identifier: Apache-2.0
## AAC synthesis filterbanks. The DCT-IV reduction and ELD overlap equations
## are adapted from rusty_aac 2.3.0 (Mata Network).

import std/math
import ./tables

type
  WindowSequence* = enum
    longOnly, longStart, eightShort, longStop

  Complex = tuple[re, im: float32]

  Filterbank* = object
    fft: array[512, Complex]
    time: array[2048, float32]
    shorts: array[1152, float32]

  ChannelHistory* = object
    kbd: bool
    eldHead: uint8 # newest ELD history block
    overlap: array[1536, float32] # up to three 512-sample ELD blocks

func times(a, b: Complex): Complex {.inline.} =
  (a.re * b.re - a.im * b.im, a.im * b.re + a.re * b.im)

template timesInline(a, b: Complex): Complex =
  block:
    let left: Complex = a
    let right: Complex = b
    (left.re * right.re - left.im * right.im, left.im * right.re + left.re * right.im)

func add(a, b: Complex): Complex {.inline.} = (a.re + b.re, a.im + b.im)
func sub(a, b: Complex): Complex {.inline.} = (a.re - b.re, a.im - b.im)
func scale(a: Complex; gain: float32): Complex {.inline.} = (a.re * gain, a.im * gain)
func minusI(a: Complex): Complex {.inline.} = (a.im, -a.re)

func roots(n: static int; phase, step: float64): array[n, Complex] =
  for i in 0 ..< n:
    let theta = phase + i.float64 * step
    result[i] = (cos(theta).float32, sin(theta).float32)

func sineWindow(n: static int): array[n, float32] =
  for i in 0 ..< n:
    result[i] = sin(PI * (i.float64 + 0.5) / (2 * n).float64).float32

func besselI0(x: float64): float64 =
  var term = 1.0
  result = term
  for i in 1..50:
    term *= (x / (2 * i).float64) ^ 2
    result += term
    if term < result * 1e-12:
      break

func kbdWindow(n: static int; alpha: float64): array[n, float32] =
  var running = 0.0
  var cumulative: array[n, float64]
  for i in 0..n:
    let x = 2.0 * i.float64 / n.float64 - 1.0
    running += besselI0(PI * alpha * sqrt(max(0.0, 1.0 - x * x)))
    if i < n:
      cumulative[i] = running
  for i in 0 ..< n:
    result[i] = sqrt(cumulative[i] / running).float32

template pack(coeffs, pre: untyped; i: int): Complex =
  timesInline((coeffs[2 * i], coeffs[2 * pre.len - 1 - 2 * i]), pre[i])

proc fftRadix2[N: static int](f: var Filterbank; twiddle: static array[N, Complex]) =
  var reversed = 0
  for i in 0 ..< N:
    f.fft[reversed] = (f.time[2 * i], f.time[2 * i + 1])
    var bit = N shr 1
    while bit != 0 and (reversed and bit) != 0:
      reversed = reversed xor bit
      bit = bit shr 1
    reversed = reversed xor bit
  var width = 2
  var step = N shr 1
  while width <= N:
    let half = width shr 1
    for base in countup(0, N - 1, width):
      var root = 0
      for i in base ..< base + half:
        let a = f.fft[i]
        let b = times(f.fft[i + half], twiddle[root])
        f.fft[i] = (a.re + b.re, a.im + b.im)
        f.fft[i + half] = (a.re - b.re, a.im - b.im)
        root += step
    step = step shr 1
    width = width shl 1

func dft5(x0, x1, x2, x3, x4: Complex): array[5, Complex] =
  const
    C1 = cos(2 * PI / 5).float32
    C2 = cos(4 * PI / 5).float32
    S1 = sin(2 * PI / 5).float32
    S2 = sin(4 * PI / 5).float32
  let p1 = add(x1, x4)
  let p2 = add(x2, x3)
  let d1 = sub(x1, x4)
  let d2 = sub(x2, x3)
  let base1 = add(x0, add(scale(p1, C1), scale(p2, C2)))
  let base2 = add(x0, add(scale(p1, C2), scale(p2, C1)))
  let rot1 = minusI(add(scale(d1, S1), scale(d2, S2)))
  let rot2 = minusI(sub(scale(d1, S2), scale(d2, S1)))
  [add(x0, add(p1, p2)), add(base1, rot1), add(base2, rot2),
   sub(base2, rot2), sub(base1, rot1)]

proc fft15(f: var Filterbank; coeffs: openArray[float32]; pre: openArray[Complex];
           offset, stride, dest: int) =
  ## The non-power-of-two transform sizes all have a factor of 15.
  ## Combine three 5-point transforms with a 3-point butterfly.
  const
    Roots15 = roots(9, 0.0, -2 * PI / 15)
    Sin120 = (sqrt(3.0) / 2).float32
  template inputs(row: int): untyped =
    block:
      let base = offset + row * stride
      let pitch = 3 * stride
      dft5(pack(coeffs, pre, base), pack(coeffs, pre, base + pitch),
           pack(coeffs, pre, base + 2 * pitch), pack(coeffs, pre, base + 3 * pitch),
           pack(coeffs, pre, base + 4 * pitch))
  let row0 = inputs(0)
  let row1 = inputs(1)
  let row2 = inputs(2)
  for k in 0 ..< 5:
    let a = row0[k]
    let b = timesInline(row1[k], Roots15[k])
    let c = timesInline(row2[k], Roots15[2 * k])
    let pair = add(b, c)
    let base = sub(a, scale(pair, 0.5'f32))
    let rot = minusI(scale(sub(b, c), Sin120))
    f.fft[dest + k] = add(a, pair)
    f.fft[dest + k + 5] = add(base, rot)
    f.fft[dest + k + 10] = sub(base, rot)

proc fftMixed(f: var Filterbank; coeffs: openArray[float32]; pre, twiddle: openArray[Complex];
              n, offset, stride, dest: int) =
  if n == 15:
    f.fft15(coeffs, pre, offset, stride, dest)
    return
  let half = n shr 1
  f.fftMixed(coeffs, pre, twiddle, half, offset, stride shl 1, dest)
  f.fftMixed(coeffs, pre, twiddle, half, offset + stride, stride shl 1, dest + half)
  var root = 0
  for k in dest ..< dest + half:
    let a = f.fft[k]
    let b = timesInline(f.fft[k + half], twiddle[root])
    f.fft[k] = add(a, b)
    f.fft[k + half] = sub(a, b)
    root += stride

proc imdct[N: static int](f: var Filterbank; coeffs: openArray[float32];
                          full: static bool) =
  ## Fold the transform around a complex FFT of length N/2. The ELD
  ## window uses only the middle N samples, so there is no unfolding there.
  const
    Half = N div 2
    Pre = roots(Half, -PI / (4 * N).float64, -PI / N.float64)
    Post = roots(Half, 0.0, PI / N.float64)
    FftRoots = roots(Half, 0.0, -2 * PI / Half.float64)
    Offset = if full: Half else: 0
    Gain = -1.0'f32 / N.float32
  when (Half and (Half - 1)) == 0:
    # Keep the packing pass sequential before the bit-reversal scatter.
    # Reuse the IMDCT output buffer, which is empty until the FFT finishes.
    for i in 0 ..< Half:
      let value = times((coeffs[2 * i], coeffs[N - 1 - 2 * i]), Pre[i])
      f.time[2 * i] = value.re
      f.time[2 * i + 1] = value.im
    f.fftRadix2(FftRoots)
  else:
    static: doAssert Half mod 15 == 0 and ((Half div 15) and (Half div 15 - 1)) == 0
    f.fftMixed(coeffs, Pre, FftRoots, Half, 0, 1, 0)
  for i in 0 ..< Half:
    let v = times(f.fft[i], (-Post[i].re, Post[i].im))
    f.time[Offset + N - 1 - 2 * i] = -v.re * Gain
    f.time[Offset + 2 * i] = v.im * Gain
  when full:
    for i in 0 ..< Half:
      f.time[i] = -f.time[N - 1 - i]
      f.time[N + Half + i] = f.time[N + Half - 1 - i]

func sample*(x: float32): int16 {.inline.} =
  if x >= 32767: 32767'i16
  elif x <= -32768: -32768'i16
  elif x >= 0: int16(x + 0.5'f32)
  elif x < 0: int16(x - 0.5'f32)
  else: 0'i16 # NaN from an extreme malformed spectrum

proc synthLc[N, Short: static int; T: int16 | float32](
                                  f: var Filterbank; h: var ChannelHistory;
                                  coeffs: openArray[float32]; sequence: WindowSequence;
                                  kbd: bool; pcm: var openArray[T];
                                  channel, stride: int) =
  const
    Start = (N - Short) div 2
    Stop = Start + Short
    LongWin = [sineWindow(N), kbdWindow(N, 4.0)]
    ShortWin = [sineWindow(Short), kbdWindow(Short, 6.0)]
  if sequence == eightShort:
    zeroMem(addr f.shorts[0], 9 * Short * sizeof(float32))
    for w in 0..7:
      imdct[Short](f, coeffs.toOpenArray(w * Short, (w + 1) * Short - 1), true)
      let left = if w == 0: h.kbd else: kbd
      for i in 0 ..< Short:
        f.shorts[w * Short + i] += f.time[i] * ShortWin[ord(left)][i]
        f.shorts[(w + 1) * Short + i] += f.time[Short + i] * ShortWin[ord(kbd)][Short - 1 - i]
  else:
    imdct[N](f, coeffs, true)

  for i in 0 ..< N:
    let current = case sequence
      of longOnly, longStart: f.time[i] * LongWin[ord(h.kbd)][i]
      of eightShort: (if i >= Start: f.shorts[i - Start] else: 0.0'f32)
      of longStop:
        if i < Start: 0.0'f32
        elif i < Stop: f.time[i] * ShortWin[ord(h.kbd)][i - Start]
        else: f.time[i]
    when T is int16:
      pcm[i * stride + channel] = sample(h.overlap[i] + current)
    else:
      pcm[i * stride + channel] = h.overlap[i] + current
    h.overlap[i] = case sequence
      of longOnly, longStop: f.time[N + i] * LongWin[ord(kbd)][N - 1 - i]
      of eightShort: (if i < Stop: f.shorts[i + Stop] else: 0.0'f32)
      of longStart:
        if i < Start: f.time[N + i]
        elif i < Stop: f.time[N + i] * ShortWin[ord(kbd)][Stop - 1 - i]
        else: 0.0'f32
  h.kbd = kbd

proc synthEld[N: static int](f: var Filterbank; h: var ChannelHistory;
                             coeffs: var openArray[float32]; pcm: var openArray[int16];
                             channel, stride: int) =
  const
    Half = N div 2
    Quarter = N div 4
    Win = when N == 512: EldWindow512 else: EldWindow480
  # Reorder the low-delay coefficients around the same IMDCT used for LC.
  for i in countup(0, Half - 1, 2):
    let even = coeffs[i]
    let odd = coeffs[i + 1]
    coeffs[i] = -coeffs[N - 1 - i]
    coeffs[i + 1] = coeffs[N - 2 - i]
    coeffs[N - 1 - i] = even
    coeffs[N - 2 - i] = -odd
  imdct[N](f, coeffs, false)
  for i in countup(0, N - 1, 2):
    f.time[i] = -f.time[i]
  # Each ELD frame replaces the oldest of the three previous transforms.
  # Rotate the logical order so keeping history needs one write per sample.
  let newest = int(h.eldHead)
  let middle = if newest == 2: 0 else: newest + 1
  let oldest = if middle == 2: 0 else: middle + 1
  let last = cast[ptr UncheckedArray[float32]](addr h.overlap[newest * N])
  let prior = cast[ptr UncheckedArray[float32]](addr h.overlap[middle * N])
  let first = cast[ptr UncheckedArray[float32]](addr h.overlap[oldest * N])
  template output(i: int; value: float32) =
    pcm[(i) * stride + channel] = sample(value)
  for i in Quarter ..< Half:
    output(i - Quarter, f.time[Half - 1 - i] * Win[i - Quarter] +
           last[i + Half] * Win[i + N - Quarter] -
           prior[Half - 1 - i] * Win[i + 2 * N - Quarter] -
           first[Half + i] * Win[i + 3 * N - Quarter])
  for i in 0 ..< Half:
    output(Quarter + i, f.time[i] * Win[i + Quarter] -
           last[N - 1 - i] * Win[i + Quarter + N] -
           prior[i] * Win[i + Quarter + 2 * N] +
           first[N - 1 - i] * Win[i + Quarter + 3 * N])
  for i in 0 ..< Quarter:
    output(Half + Quarter + i, f.time[i + Half] * Win[i + N - Quarter] -
           last[Half - 1 - i] * Win[i + 2 * N - Quarter] -
           prior[Half + i] * Win[i + 3 * N - Quarter])
  copyMem(first, addr f.time[0], N * sizeof(float32))
  h.eldHead = oldest.uint8

proc synthesize*(f: var Filterbank; h: var ChannelHistory;
                 coeffs: var openArray[float32]; sequence: WindowSequence; kbd: bool;
                 n: int; pcm: var openArray[int16]; channel, stride: int) =
  case n
  of 1024: synthLc[1024, 128, int16](f, h, coeffs, sequence, kbd, pcm, channel, stride)
  of 960: synthLc[960, 120, int16](f, h, coeffs, sequence, kbd, pcm, channel, stride)
  of 512: synthEld[512](f, h, coeffs, pcm, channel, stride)
  of 480: synthEld[480](f, h, coeffs, pcm, channel, stride)
  else: discard # lengths are validated with the stream configuration

proc synthesizeCore*(f: var Filterbank; h: var ChannelHistory;
                     coeffs: openArray[float32]; sequence: WindowSequence;
                     kbd: bool; n: int; pcm: var array[1024, float32]) =
  ## SBR needs the unclipped LC output. Quantize after the QMF synthesis.
  if n == 1024:
    synthLc[1024, 128, float32](f, h, coeffs, sequence, kbd, pcm, 0, 1)
  else:
    synthLc[960, 120, float32](f, h, coeffs, sequence, kbd, pcm, 0, 1)

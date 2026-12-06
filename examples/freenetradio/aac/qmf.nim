# SPDX-License-Identifier: Apache-2.0
## AAC spectral band replication quadrature mirror filterbank. The
## FFT and DCT-IV reductions are adapted from rusty_aac 2.3.0 (Mata Network).

import std/math
from ./filterbank import sample
import ./sbr_tables

type
  Complex* = tuple[re, im: float32]
  QmfFrame* = array[38, array[64, Complex]]  # up to 32 slots and six PS lookahead slots
  QmfLow* = array[40, array[32, Complex]]
  QmfAnalysis* = object
    samples: array[288 + 1024, float32]
  QmfSynthesis* = object
    history: array[10, array[128, float32]]
    head: int

func complexMul*(a, b: Complex): Complex {.inline.} =
  (a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re)

func roots(n: static int; phase, step: float64; scale = 1.0): array[n, Complex] =
  for k in 0 ..< n:
    let angle = phase + k.float64 * step
    result[k] = ((scale * cos(angle)).float32, (scale * sin(angle)).float32)

func bitReverse(n: static int): array[n, uint8] =
  for k in 0 ..< n:
    var v = k
    var width = n
    while width > 1:
      result[k] = result[k] shl 1 or uint8(v and 1)
      v = v shr 1
      width = width shr 1

proc butterflies[N: static int](a: var array[N, Complex];
                                twiddle: static array[N div 2, Complex]) =
  var half = 1
  var step = N div 2
  while half < N:
    for base in countup(0, N - 1, 2 * half):
      var root = 0
      for i in base ..< base + half:
        let left = a[i]
        let right = complexMul(a[i + half], twiddle[root])
        a[i] = (left.re + right.re, left.im + right.im)
        a[i + half] = (left.re - right.re, left.im - right.im)
        root += step
    half *= 2
    step = step div 2

const AnalysisWindow = block:
  var folded: array[320, float32]
  for k in 0 ..< folded.len:
    folded[k] = QmfWindow[2 * k]
  folded

proc analyze*(state: var QmfAnalysis; pcm: var array[1024, float32];
              slots: int; outp: var QmfLow) =
  const
    Rev = bitReverse(64)
    Pre = roots(64, -PI / 256, PI / 64)
    Post = roots(32, 0, -PI / 128, 2)
    Twiddle = roots(32, 0, PI / 32)
  let samples = 32 * slots
  copyMem(addr state.samples[288], addr pcm[0], samples * sizeof(float32))

  var a {.noinit.}: array[64, Complex]
  for slot in 0 ..< slots:
    let newest = 32 * slot + 319
    for n in 0 ..< 64:
      let i = newest - n
      let u = state.samples[i] * AnalysisWindow[n] +
              state.samples[i - 64] * AnalysisWindow[64 + n] +
              state.samples[i - 128] * AnalysisWindow[128 + n] +
              state.samples[i - 192] * AnalysisWindow[192 + n] +
              state.samples[i - 256] * AnalysisWindow[256 + n]
      a[Rev[n]] = (u * Pre[n].re, u * Pre[n].im)
    butterflies(a, Twiddle)
    for k in 0 ..< 32:
      outp[8 + slot][k] = complexMul(a[k], Post[k])
  copyMem(addr state.samples[0], addr state.samples[samples], 288 * sizeof(float32))

proc dct4(input: var array[64, float32]; output: var array[64, float32]) =
  const
    Rev = bitReverse(32)
    Pre = roots(32, -PI / 256, -PI / 64)
    Post = roots(32, 0, -PI / 64)
    Twiddle = roots(16, 0, -PI / 16)
  var a {.noinit.}: array[32, Complex]
  for i in 0 ..< 32:
    a[Rev[i]] = complexMul((input[2 * i], input[63 - 2 * i]), Pre[i])
  butterflies(a, Twiddle)
  for i in 0 ..< 32:
    let x = complexMul(a[i], Post[i])
    output[2 * i] = x.re
    output[63 - 2 * i] = -x.im

proc synthesize*(state: var QmfSynthesis; frame: var QmfFrame;
                 pcm: ptr UncheckedArray[int16]; stride, slots, bands: int) =
  ## The half-rate bank uses the even samples of the 64-band synthesis,
  ## with QMF bands 32..63 omitted from the DCT inputs.
  var re, im, realDct, imagDct {.noinit.}: array[64, float32]
  let step = 64 div bands
  for t in 0 ..< slots:
    if bands == 32:
      zeroMem(addr re[32], 32 * sizeof(float32))
      zeroMem(addr im[32], 32 * sizeof(float32))
    for k in 0 ..< bands:
      re[k] = frame[t][k].re
      im[k] = if (k and 1) == 0: frame[t][k].im else: -frame[t][k].im
    dct4(re, realDct)
    dct4(im, imagDct)
    state.head = if state.head == 0: 9 else: state.head - 1
    for i in 0 ..< 64:
      state.history[state.head][i] = (imagDct[63 - i] - realDct[i]) * (1'f32 / 64)
      state.history[state.head][127 - i] = (imagDct[63 - i] + realDct[i]) * (1'f32 / 64)
    var output: array[64, float32]
    for tap in 0 ..< 5:
      let first = (state.head + 2 * tap) mod 10
      let second = (first + 1) mod 10
      for j in 0 ..< bands:
        let k = step * j
        output[j] += state.history[first][k] * QmfWindow[tap * 128 + k]
        output[j] += state.history[second][64 + k] * QmfWindow[tap * 128 + 64 + k]
    for j in 0 ..< bands:
      pcm[(t * bands + j) * stride] = sample(output[j])

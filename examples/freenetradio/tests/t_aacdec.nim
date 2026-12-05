## Compare independently encoded ADTS and LOAS/LATM fixtures against PCM
## produced by reference decoders. Exercise partial input and stream reset.

import ../aacdec, ../mp3dec

const
  Lc = staticRead("data/aac/lc.aac")
  LcPcm = staticRead("data/aac/lc.pcm")
  Eld512 = staticRead("data/aac/eld512.loas")
  Eld512Pcm = staticRead("data/aac/eld512.pcm")
  Eld480 = staticRead("data/aac/eld480.loas")
  Eld480Pcm = staticRead("data/aac/eld480.pcm")

var
  decoder: AacDecoder
  pcm: array[MaxSamplesPerFrame, int16]

proc compareFixture*(stream, reference: string; rate, samples: int): bool =
  decoder.reset()
  if not looksLikeAac(stream.toOpenArrayByte(0, stream.high)):
    return false
  var at, frames: int
  var info: FrameInfo
  while at < stream.len:
    # A split payload must wait without losing the header or LATM config.
    let (prefix, pending) = decoder.decode(stream.toOpenArrayByte(at, at + 7), pcm, info)
    if prefix != 0 or pending != dsNoFrame:
      return false
    let (used, state) = decoder.decode(stream.toOpenArrayByte(at, stream.high), pcm, info)
    if state != dsDecoded or info.samplesProduced != samples or
        info.sampleRate != rate or info.channels != 2 or used <= 0:
      return false
    for i in 0 ..< 2 * samples:
      let p = 2 * (frames * 2 * samples + i)
      if p + 1 >= reference.len:
        return false
      let expected = cast[int16](uint16(reference[p]) or (uint16(reference[p + 1]) shl 8))
      if abs(int(pcm[i]) - int(expected)) > 3:
        return false
    inc at, used
    inc frames
  frames == 10 and frames * samples * 4 == reference.len

proc lcFixture*(): bool = compareFixture(Lc, LcPcm, 44100, 1024)
proc eld512Fixture*(): bool = compareFixture(Eld512, Eld512Pcm, 48000, 512)
proc eld480Fixture*(): bool = compareFixture(Eld480, Eld480Pcm, 48000, 480)

when isMainModule:
  import std/math
  import ../aac/filterbank

  const
    Long = 960
    Short = 120
    Bin = 71
    ShortBin = 33
    Amplitude = 2_000_000.0

  proc referenceSample(i, n, bin: int): float64 =
    ## Direct IMDCT of a single nonzero coefficient, with a sine window.
    let phase = PI / n.float64 * (i.float64 + 0.5 + n.float64 / 2)
    Amplitude / n.float64 * cos(phase * (bin.float64 + 0.5)) *
      sin(PI * (i.float64 + 0.5) / (2 * n).float64)

  block mixedRadixLong:
    var bank: Filterbank
    var history: ChannelHistory
    var coeffs: array[Long, float32]
    coeffs[Bin] = Amplitude.float32
    bank.synthesize(history, coeffs, longOnly, false, Long, pcm, 0, 1)
    for i in 0 ..< Long:
      doAssert abs(int(pcm[i]) - round(referenceSample(i, Long, Bin)).int) <= 1

  block mixedRadixShortOverlap:
    var bank: Filterbank
    var history: ChannelHistory
    var coeffs: array[Long, float32]
    # The last short window lies wholly in the following frame's overlap.
    coeffs[7 * Short + ShortBin] = Amplitude.float32
    bank.synthesize(history, coeffs, eightShort, false, Long, pcm, 0, 1)
    coeffs[7 * Short + ShortBin] = 0
    bank.synthesize(history, coeffs, longStop, false, Long, pcm, 0, 1)
    const Start = (Long - Short) div 2 + 7 * Short - Long
    for i in 0 ..< Long:
      let expected = if i in Start ..< Start + 2 * Short:
                       round(referenceSample(i - Start, Short, ShortBin)).int
                     else: 0
      doAssert abs(int(pcm[i]) - expected) <= 1

  doAssert lcFixture()
  doAssert eld512Fixture()
  doAssert eld480Fixture()
  doAssert lcFixture() # switch back from LATM, with fresh overlap state
  echo "AAC-LC and AAC-ELD PCM fixtures passed"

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
  pcm: array[MaxAacSamplesPerFrame, int16]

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
    HeAac1Adts = staticRead("data/aac/he_aac1.adts")
    HeAac1Loas = staticRead("data/aac/he_aac1.loas")
    HeAac2Adts = staticRead("data/aac/he_aac2.adts")
    HeAac2Loas = staticRead("data/aac/he_aac2.loas")
    HeAac1AdtsPcm = staticRead("data/aac/he_aac1.adts.pcm")
    HeAac1LoasPcm = staticRead("data/aac/he_aac1.loas.pcm")
    HeAac2AdtsPcm = staticRead("data/aac/he_aac2.adts.pcm")
    HeAac2LoasPcm = staticRead("data/aac/he_aac2.loas.pcm")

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

  proc checkHeAac(stream, reference: string; bitrate: int) =
    doAssert looksLikeAac(stream.toOpenArrayByte(0, stream.high))
    var at, frames, peak, totalBitrate: int
    while at < stream.len:
      var info: FrameInfo
      doAssert decoder.decode(stream.toOpenArrayByte(at, at + 7), pcm, info) ==
        (0, dsNoFrame)
      let (used, state) = decoder.decode(stream.toOpenArrayByte(at, stream.high), pcm, info)
      doAssert state == dsDecoded and used > 0
      doAssert info.sampleRate == 48_000 and info.samplesProduced == 2048
      doAssert info.channels == 2
      totalBitrate += info.bitrateKbps
      for i in 0 ..< info.samplesProduced * info.channels:
        peak = max(peak, abs(int(pcm[i])))
      if frames == 4:
        # A steady-state reference frame exercises reconstructed high
        # bands in v1 and left/right reconstruction from one core in v2.
        for ch in 0 .. 1:
          var power, error = 0'i64
          for j in 0 ..< info.samplesProduced:
            let i = j * 2 + ch
            let p = i * 2
            let expected = cast[int16](uint16(reference[p]) or
                                       (uint16(reference[p + 1]) shl 8)).int64
            let diff = pcm[i].int64 - expected
            power += expected * expected
            error += diff * diff
          doAssert power > 1_000_000 and power >= 250_000 * error # 54 dB
      inc at, used
      inc frames
    doAssert frames == 8 and peak > 1000
    doAssert abs(totalBitrate div frames - bitrate) <= 1

  doAssert lcFixture()
  doAssert eld512Fixture()
  doAssert eld480Fixture()
  decoder.reset()
  checkHeAac(HeAac1Adts, HeAac1AdtsPcm, 48)
  decoder.reset()
  checkHeAac(HeAac2Adts, HeAac2AdtsPcm, 32)
  decoder.reset()
  checkHeAac(HeAac1Loas, HeAac1LoasPcm, 48)
  # A fresh StreamMuxConfig within the same transport changes the core layout.
  checkHeAac(HeAac2Loas, HeAac2LoasPcm, 32)
  doAssert lcFixture() # switch back from HE-AAC, with fresh overlap state
  echo "AAC-LC, AAC-ELD, HE-AAC v1 and HE-AAC v2 fixtures passed"

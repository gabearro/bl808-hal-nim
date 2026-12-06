## Streaming AAC-LC, HE-AAC and AAC-ELD decoder for FreeNetRadio.

import ./aac/[transport, spectral, filterbank, sbr, tables]
import ./mp3dec

export MaxAacFrameBytes, looksLikeAac

const MaxAacSamplesPerFrame* = 2048 * 2

type
  AacDecoder* = object
    bank: Filterbank
    channel: array[2, spectral.Channel]
    history: array[2, ChannelHistory]
    mux: MuxConfig
    config: Config
    transport: Transport
    transportKnown, synced: bool
    seed: uint32
    enhancement: SbrDecoder
    spectrum: array[SpectrumBands, float32]
    spectrumWindows: uint32

proc reset*(a: var AacDecoder) =
  a.synced = false
  a.transportKnown = false
  a.mux.valid = false
  a.enhancement = nil
  a.spectrumWindows = 0

proc takeSpectrum*(a: var AacDecoder; energy: var array[SpectrumBands, float32]): uint32 =
  energy = a.spectrum
  result = a.spectrumWindows
  a.spectrumWindows = 0

func spectrumEdges(): array[SpectrumBands + 1, int] =
  # Compare frequency bins on the same fractional scale across frame sizes.
  # Band widths grow from one 1024-point bin near DC to roughly 1.5 kHz
  # near Nyquist at 44.1 kHz.
  for i in 0 .. SpectrumBands:
    result[i] = 1024 * i * i * i div (SpectrumBands * SpectrumBands * SpectrumBands)

const SpectrumEdges = spectrumEdges()

proc accumulateSpectrum(a: var AacDecoder; ch: var spectral.Channel) =
  let n = ch.windowSize()
  let windows = a.config.samples div n
  let norm = 1.0'f32 / (32768.0'f32 * n.float32)
  for band in 0 ..< SpectrumBands:
    let start = SpectrumEdges[band] * n div 1024
    let stop = SpectrumEdges[band + 1] * n div 1024
    var power = 0.0'f32
    for w in 0 ..< windows:
      let base = w * n
      for i in start ..< stop:
        let x = ch.coeffs[base + i] * norm
        power += x * x
    a.spectrum[band] += power
  a.spectrumWindows += uint32(windows)

proc decode*(a: var AacDecoder; input: openArray[byte]; pcm: var openArray[int16];
             info: var FrameInfo): tuple[consumed: int, status: DecodeStatus] =
  info = FrameInfo()
  a.spectrumWindows = 0
  var partial = input.len
  for at in 0 .. input.len - 3:
    let h = header(input, at)
    if h.size == 0 or (a.transportKnown and h.transport != a.transport):
      continue
    if h.size > input.len - at:
      if at == 0 and a.transportKnown:
        return (0, dsNoFrame)
      partial = min(partial, at)
      continue
    let next = header(input, at + h.size)
    let framed = (at == 0 and a.transportKnown) or
                 (next.size > 0 and next.transport == h.transport)
    var bits = initBits(input.toOpenArray(at + h.headerSize, at + h.size - 1))
    var config: Config
    var mux = a.mux
    let parsed = bits.payload(h, mux, config)
    if parsed != ok:
      if framed:
        a.synced = false
        a.transportKnown = true
        a.transport = h.transport
        a.mux = mux
        return (at + h.size, if parsed == unsupported: dsUnsupportedLayer else: dsCorrupt)
      continue
    if config.samples * config.channels > pcm.len:
      return (at + h.size, dsCorrupt)
    if not a.synced or at != 0 or config != a.config:
      zeroMem(addr a.history[0], sizeof(a.history))
      a.enhancement = nil
      a.seed = 0x1f2e3d4c'u32
      a.config = config
    var extension: SbrExtension
    if not bits.reconstruct(a.channel, config, a.seed, extension):
      a.synced = false
      if framed:
        a.transportKnown = true
        a.transport = h.transport
        a.mux = mux
        return (at + h.size, dsCorrupt)
      continue
    a.synced = true
    a.transportKnown = true
    a.transport = h.transport
    a.mux = mux
    zeroMem(addr a.spectrum[0], sizeof(a.spectrum))
    let coreRate = SampleRates[config.rateIndex]
    let enhanced = config.profile == lc and
      (extension.present or config.extensionRate != 0 or a.enhancement != nil)
    if enhanced and a.enhancement == nil:
      new(a.enhancement)
    for i in 0 ..< config.channels:
      template ch: untyped = a.channel[i]
      a.accumulateSpectrum(ch)
      if enhanced:
        a.bank.synthesizeCore(a.history[i], ch.coeffs, ch.windowSequence(), ch.kbd(),
                              config.samples, a.enhancement.core[i])
      else:
        a.bank.synthesize(a.history[i], ch.coeffs, ch.windowSequence(), ch.kbd(),
                          config.samples, pcm, i, config.channels)
    var rate = coreRate
    var samples = config.samples
    var channels = config.channels
    if enhanced:
      rate = if config.extensionRate != 0: config.extensionRate else: coreRate * 2
      (samples, channels) = a.enhancement.enhance(extension, coreRate, rate,
        config.parametricStereo, config.samples, config.channels, pcm)
      if samples == 0:
        a.synced = false
        return (at + h.size, dsCorrupt)
    info = FrameInfo(samplesProduced: samples, channels: channels,
                     sampleRate: rate,
                     bitrateKbps: (h.size * 8 * coreRate + config.samples * 500) div
                                  (config.samples * 1000))
    return (at + h.size, dsDecoded)
  # Only retain enough trailing bytes for a split transport header, or an
  # earlier candidate awaiting the rest of its payload.
  result = (min(partial, max(0, input.len - 6)), dsNoFrame)

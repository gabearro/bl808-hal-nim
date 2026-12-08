## Decoding and output: compressed audio from the `pipe.stream` buffer into the I2S ring,
## with buffering, the equaliser, volume, sample-rate changes, meters and
## fading in/out around starts and stops (the audio half of upstream
## `src/radio.rs`: `audio_task` and `meter_level`).
##
## Upstream's task is a loop; here one `step` is one piece of it and the
## result says how the caller should wait before the next: 20 ms when there
## is nothing to play, 10 ms at the end of a pass, or just a yield after
## decoding a frame (a frame takes milliseconds to decode: the display and
## network run between frames rather than after several back to back).
##
## The decoder and the DAC are reached through small proc tables, so this
## module has no hardware in it and is tested on the host. Pure Nim.

import ./mp3dec, ./i2s_ring, ./eq, ./pipe, ./status, ./spectrum, ./diag, ./timebase
when defined(bl808m0) and defined(radioProfiler):
  import bl808/kernel/profiler

const
  Prebuffer* = UpstreamPipeLen * 15 div 16
    ## Start (or resume) playback once the pipe holds this much (nearly
    ## upstream's whole pipe, whatever this build's size) and has stayed so
    ## for `PrebufferHoldMs`, so the TCP receive buffer behind it fills too. Starting with every buffer full matters at high bitrates:
    ## the buffers are sized in bytes, ~0.5 s in all at 320 kbit/s, and some
    ## servers send in ~16 KB lumps with pauses of up to ~0.5 s between them.
  PrebufferHoldMs* = 400
  WeakReserveMs = 9000'u32
  WeakReserveMaxMs = 12_000'u32
  Window* = 4 * 1024
    ## Decoder input window. The decoder needs a couple of frames beyond the
    ## current one to recognise it (an MP3 frame is ~420 bytes at
    ## 128 kbit/s, ~1 KB at 320 kbit/s).
  MinDecodeInput* = 2560
  FadeFrames* = 1024
    ## Fade length for starting and stopping: ~23 ms at 44.1 kHz. Without
    ## these the output would jump between silence and mid-waveform audio,
    ## which clicks.
  ResyncLeadFrames = 256
  StarvedQueueFrames = 512
  InitialSampleRate* = 44_100'u32

type
  StepResult* = enum
    srIdle    ## nothing to play or still buffering: come back in 20 ms
    srWait    ## the ring is full or the data ran out: come back in 10 ms
    srYield   ## more work is ready: let the other tasks run, then continue
    srDecodePending ## wait for an outstanding asynchronous decode

  DecodeFn* = proc(ctx: pointer; input: openArray[byte]; pcm: var openArray[int16];
                   info: var FrameInfo): tuple[consumed: int, status: DecodeStatus] {.nimcall.}
  SpectrumFn* = proc(ctx: pointer; energy: var array[SpectrumBands, float32]): uint32 {.nimcall.}

  DecoderOps* = object
    ctx*: pointer
    decode*: DecodeFn
    takeSpectrum*: SpectrumFn
    decodeUs*: proc(): uint32 {.nimcall.}
    reset*: proc(ctx: pointer) {.nimcall.}

  OutputOps* = object
    ## The DAC side. All four are required.
    readPos*: proc(): int {.nimcall.}
      ## Sample index (even) the DMA will read next.
    commit*: proc(ring: var I2sRing) {.nimcall.}
      ## Make what was written to the ring visible to the DMA
      ## (`ring.takeDirty`, then clean those cache lines).
    setSampleRate*: proc(ring: var I2sRing; rate: uint32) {.nimcall.}
      ## Stop the output, call `ring.restart()`, commit, set the new rate
      ## and start reading again from sample 0.
    actualRate*: proc(rate: uint32): uint32 {.nimcall.}
      ## The exact rate the clock dividers give for `rate`.

  PendingPcm = object
    info: FrameInfo
    nextFrame: int
    peakL, peakR: int32
    decodeUs: uint32

  Player* = object
    ring*: I2sRing
    mp3, aac: DecoderOps
    aacWindow, aacPcmSamples: int
    pcmChunkFrames: int
    sniff: proc(input: openArray[byte]): bool {.nimcall.}
    codec: StreamCodec
    waitingForInput: bool
    output: OutputOps
    window: ptr UncheckedArray[byte]   ## `Window` bytes
    pcm: ptr UncheckedArray[int16]     ## room for either codec's PCM
    pendingPcm: PendingPcm
    windowLen: int
    eq: Eq
    sampleRate: uint32                 ## what the output is running at
    playing: bool
    generation: uint32
    decodeTotalUs: uint64
    decodeCount: uint32
    fadeInLeft: int                    ## frames of fade-in still to apply
    playStartedUs: uint64
    fullSince: uint64                  ## when the pipe became full while prebuffering
    fullSinceSet: bool
    when defined(radioWeakLink):
      reserveMs: uint32
    lastPassUs: uint64
    inPass: bool                       ## between the top of a pass and its end
    waitingForDecode: bool
    gain: int32                        ## this pass's volume, 0..32768

static:
  doAssert SpectrumBands == spectrum.Bands

template st: untyped = status.player
  ## The shared status (this module's own name hides the bare identifier).

func meterLevel*(peak: int32): uint8 =
  ## Peak sample (0..32768) to a meter level 0..255 on a decibel scale
  ## spanning -48 dB (0) to full scale (255). log2 from the bit position
  ## plus 4 bits of mantissa; no floating point needed.
  if peak <= 0:
    return 0
  var bits = 0'i32                     # floor(log2)
  while (peak shr (bits + 1)) != 0:
    inc bits
  let mantissa = if bits >= 4: (peak shr (bits - 4)) and 15 else: (peak shl (4 - bits)) and 15
  let log2x16 = bits * 16 + mantissa   # full scale (2^15) = 240
  const RangeX16 = 8 * 16              # 8 bits = 48 dB
  uint8(clamp((log2x16 - (240 - RangeX16)) * 255 div RangeX16, 0, 255))

func satU32(v: uint64): uint32 {.inline.} =
  if v > high(uint32).uint64: high(uint32) else: uint32(v)

func volumeGain*(volume: int): int32 {.inline.} =
  ## 0..100 to 0..32768 on a perceptual-ish (square) curve.
  int32((volume * volume * 32768) div 10_000)

proc initPlayer*(p: var Player; ringBuf: ptr UncheckedArray[int16];
                 window: ptr UncheckedArray[byte]; pcm: ptr UncheckedArray[int16];
                 dec: DecoderOps; output: OutputOps; aac: DecoderOps = DecoderOps();
                 aacWindow = Window;
                 sniff: proc(input: openArray[byte]): bool {.nimcall.} = nil;
                 aacPcmSamples = MaxSamplesPerFrame; pcmChunkFrames: Positive = high(int)) =
  ## `ringBuf` holds `RingLen` samples, `window` `Window` bytes and `pcm`
  ## `max(MaxSamplesPerFrame, aacPcmSamples)` samples. Supply `aacWindow`
  ## compressed bytes when using AAC. `pcmChunkFrames` bounds mixing per turn.
  ## The output is already running (silence)
  ## at `InitialSampleRate`, reading from sample 0.
  p = Player(mp3: dec, aac: aac, aacWindow: aacWindow,
             aacPcmSamples: aacPcmSamples, pcmChunkFrames: pcmChunkFrames,
             sniff: sniff, output: output, window: window, pcm: pcm,
             eq: initEq(), sampleRate: InitialSampleRate,
             generation: high(uint32), lastPassUs: nowUs())
  initRing(p.ring, ringBuf)
  p.output.commit(p.ring)

func playing*(p: Player): bool {.inline.} = p.playing
func sampleRate*(p: Player): uint32 {.inline.} = p.sampleRate
func windowLen*(p: Player): int {.inline.} = p.windowLen

func queuedFrames*(p: Player): int {.inline.} = p.ring.queuedFrames
  ## Frames decoded and not yet played.

proc fadeOut(p: var Player) {.inline.} =
  p.ring.fadeOut(p.output.readPos(), FadeFrames)

proc beginPass(p: var Player): bool =
  ## The top of upstream's loop, down to the decode loop. False means there
  ## is nothing to decode now (wait 20 ms).
  stats.audioLoops += 1
  p.ring.consumePlayed(p.output.readPos())
  let now = nowUs()
  stats.maxLoopGapUs = max(stats.maxLoopGapUs, satU32(now - p.lastPassUs))
  p.lastPassUs = now
  if p.playing:
    let queued = p.ring.queuedFrames.uint32
    stats.minQueued = min(stats.minQueued, queued)
    when defined(bl808m0) and defined(radioProfiler):
      profileAudioQueue(queued)
  let phase = st.phase
  let volume = if st.muted: 0 else: st.volume.int

  # New stream or stopped: drop everything and go quiet.
  if st.generation != p.generation:
    p.generation = st.generation
    p.windowLen = 0
    p.codec = st.codec
    p.pendingPcm = PendingPcm()
    p.fullSinceSet = false
    p.playing = false
    when defined(radioWeakLink):
      p.reserveMs = WeakReserveMs
    if p.aac.reset != nil:
      p.aac.reset(p.aac.ctx)
    p.fadeOut()
  if phase notin {phBuffering, phPlaying}:
    p.pendingPcm = PendingPcm()
    if p.playing:
      p.playing = false
      p.fadeOut()
    return false

  if p.codec == scAuto and st.codec != scAuto:
    p.codec = st.codec
  let buffered = stream.len + p.windowLen
  let capacity = if p.codec == scAac: p.aacWindow else: Window
  st.bufferPct = uint8(buffered * 100 div (PipeLen + capacity))

  if not p.playing:
    var target = Prebuffer
    when defined(radioWeakLink):
      if st.liveStream:
        let kbps = max(st.bitrateHint, st.bitrate)
        let estimate = if kbps != 0: min(kbps, 512) else: 128'u32
        target = max(Prebuffer, min(PipeLen * 7 div 8, (estimate * p.reserveMs div 8).int))
    if buffered < target:
      p.fullSinceSet = false
      return false
    if not p.fullSinceSet:
      p.fullSince = now
      p.fullSinceSet = true
    if nowUs() - p.fullSince < PrebufferHoldMs * 1000:
      return false
    p.fullSinceSet = false
    p.playing = true
    p.playStartedUs = nowUs()
    p.ring.flushSilence(p.output.readPos())
    p.fadeInLeft = FadeFrames
    setPhase(phPlaying, "")

  p.gain = volumeGain(volume)
  true

proc emitPcm(p: var Player; dec: DecoderOps): StepResult =
  ## Queue one chunk. Keep the remaining samples in the decoder output
  ## buffer until the next turn or until the DMA frees space.
  template pending: untyped = p.pendingPcm
  template info: untyped = pending.info
  let rate = info.sampleRate.uint32
  let stereo = info.channels == 2
  let start = pending.nextFrame
  let free = p.ring.freeFrames
  let stop = min(info.samplesProduced, start + min(free, p.pcmChunkFrames))
  for f in start ..< stop:
    let l = if stereo: p.pcm[2 * f] else: p.pcm[f]
    let r = if stereo: p.pcm[2 * f + 1] else: p.pcm[f]
    var g = p.gain
    if p.fadeInLeft > 0:
      dec p.fadeInLeft
      g = p.gain * int32(FadeFrames - p.fadeInLeft) div FadeFrames.int32
    # Meter the music itself (before volume), so it moves even at low volume.
    pending.peakL = max(pending.peakL, abs(l.int32))
    pending.peakR = max(pending.peakR, abs(r.int32))
    let (el, er) = p.eq.process(l, r)
    p.ring.push(int16(ashr(el.int32 * g, 15)), int16(ashr(er.int32 * g, 15)))
  pending.nextFrame = stop
  if stop < info.samplesProduced:
    return (if stop - start < free: srYield else: srWait)
  var energy: array[SpectrumBands, float32]
  let n = dec.takeSpectrum(dec.ctx, energy)
  spectrum.publish(energy, n)
  st.sampleRate = p.output.actualRate(rate)
  st.bitrate = info.bitrateKbps.uint32
  st.channels = info.channels.uint8
  # Nothing on the meters when muted / volume 0.
  st.levelL = if p.gain == 0: 0'u8 else: meterLevel(pending.peakL)
  st.levelR = if p.gain == 0: 0'u8 else: meterLevel(pending.peakR)
  st.decodeMaxUs = max(st.decodeMaxUs, pending.decodeUs)
  st.decodeAvgUs = satU32(p.decodeTotalUs div max(p.decodeCount, 1).uint64)
  if p.decodeCount >= 1000:
    p.decodeTotalUs = p.decodeTotalUs div 2
    p.decodeCount = p.decodeCount div 2
  srYield

proc emitFrame(p: var Player; dec: DecoderOps; info: FrameInfo; us: uint32): StepResult =
  p.decodeTotalUs += us
  p.decodeCount += 1
  let rate = info.sampleRate.uint32
  if rate != p.sampleRate:
    p.sampleRate = rate
    p.output.setSampleRate(p.ring, rate)
  p.eq.update(rate)
  p.pendingPcm = PendingPcm(info: info, decodeUs: us)
  p.emitPcm(dec)

proc decodeOne(p: var Player): StepResult =
  ## One turn of upstream's decode loop.
  # Flush pending PCM before accepting the next compressed frame.
  p.waitingForInput = false
  if p.pendingPcm.nextFrame < p.pendingPcm.info.samplesProduced:
    let dec = if p.codec == scAac: p.aac else: p.mp3
    return p.emitPcm(dec)
  # Decode ahead while leaving queued audio on smaller rings.
  if p.ring.freeFrames <= MaxSamplesPerFrame div 2 + 64:
    return srWait
  let capacity = if p.codec == scAac: p.aacWindow else: Window
  if p.windowLen < capacity:
    p.windowLen += stream.read(toOpenArray(p.window, p.windowLen, capacity - 1))
  if p.codec == scAuto and p.windowLen >= MinDecodeInput:
    p.codec = if p.sniff != nil and p.sniff(toOpenArray(p.window, 0, p.windowLen - 1)):
                scAac else: scMp3
    st.codec = p.codec
  let pcmSamples = if p.codec == scAac: p.aacPcmSamples else: MaxSamplesPerFrame
  if p.codec == scAac and p.ring.freeFrames <= min(pcmSamples, RingFrames) div 2 + 64:
    return srWait
  let minInput = if p.codec == scAac: 3 else: MinDecodeInput
  if p.windowLen < minInput:
    p.waitingForInput = true
    return srWait
  let dec = if p.codec == scAac: p.aac else: p.mp3
  if dec.decode == nil: return srWait
  var info: FrameInfo
  let started = nowUs()
  let (used, status) = dec.decode(dec.ctx, toOpenArray(p.window, 0, p.windowLen - 1),
                                  toOpenArray(p.pcm, 0, pcmSamples - 1), info)
  if status == dsPending:
    return srDecodePending
  let workerUs = if dec.decodeUs == nil: 0'u32 else: dec.decodeUs()
  let us = if workerUs == 0: satU32(nowUs() - started) else: workerUs
  if used > 0:
    moveMem(addr p.window[0], addr p.window[used], p.windowLen - used)
  p.windowLen -= used

  case status
  of dsDecoded:
    let next = p.emitFrame(dec, info, us)
    if next == srWait or used != 0: return next
  of dsNoFrame: stats.decodeErrors[0] += 1
  of dsReservoirUnavailable: stats.decodeErrors[1] += 1
  of dsCorrupt: stats.decodeErrors[2] += 1
  of dsUnsupportedLayer: stats.decodeErrors[3] += 1
  of dsPending: discard
  p.waitingForInput = used == 0
  if used != 0: srYield else: srWait

proc endPass(p: var Player) =
  ## Running dry: go back to buffering. If audio is still queued, fade it
  ## out; if the DMA already caught up, the output is silent anyway.
  let buffered = stream.len + p.windowLen
  let starved = if p.codec == scAac: p.waitingForInput and stream.len == 0
                else: buffered < MinDecodeInput
  let queued = p.ring.queuedFrames
  let overtaken = p.ring.resyncIfUnderrun(p.output.readPos(), ResyncLeadFrames)
  if overtaken or (starved and queued < StarvedQueueFrames):
    when defined(bl808m0) and defined(radioProfiler):
      profileAudioQueue(if overtaken: 0'u32 else: queued.uint32, underrun = true)
    stats.underrunInfo = [satU32((nowUs() - p.playStartedUs) div 1000),
                          (if overtaken: 1'u32 else: 2'u32), buffered.uint32, queued.uint32]
    st.underruns += 1
    when defined(radioWeakLink):
      if starved and st.liveStream:
        p.reserveMs = min(WeakReserveMaxMs, p.reserveMs + 1500)
    p.playing = false
    p.fadeOut()
    setPhase(phBuffering, "")

proc step*(p: var Player): StepResult =
  ## Run the player a little; see `StepResult` for what to do next.
  if p.generation != st.generation or (p.waitingForDecode and
      st.phase notin {phBuffering, phPlaying}):
    p.inPass = false
    p.waitingForDecode = false
  if not p.inPass:
    if not p.beginPass():
      p.output.commit(p.ring)
      return srIdle
    p.inPass = true
  result = p.decodeOne()
  p.waitingForDecode = result == srDecodePending
  if result == srWait:
    p.inPass = false
    p.endPass()
  p.output.commit(p.ring)

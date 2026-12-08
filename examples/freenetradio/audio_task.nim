## The audio task: MP3/AAC decode, EQ, volume, fades and meters into the I2S ring
## (upstream `radio::audio_task`). All of the logic is in `player.nim`; this
## file gives it the real decoder and DAC, the buffers that are too big for
## anything but the heap, and a loop to run in. Firmware only.

import bl808/kernel/cps
import ./mp3dec, ./i2s_ring, ./i2s_out, ./player, ./diag, ./timebase
import ./mp3_d0_client, ./aacdec
when defined(bl808m0) and defined(radioProfiler):
  import bl808/kernel/profiler
  import ./status

type
  Audio = object
    player: Player
    decoder: Mp3Decoder                          # ~22 KB
    aac: ptr AacDecoder
    window: array[MaxAacFrameBytes, byte]
    when not (FullAudioWorker and D0DecoderEnabled):
      pcm: array[MaxAacSamplesPerFrame, int16]

var audio: ptr Audio

const PcmChunkFrames = 512

proc decodeFrame(ctx: pointer; mp3: openArray[byte]; pcm: var openArray[int16];
                 info: var FrameInfo): tuple[consumed: int, status: DecodeStatus] {.nimcall.} =
  when defined(bl808m0) and defined(radioProfiler):
    let span = beginProfileSpan()
  var decodedRemotely = false
  when D0DecoderEnabled:
    if workerEnabled:
      result = decodeOnD0(mp3, pcm, info, dcMp3)
      decodedRemotely = workerEnabled
  if not decodedRemotely:
    result = cast[ptr Mp3Decoder](ctx)[].decode(mp3, pcm, info)
  when defined(bl808m0) and defined(radioProfiler):
    endProfileSpan(span, prDecode, work = (result.status == dsDecoded).uint32)

proc spectrumOf(ctx: pointer; energy: var array[SpectrumBands, float32]): uint32 {.nimcall.} =
  when D0DecoderEnabled:
    if workerEnabled:
      return workerSpectrum(energy)
  cast[ptr Mp3Decoder](ctx)[].takeSpectrum(energy)

proc decodeAac(ctx: pointer; input: openArray[byte]; pcm: var openArray[int16];
               info: var FrameInfo): tuple[consumed: int, status: DecodeStatus] {.nimcall.} =
  let a = cast[ptr Audio](ctx)
  when defined(bl808m0) and defined(radioProfiler):
    let span = beginProfileSpan()
  var decodedRemotely = false
  when FullAudioWorker and D0DecoderEnabled:
    if workerEnabled:
      result = decodeOnD0(input, pcm, info, dcAac)
      decodedRemotely = workerEnabled
  if not decodedRemotely:
    if a.aac == nil:
      a.aac = createShared(AacDecoder)
    result = a.aac[].decode(input, pcm, info)
  when defined(bl808m0) and defined(radioProfiler):
    endProfileSpan(span, prDecode, work = (result.status == dsDecoded).uint32)

proc aacSpectrum(ctx: pointer; energy: var array[SpectrumBands, float32]): uint32 {.nimcall.} =
  when FullAudioWorker and D0DecoderEnabled:
    if workerEnabled:
      return workerSpectrum(energy)
  cast[ptr Audio](ctx).aac[].takeSpectrum(energy)

proc resetAac(ctx: pointer) {.nimcall.} =
  let a = cast[ptr Audio](ctx)
  if a.aac != nil:
    a.aac[].reset()

proc dacReadPos(): int {.nimcall.} = i2s_out.readPos()
proc dacCommit(ring: var I2sRing) {.nimcall.} = i2s_out.commit(ring)
proc dacSetSampleRate(ring: var I2sRing; rate: uint32) {.nimcall.} = i2s_out.setSampleRate(ring, rate)
proc dacActualRate(rate: uint32): uint32 {.nimcall.} = i2s_out.actualRate(rate)

proc audioStep(): StepResult =
  # Yield between frames even when refilling the DAC. A three-frame burst
  # can hold the controls and network for several frame times.
  pollErrors()
  audio.player.step()

when DiagEnabled:
  proc recordAudioSleepOvershoot(startUs, budgetUs: uint64) =
    let elapsed = nowUs() - startUs
    let overshoot = if elapsed > budgetUs: elapsed - budgetUs else: 0'u64
    let value = uint32(min(overshoot, high(uint32).uint64))
    stats.audioSleepOvershootMaxUs = max(stats.audioSleepOvershootMaxUs, value)
    if value > 15_000'u32: inc stats.audioSleepOver15ms

template armAudioWait(deadline: untyped): untyped =
  # Keep optional types behind a template. CPS infers lifted local types
  # even in branches that the compiler later removes.
  when defined(bl808m0) and defined(radioProfiler):
    if recordingProfile() and status.player.phase == phPlaying:
      beginProfileWait(deadline.uint32)
    else:
      ProfileWait()
  else:
    default(tuple[])

template finishAudioWait(wait: untyped; yielded: static bool) =
  when defined(bl808m0) and defined(radioProfiler):
    endProfileWait(wait, yielded)

proc audioTask(): CpsVoidFuture {.cps.} =
  while true:
    var next: StepResult
    timed(slAudio): next = audioStep()
    when D0DecoderEnabled:
      if next == srDecodePending:
        await decodeReady
        continue
    if next != srYield:
      let waitMs = if next == srIdle: 20'u64 else: 10'u64
      when DiagEnabled:
        let waitStart = nowUs()
      let due = readTick() + msToTicks(waitMs)
      let wait = armAudioWait(due)
      await sleepUntil(due)
      finishAudioWait(wait, false)
      when DiagEnabled:
        recordAudioSleepOvershoot(waitStart, waitMs * 1000)
    else:
      when DiagEnabled:
        let waitStart = nowUs()
      let wait = armAudioWait(readTick())
      await yieldNow()
      finishAudioWait(wait, true)
      when DiagEnabled:
        let value = uint32(min(nowUs() - waitStart, high(uint32).uint64))
        stats.audioYieldWaitMaxUs = max(stats.audioYieldWaitMaxUs, value)
        if value > 15_000'u32: inc stats.audioYieldWaitOver15ms

proc audioStart*() =
  ## Start the DAC clocking out silence at 44.1 kHz and the task that feeds
  ## it. Call once, after the heap, `timebase`, `status`, `pipe`, `prefs`,
  ## `spectrum` and `diag` are set up.
  audio = createShared(Audio)
  initDecoder(audio.decoder)
  var dec = DecoderOps(ctx: addr audio.decoder, decode: decodeFrame, takeSpectrum: spectrumOf)
  when D0DecoderEnabled:
    startDecodeWorker()
    dec.decodeUs = workerDecodeUs
  var aac = DecoderOps(ctx: audio, decode: decodeAac, takeSpectrum: aacSpectrum, reset: resetAac)
  when FullAudioWorker and D0DecoderEnabled:
    aac.decodeUs = workerDecodeUs
    let pcm = workerPcm()
  else:
    let pcm = cast[ptr UncheckedArray[int16]](addr audio.pcm[0])
  i2sOutInit(InitialSampleRate)
  initPlayer(audio.player, ringBuffer(), cast[ptr UncheckedArray[byte]](addr audio.window[0]), pcm,
             dec,
             OutputOps(readPos: dacReadPos, commit: dacCommit,
                       setSampleRate: dacSetSampleRate, actualRate: dacActualRate),
             aac,
             MaxAacFrameBytes, looksLikeAac, MaxAacSamplesPerFrame, PcmChunkFrames)
  discard audioTask()

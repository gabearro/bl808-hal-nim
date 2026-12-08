## Owns the FreeNetRadio D0 decoder and its one shared request slot.

import bl808/kernel/cps
import ./mp3_d0_job

export D0DecoderEnabled, FullAudioWorker, DecodeCodec, radioD0Mp3Image, radioD0AudioImage

# The CPS transform resolves the await even when the worker is disabled.
var decodeReady*: CpsVoidFuture

when D0DecoderEnabled:
  import bl808/[core, glb, ipc, irq, memmap, mmio]
  import ./mp3dec, ./status

  const
    WorkerImage = staticRead(if FullAudioWorker: radioD0AudioImage else: radioD0Mp3Image)
    WorkerStart = 0x3004_7073'u32  # C906 _start: csrci mstatus, 8
    WorkerTimeoutMs = if FullAudioWorker: 150'u64 else: 50'u64
  static:
    doAssert WorkerImage.len in 4 .. 256 * 1024
    doAssert WorkerImage[0..3] == "\x73\x70\x04\x30"

  var
    workerEnabled*: bool
    requestToken: uint32
    sentGeneration: uint32
    sentCodec: DecodeCodec
    lastDecodeUs: uint32
    wakeTimer: TimerId

  proc completedRequest(): bool =
    let reply = addr mp3Job().reply
    dcacheInvalidateRange(cast[uint](reply), 64)
    core.fence()
    reply.token == requestToken

  proc receive() =
    let wake = decodeReady
    if wake != nil and not wake.finished and completedRequest():
      cancelTimer(wakeTimer)
      wakeTimer = 0
      complete(wake)

  proc timeout() =
    wakeTimer = 0
    let wake = decodeReady
    if wake != nil and not wake.finished:
      complete(wake)

  proc responseIrq() {.cdecl.} =
    if (ipcReadSignals(ipcD0) and (1'u32 shl DecodeSignal.uint32)) != 0:
      ipcClearSignal(ipcD0, DecodeSignal)
      postFromIsr(receive)

  proc startDecodeWorker*() =
    mmPowerOn()
    holdD0Reset()
    let image = WorkerImage
    copyMem(cast[pointer](DramBase), unsafeAddr image[0], image.len)
    dcacheCleanRange(DramBase, image.len.uint)
    fenceIo()
    if regRead(DramBase) != WorkerStart: return
    let reply = addr mp3Job().reply
    reply.token = 0
    dcacheCleanRange(cast[uint](reply), 64)
    fenceIo()
    ipcInit()
    registerTrapHandler(IrqM0Ipc, responseIrq)
    irqEnable(IrqM0Ipc)
    irqSetLevel(IrqM0Ipc, 1)
    csrWriteMie(csrReadMie() or (1'u shl 11))
    releaseD0(forceLoad = false)
    workerEnabled = true

  proc submit(input: openArray[byte]; codec: DecodeCodec) =
    doAssert input.len in 1 .. DecodeInputMax
    inc requestToken
    if requestToken == 0: inc requestToken
    sentGeneration = status.player.generation
    sentCodec = codec
    let request = addr mp3Job().request
    request.token = requestToken
    request.generation = sentGeneration
    request.inputBytes = input.len.uint32
    when FullAudioWorker:
      request.codec = codec.ord.uint32
    copyMem(addr request.input[0], unsafeAddr input[0], input.len)
    dcacheCleanRange(cast[uint](request), (64 + input.len).uint)
    fenceIo()
    decodeReady = newLocalCpsVoidFuture()
    wakeTimer = addTimerMs(WorkerTimeoutMs, timeout)
    ipcSendSignal(ipcD0, DecodeSignal)

  proc stopWorker() =
    holdD0Reset()
    workerEnabled = false

  when FullAudioWorker:
    proc workerPcm*(): ptr UncheckedArray[int16] =
      ## The player consumes this buffer completely before it submits again.
      cast[ptr UncheckedArray[int16]](addr mp3Job().reply.pcm[0])

  proc decodeOnD0*(input: openArray[byte]; pcm: var openArray[int16];
                   info: var FrameInfo; codec: DecodeCodec):
                   tuple[consumed: int, status: DecodeStatus] =
    lastDecodeUs = 0
    if decodeReady != nil:
      if not decodeReady.finished:
        return (0, dsPending)
      decodeReady = nil
      if not completedRequest():
        stopWorker()
        return (0, dsNoFrame)
      if sentGeneration == status.player.generation and sentCodec == codec:
        let job = mp3Job()
        let reply = addr job.reply
        let maxSamples = if codec == dcMp3: 1152'u32 else: 2048'u32
        if reply.consumed > min(job.request.inputBytes, input.len.uint32) or
            reply.status >= dsPending.ord.uint32 or reply.samples > maxSamples or
            reply.channels > 2 or reply.samples * reply.channels > pcm.len.uint32:
          stopWorker()
          return (0, dsNoFrame)
        let supportedRate = if codec == dcMp3: reply.rate in 8000'u32 .. 48000'u32
                            else: reply.rate in 7350'u32 .. 192000'u32
        if reply.status == dsDecoded.ord.uint32 and (reply.channels == 0 or not supportedRate):
          stopWorker()
          return (0, dsNoFrame)
        info = FrameInfo(samplesProduced: reply.samples.int, channels: reply.channels.int,
          sampleRate: reply.rate.int, bitrateKbps: reply.bitrate.int, layer: reply.layer.int)
        let samples = info.samplesProduced * info.channels
        dcacheInvalidateRange(cast[uint](addr reply.spectrum[0]),
                              (sizeof(reply.spectrum) + samples * sizeof(int16)).uint)
        core.fence()
        if samples > 0:
          when FullAudioWorker:
            if cast[pointer](addr pcm[0]) != cast[pointer](addr reply.pcm[0]):
              copyMem(addr pcm[0], addr reply.pcm[0], samples * sizeof(int16))
          else:
            copyMem(addr pcm[0], addr reply.pcm[0], samples * sizeof(int16))
        lastDecodeUs = reply.decodeUs
        return (reply.consumed.int, DecodeStatus(reply.status))
    submit(input, codec)
    (0, dsPending)

  proc workerSpectrum*(energy: var array[SpectrumBands, float32]): uint32 =
    let reply = addr mp3Job().reply
    energy = reply.spectrum
    reply.spectrumCount

  proc workerDecodeUs*(): uint32 =
    lastDecodeUs

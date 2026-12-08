## One decoder request at a time. M0 owns the input until it signals D0.
## D0 owns the slot until it sends the reply.

import bl808/ipc
import ./mp3dec

const
  radioD0Mp3Image* {.strdefine.} = ""
  radioD0AudioImage* {.strdefine.} = ""
  D0DecoderEnabled* = radioD0Mp3Image.len != 0 or radioD0AudioImage.len != 0
  FullAudioWorker* = defined(radioD0AudioWorker) or radioD0AudioImage.len != 0
  # Immediately above the FreeNetRadio linker profile's PSRAM heap.
  Mp3JobAddress* = 0x5022_0000'u
  Mp3JobWindow* = 4 * 1024
  Mp3Signal = 12.IpcSignal

when FullAudioWorker:
  from ./aacdec import MaxAacFrameBytes, MaxAacSamplesPerFrame
  const
    DecodeInputMax* = MaxAacFrameBytes
    DecodeInputStorage = (DecodeInputMax + 63) and not 63
    DecodePcmSamples = MaxAacSamplesPerFrame
    # A legacy MP3 image cannot claim requests with the wider buffer layout.
    DecodeSignal* = 13.IpcSignal
else:
  const
    DecodeInputMax* = Mp3JobWindow
    DecodeInputStorage = Mp3JobWindow
    DecodePcmSamples = MaxSamplesPerFrame
    DecodeSignal* = Mp3Signal

type
  DecodeCodec* = enum
    dcMp3, dcAac

  Mp3Request* = object
    token*, generation*, inputBytes*: uint32
    when FullAudioWorker:
      codec*: uint32
      reserved: array[48, byte]
    else:
      reserved: array[52, byte]
    input*: array[DecodeInputStorage, byte]

  Mp3Reply* = object
    token*, consumed*, status*: uint32
    samples*, channels*, rate*, bitrate*, layer*: uint32
    decodeUs*, spectrumCount*: uint32
    reserved: array[24, byte]  # Completion metadata fits one cache line.
    spectrum*: array[SpectrumBands, float32]
    pcm*: array[DecodePcmSamples, int16]

  Mp3Job* = object
    request*: Mp3Request
    reply*: Mp3Reply

static:
  doAssert radioD0Mp3Image.len == 0 or radioD0AudioImage.len == 0
  doAssert offsetof(Mp3Request, input) == 64
  doAssert offsetof(Mp3Reply, spectrum) == 64
  doAssert offsetof(Mp3Job, reply) mod 64 == 0
  when not FullAudioWorker:
    doAssert sizeof(Mp3Request) == 4160 and sizeof(Mp3Reply) == 4832

proc mp3Job*(): ptr Mp3Job {.inline.} =
  cast[ptr Mp3Job](Mp3JobAddress)

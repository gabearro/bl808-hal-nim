## Active-low NEC receiver on `board.IrPin`. The BL808 captures complete
## frames in hardware on GPIO9–23. Its frame-end IRQ queues the result for
## the controls, which run in task context.
## Other pins use a GPIO interrupt to timestamp each edge for the NEC decoder.

import std/volatile
import bl808/irq
import bl808/kernel/clock
import ./board, ./diag, ./ir_nec

const HardwareCapture = IrPin in 9..23

type PressHandler = proc(press: Press) {.nimcall.}

var
  decoder: NecDecoder
  onPress: PressHandler

proc irPoll*()

when HardwareCapture:
  import bl808/ir
  from bl808/kernel/sched import tryPostFromIsr

  const FrameQueueLen = 4

  type Capture = object
    word, bitCount: uint32
    tick: uint64

  var
    frames: array[FrameQueueLen, Capture]
    head, tail: uint32
    dropped, reportedDrops: uint32

  proc irFrameIsr() {.cdecl.} =
    var frame: Capture
    if not irRxPollFrame(frame.word, frame.bitCount): return
    let h = head
    let t = volatileLoad(addr tail)
    if h - t == FrameQueueLen:
      volatileStore(addr dropped, dropped + 1)
      return
    frame.tick = readTick()
    volatileStore(addr frames[h mod FrameQueueLen], frame)
    volatileStore(addr head, h + 1)
    if h == t:
      # The controls tick also drains the ring if the scheduler queue is full.
      discard tryPostFromIsr(irPoll)
else:
  import bl808/gpio

  const
    QueueLen = 128   # Interrupt -> task. Holds nearly two full frames.
    LowFlag = 0x8000_0000'u32

  var
    periods: array[QueueLen, uint32]
    head: uint32    # written by the interrupt
    tail: uint32    # written by the task
    lastEdgeUs: uint32

  proc irIsr() {.cdecl.} =
    if not gpioInterruptActive(IrPin.uint32): return
    gpioClearInterrupt(IrPin.uint32)
    let now = uint32(ticksToUs(readTick()) and 0xFFFF_FFFF'u64)
    let then = lastEdgeUs
    lastEdgeUs = now
    # The pin level now is the opposite of the period that just ended.
    let highNow = gpioRead(IrPin.uint32)
    let h = head
    if h - volatileLoad(addr tail) < QueueLen:
      let us = min(now - then, LowFlag - 1)
      periods[h mod QueueLen] = us or (if highNow: LowFlag else: 0)
      volatileStore(addr head, h + 1)

proc irInit*(handler: PressHandler) =
  when HardwareCapture: irqDisable(IrqM0IrRx)
  onPress = handler
  decoder = NecDecoder()
  head = 0
  tail = 0
  when HardwareCapture:
    dropped = 0
    reportedDrops = 0
    registerTrapHandler(IrqM0IrRx, irFrameIsr)
    irqClearPending(IrqM0IrRx)
    irqSetLevel(IrqM0IrRx, 1)
    irRxStartNec(IrPin.uint32, BoardXclkHz, interruptOnFrame = true)
    irqEnable(IrqM0IrRx)
  else:
    lastEdgeUs = uint32(ticksToUs(readTick()) and 0xFFFF_FFFF'u64)
    gpioInitInput(IrPin.uint32, pullUp)
    gpioDisableInterrupt(IrPin.uint32)
    registerTrapHandler(IrqM0GpioInt0, irIsr)
    gpioSetInterrupt(IrPin.uint32, intBothEdges)
    gpioClearInterrupt(IrPin.uint32)
    irqClearPending(IrqM0GpioInt0)
    irqSetLevel(IrqM0GpioInt0, 1)
    irqEnable(IrqM0GpioInt0)

proc report(event: NecEvent; press: Press) =
  case event
  of neNone: discard
  of neError: inc stats.irErrors
  of nePress:
    if not press.repeat:
      inc stats.irFrames
      stats.irLastCode = (press.address.uint32 shl 8) or press.command.uint32
    onPress(press)

proc irPoll*() =
  var press: Press
  when HardwareCapture:
    # Read the producer position once to bound the work in this scheduler turn.
    let until = volatileLoad(addr head)
    if tail == until: return
    while tail != until:
      let frame = volatileLoad(addr frames[tail mod FrameQueueLen])
      volatileStore(addr tail, tail + 1)
      let event = decoder.feedFrame(frame.word, frame.bitCount, press, ticksToMs(frame.tick))
      report(event, press)
    let lost = volatileLoad(addr dropped)
    if lost != reportedDrops:
      stats.irErrors += lost - reportedDrops
      reportedDrops = lost
  else:
    while tail != volatileLoad(addr head):
      let p = periods[tail mod QueueLen]
      volatileStore(addr tail, tail + 1)
      let event = decoder.feed(p and not LowFlag, (p and LowFlag) != 0, press)
      report(event, press)

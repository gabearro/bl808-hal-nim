## Active-low NEC receiver on `board.IrPin`. The BL808 captures complete
## frames in hardware on GPIO9–23, even while flash operations mask IRQs.
## Other pins use a GPIO interrupt to timestamp each edge for the NEC decoder.

import ./board, ./diag, ./ir_nec

const HardwareCapture = IrPin in 9..23

var decoder: NecDecoder

when HardwareCapture:
  import bl808/ir
else:
  import std/volatile
  import bl808/[gpio, irq]
  import bl808/kernel/clock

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

proc irInit*() =
  decoder = NecDecoder()
  when HardwareCapture:
    irRxStartNec(IrPin.uint32, BoardXclkHz)
  else:
    head = 0
    tail = 0
    lastEdgeUs = uint32(ticksToUs(readTick()) and 0xFFFF_FFFF'u64)
    gpioInitInput(IrPin.uint32, pullUp)
    gpioDisableInterrupt(IrPin.uint32)
    registerTrapHandler(IrqM0GpioInt0, irIsr)
    gpioSetInterrupt(IrPin.uint32, intBothEdges)
    gpioClearInterrupt(IrPin.uint32)
    irqClearPending(IrqM0GpioInt0)
    irqSetLevel(IrqM0GpioInt0, 1)
    irqEnable(IrqM0GpioInt0)

proc report(event: NecEvent; press: Press; onPress: proc(press: Press) {.nimcall.}) =
  case event
  of neNone: discard
  of neError: inc stats.irErrors
  of nePress:
    if not press.repeat:
      inc stats.irFrames
      stats.irLastCode = (press.address.uint32 shl 8) or press.command.uint32
    onPress(press)

proc irPoll*(onPress: proc(press: Press) {.nimcall.}) =
  var press: Press
  when HardwareCapture:
    var bits, count: uint32
    if irRxPollFrame(bits, count):
      let event = decoder.feedFrame(bits, count, press)
      report(event, press, onPress)
  else:
    while tail != volatileLoad(addr head):
      let p = periods[tail mod QueueLen]
      volatileStore(addr tail, tail + 1)
      let event = decoder.feed(p and not LowFlag, (p and LowFlag) != 0, press)
      report(event, press, onPress)

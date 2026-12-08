## BL808 IR (Infrared) TX/RX driver.
##
## IR at 0x2000A600 — supports NEC, RC5, and custom IR protocols.
## Uses pulse-width modulation for TX and pulse-timing capture for RX.

import core, dma, dmablock, dmafifo, glb, gpio, mmio, memmap

# =============================================================================
# IR register offsets
# =============================================================================
const
  # TX registers (from SDK ir_reg.h, BL808 path)
  IrTxCfg*          = IrBase + 0x00'u   # IR TX configuration
  IrTxIntSts*       = IrBase + 0x04'u   # IR TX interrupt status
  IrTxPulseWidth*   = IrBase + 0x10'u   # TX pulse width unit & modulation
  IrTxPw0*          = IrBase + 0x14'u   # Logic 0/1 pulse widths (8-bit fields)
  IrTxPw1*          = IrBase + 0x18'u   # Head/tail pulse widths (8-bit fields)

  # RX registers
  IrRxCfg*          = IrBase + 0x40'u   # IR RX configuration
  IrRxIntSts*       = IrBase + 0x44'u   # IR RX interrupt status
  IrRxPwCfg*        = IrBase + 0x48'u   # RX pulse width config (data/end threshold)
  IrRxDataCount*    = IrBase + 0x50'u   # RX data bit count
  IrRxDataWord0*    = IrBase + 0x54'u   # RX data word 0
  IrRxDataWord1*    = IrBase + 0x58'u   # RX data word 1

  # FIFO registers (BL808 uses FIFO for TX data, not direct data registers)
  IrFifoCfg0*       = IrBase + 0x80'u   # FIFO config: DMA enable, FIFO clear
  IrFifoCfg1*       = IrBase + 0x84'u   # FIFO counts and thresholds
  IrFifoWdata*      = IrBase + 0x88'u   # TX FIFO write data
  IrFifoRdata*      = IrBase + 0x8C'u   # RX FIFO read data

# =============================================================================
# IR TX configuration fields
# =============================================================================
const
  IrTxEn*           = 0       # TX enable
  IrTxModeShift*    = 2       # TX mode [3:2]: 0=NEC, 1=RC5
  IrTxModeMask*     = 0x03'u32 shl 2
  IrTxDataLenShift* = 4       # TX data length [10:4]
  IrTxDataLenMask*  = 0x7F'u32 shl 4
  IrTxHeadEn*       = 12      # Enable header pulse
  IrTxHeadOff*      = 13      # Disable header pulse
  IrTxLogic0HShift* = 16      # Logic 0 high width [19:16]
  IrTxLogic0HMask*  = 0x0F'u32 shl 16
  IrTxLogic0LShift* = 20      # Logic 0 low width [23:20]
  IrTxLogic0LMask*  = 0x0F'u32 shl 20
  IrTxLogic1HShift* = 24      # Logic 1 high width [27:24]
  IrTxLogic1HMask*  = 0x0F'u32 shl 24
  IrTxLogic1LShift* = 28      # Logic 1 low width [31:28]
  IrTxLogic1LMask*  = 0x0F'u32 shl 28

# =============================================================================
# IR RX configuration fields
# =============================================================================
const
  IrRxEn*           = 0       # RX enable
  IrRxInvert        = 1       # Active-low demodulator input
  IrRxModeShift*    = 2       # RX mode [3:2]
  IrRxModeMask*     = 0x03'u32 shl 2
  IrRxDeglitchEn*   = 4       # Deglitch enable
  IrRxDeglitchCntShift* = 8   # Deglitch count [11:8]
  IrRxDeglitchCntMask*  = 0x0F'u32 shl 8
  IrRxEndInt*       = 0       # RX end interrupt status
  IrRxEndMask*      = 8       # RX end interrupt mask
  IrRxEndClr*       = 16      # RX end interrupt clear
  IrRxEndEn*        = 24      # RX end interrupt enable

# =============================================================================
# Types
# =============================================================================
type
  IrMode* = enum
    irNec  = 0   # NEC protocol (38 kHz carrier)
    irRc5  = 1   # RC5 protocol (36 kHz carrier)

  IrError* = enum
    irOk
    irTimeout
    irOverflow

# =============================================================================
# IR TX
# =============================================================================
proc irTxInit*(mode: IrMode = irNec) =
  ## Initialize IR transmitter.
  regClear(IrTxCfg, 1'u32 shl IrTxEn)
  regModify(IrTxCfg, IrTxModeMask, mode.uint32 shl IrTxModeShift)
  # Default NEC timing: 38 kHz carrier
  # PulseWidth: mod_ph0[23:16]=13, mod_ph1[31:24]=13 for ~38kHz, pw_unit[11:0]=1
  regWrite(IrTxPulseWidth, (13'u32 shl 16) or (13'u32 shl 24) or 1)
  # Pulse widths for NEC: logic0=560us H + 560us L, logic1=560us H + 1690us L
  regWrite(IrTxPw0, (9'u32) or (9'u32 shl 8) or (9'u32 shl 16) or (27'u32 shl 24))
  # Head: 9ms + 4.5ms, Tail: 560us
  regWrite(IrTxPw1, (144'u32) or (72'u32 shl 8) or (9'u32 shl 16))
  # Clear TX FIFO
  regSet(IrFifoCfg0, 1'u32 shl 2)

const IrDmaTx* = DmaFifoEndpoint(
  controller: (if defined(bl808lp): dma1 else: dma0),
  request: dmaPeriphIrTx.uint32, address: IrFifoWdata,
  enableRegister: IrFifoCfg0, enableMask: 1, width: width32,
  direction: dmaFifoWrite)

proc irTxSend*(data: uint32; bits: uint32 = 32): IrError {.discardable.} =
  ## Send one word from RAM through DMA and wait for the IR transmitter.
  if bits == 0 or bits > 32 or (regRead(IrTxCfg) and (1'u32 shl IrTxEn)) != 0:
    return irOverflow
  var word = data
  var transfer: DmaFifoTransfer
  if not transfer.prepare(IrDmaTx, addr word, sizeof(word)): return irOverflow
  regSet(IrFifoCfg0, 1'u32 shl 2)
  regSet(IrTxIntSts, 1'u32 shl 16)
  regModify(IrTxCfg, IrTxDataLenMask, (bits - 1) shl IrTxDataLenShift)
  if not transfer.start():
    transfer.release()
    return irOverflow
  regSet(IrTxCfg, (1'u32 shl IrTxEn) or (1'u32 shl IrTxHeadEn))
  result = irTimeout
  for _ in 0 ..< 12_000:
    let state = transfer.status()
    if state in {dmaBlockIdle, dmaBlockError}:
      result = irOverflow
      break
    if state == dmaBlockDone and (regRead(IrTxIntSts) and 1) != 0:
      result = irOk
      break
    delayUs(10)
  regClear(IrTxCfg, 1'u32 shl IrTxEn)
  transfer.release(result == irOk)
  regSet(IrTxIntSts, 1'u32 shl 16)

proc irTxSendNec*(address: uint8; command: uint8): IrError {.discardable.} =
  ## Send a standard NEC IR command (address + command with complements).
  let necData = address.uint32 or
                ((not address).uint32 shl 8) or
                (command.uint32 shl 16) or
                ((not command).uint32 shl 24)
  irTxSend(necData, 32)

# =============================================================================
# IR RX
# =============================================================================
proc irRxInit*(mode: IrMode = irNec) =
  ## Initialize IR receiver.
  regClear(IrRxCfg, 1'u32 shl IrRxEn)
  regModify(IrRxCfg, IrRxModeMask, mode.uint32 shl IrRxModeShift)
  # Enable deglitch
  regSet(IrRxCfg, (1'u32 shl IrRxDeglitchEn) or (3'u32 shl IrRxDeglitchCntShift))

proc irRxEnable*() =
  regSet(IrRxCfg, 1'u32 shl IrRxEn)

proc irRxDisable*() =
  regClear(IrRxCfg, 1'u32 shl IrRxEn)

proc irRxRead*(timeout: uint32 = 1_000_000): (uint32, IrError) =
  ## Read received IR data word 0. Returns (data, error).
  var countdown = timeout
  while (regRead(IrRxIntSts) and 1) == 0:
    countdown.dec
    if countdown == 0: return (0'u32, irTimeout)
  let data = regRead(IrRxDataWord0)
  regSet(IrRxIntSts, 1'u32 shl IrRxEndClr)  # Clear end interrupt
  (data, irOk)

proc irRxGetBitCount*(): uint32 =
  ## Get the number of bits received.
  regRead(IrRxDataCount) and 0x7F

proc irRxFifoCount*(): uint32 =
  (regRead(IrFifoCfg1) shr 8) and 0x7F

proc irRxFifoRead*(): uint32 =
  regRead(IrFifoRdata)

proc irRxStartNec*(pin: range[9'u32..23'u32]; xclkHz: uint32;
                   interruptOnFrame = false; sampleHz = 2_000_000'u32;
                   deglitchCycles: range[0..15] = 3) =
  ## Receive from an active-low NEC demodulator. The input filter counts
  ## receiver clock cycles, so a slower sample clock rejects longer glitches.
  const
    ClockCfg = GlbBase + 0x140'u
    PinCfg = GlbBase + 0x144'u
    ClockEnable = 1'u32 shl 23
    ClockDividerShift = 16
    ClockDividerMask = 0x3f'u32 shl ClockDividerShift
    PinSelectShift = 8
    PinSelectMask = 0x0f'u32 shl PinSelectShift
  doAssert sampleHz > 0 and xclkHz mod sampleHz == 0 and
    xclkHz div sampleHz in 1'u32..64'u32
  let divisor = xclkHz div sampleHz
  let endTicks = sampleHz.uint64 * 9 div 2000    # 4.5 ms of idle
  let dataTicks = sampleHz.uint64 * 17 div 10_000 # 1.7 ms per bit period
  doAssert dataTicks > 0 and endTicks <= uint16.high.uint64 + 1
  enablePeriphClock(periphIr)
  irRxDisable()
  regClear(ClockCfg, ClockEnable)
  regModify(ClockCfg, ClockDividerMask, (divisor - 1) shl ClockDividerShift)
  regSet(ClockCfg, ClockEnable)
  gpioInitInput(pin.uint32, pullUp)
  gpioDisableInterrupt(pin.uint32)
  regModify(PinCfg, PinSelectMask, (pin.uint32 - 8) shl PinSelectShift)
  irRxInit(irNec)
  let invert = 1'u32 shl IrRxInvert
  regModify(IrRxCfg, IrRxDeglitchCntMask or invert,
    (deglitchCycles.uint32 shl IrRxDeglitchCntShift) or invert)
  regWrite(IrRxPwCfg, ((endTicks.uint32 - 1) shl 16) or (dataTicks.uint32 - 1))
  let endMask = 1'u32 shl IrRxEndMask
  regModify(IrRxIntSts, endMask, (1'u32 shl IrRxEndEn) or
    (1'u32 shl IrRxEndClr) or (if interruptOnFrame: 0'u32 else: endMask))
  irRxEnable()

proc irRxRearm*(settle: proc() {.nimcall.} = nil) =
  ## Discard the current receive state and start a fresh capture. The optional
  ## delay lets a slower receiver clock observe the disable before restarting.
  irRxDisable()
  regSet(IrRxIntSts, 1'u32 shl IrRxEndClr)
  if settle != nil: settle()
  irRxEnable()

proc irRxPollFrame*(data, bitCount: var uint32; settle: proc() {.nimcall.} = nil): bool =
  ## Pick up one completed hardware frame and rearm the receiver.
  if (regRead(IrRxIntSts) and (1'u32 shl IrRxEndInt)) == 0: return false
  bitCount = irRxGetBitCount()
  data = regRead(IrRxDataWord0)
  irRxRearm(settle)
  true

type
  RegisterAccess = enum
    registerRmw, registerStore, registerRead
  RegisterStep = object
    access: RegisterAccess
    bank, offset: int
    keep, value: uint32

func encodeRegisterField(keep, bits: uint32): tuple[valid: bool; field, value: uint16] =
  let clear = not keep
  let shiftedBits = clear or bits
  var shift = 0
  if shiftedBits != 0:
    while (shiftedBits shr shift and 1'u32) == 0:
      inc shift
  var width = 0
  var mask = clear shr shift
  while (mask and 1'u32) != 0:
    inc width
    mask = mask shr 1
  let value = bits shr shift
  if mask == 0 and (clear == 0 or (bits and keep) == 0) and value <= high(uint16).uint32:
    result = (true, (shift or (width shl 5)).uint16, value.uint16)

template registerRmwStep(bankId, offsetBytes: int;
    keepMask, bits: uint32): RegisterStep =
  RegisterStep(access: registerRmw, bank: bankId, offset: offsetBytes,
               keep: keepMask, value: bits)

template registerRmwStep(bankId: int; layout: typedesc; field: untyped;
    keepMask, bits: uint32): RegisterStep =
  registerRmwStep(bankId, offsetof(layout, field), keepMask, bits)

template registerStoreStep(bankId, offsetBytes: int;
    bits: uint32): RegisterStep =
  RegisterStep(access: registerStore, bank: bankId, offset: offsetBytes,
               value: bits)

template registerStoreStep(bankId: int; layout: typedesc; field: untyped;
    bits: uint32): RegisterStep =
  registerStoreStep(bankId, offsetof(layout, field), bits)

template registerReadStep(bankId: int; layout: typedesc; field: untyped): RegisterStep =
  RegisterStep(access: registerRead, bank: bankId, offset: offsetof(layout, field))

func encodeRegisterProgram(steps: openArray[RegisterStep]): seq[uint16] =
  ## The header packs the word offset, bank and access kind. Contiguous
  ## fields pack a small value alongside the shift and width, or use a
  ## second halfword for a larger value. Sparse masks use four operands.
  for step in steps:
    doAssert step.bank in 0 .. 3
    doAssert step.offset in 0 .. 0x3FFC and step.offset mod 4 == 0
    let reg = (step.offset shr 2).uint16 or (step.bank.uint16 shl 12)
    case step.access
    of registerRmw:
      var encoded = encodeRegisterField(step.keep, step.value)
      if not encoded.valid:
        # The OR already forces these bits, regardless of the old word.
        encoded = encodeRegisterField(step.keep and not step.value, step.value)
      if encoded.valid:
        if encoded.value < 16:
          result.add([reg, encoded.field or (encoded.value shl 11)])
        else:
          result.add([reg, encoded.field or 0x8000'u16, encoded.value])
      else:
        result.add([reg or 0x4000'u16, (step.keep and 0xFFFF'u32).uint16,
                    (step.keep shr 16).uint16, (step.value and 0xFFFF'u32).uint16,
                    (step.value shr 16).uint16])
    of registerStore:
      result.add([reg or 0x8000'u16, (step.value and 0xFFFF'u32).uint16,
                  (step.value shr 16).uint16])
    of registerRead:
      result.add(reg or 0xC000'u16)

proc runRegisterProgram(banks: openArray[uint]; code: openArray[uint16]) {.noinline.} =
  var pos = 0
  template operand(at: int): uint32 =
    code[at].uint32 or (code[at + 1].uint32 shl 16)
  while pos < code.len:
    let header = code[pos]
    inc pos
    let address = banks[(header shr 12) and 3] + ((header and 0x0FFF'u16).uint shl 2)
    let reg = cast[ptr uint32](address)
    case header shr 14
    of 0:
      let field = code[pos]
      inc pos
      var value = field shr 11
      if (field and 0x8000'u16) != 0:
        value = code[pos]
        inc pos
      let shift = field.uint32 and 31'u32
      let width = (field.uint32 shr 5) and 63'u32
      let lowMask = if width == 32: high(uint32) else: (1'u32 shl width) - 1
      updateReg32(reg, not (lowMask shl shift), value.uint32 shl shift)
    of 1:
      updateReg32(reg, operand(pos), operand(pos + 2))
      pos += 4
    of 2:
      volatileStore(reg, operand(pos))
      pos += 2
    else:
      discard volatileLoad(reg)

template applyRegisterProgram(banks, steps: untyped) =
  block:
    const encoded = encodeRegisterProgram(steps)
    # Materialize only the words in flash. A const seq also carries metadata.
    const code = block:
      var words: array[encoded.len, uint16]
      for index, word in encoded:
        words[index] = word
      words
    runRegisterProgram(banks, code)

template rfRmwStep(field: untyped; keepMask, bits: uint32): RegisterStep =
  registerRmwStep(0, RfRegBlock, field, keepMask, bits)

template rfStoreStep(field: untyped; bits: uint32): RegisterStep =
  registerStoreStep(0, RfRegBlock, field, bits)

template applyRfRegisterProgram(steps: untyped) =
  applyRegisterProgram([cast[uint](rfRegs())], steps)

const AgcModemWindowOffset = 0xC000

template agcBbaField(reg: untyped; keep, bits: uint32): RegisterStep =
  registerRmwStep(0, BbaAgcBlock, reg, keep, bits)

template agcModemField(reg: untyped; keep, bits: uint32): RegisterStep =
  registerRmwStep(1, offsetof(WifiModemBlock, reg) - AgcModemWindowOffset, keep, bits)

template applyAgcFields(steps: untyped) =
  applyRegisterProgram([cast[uint](bbaAgcRegs()),
    cast[uint](wifiModemRegs()) + AgcModemWindowOffset.uint], steps)

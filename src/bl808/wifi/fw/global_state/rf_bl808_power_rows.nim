const RfPowerFieldWidths = [2, 2, 3, 5, 2, 3, 1, 4, 9]

func packRfPowerRows[N: static int](rows: array[N, RfPriTxPowerTableRow]):
    array[N, uint32] =
  for index, row in rows:
    var shift = 0
    for field, width in RfPowerFieldWidths:
      let signed = field >= 7
      let limit = 1 shl (width - ord(signed))
      doAssert row[field].int < limit
      doAssert row[field].int >= (if signed: -limit else: 0)
      let bits = cast[uint32](row[field].int32) and ((1'u32 shl width) - 1)
      result[index] = result[index] or (bits shl shift)
      shift += width

const
  PackedWlanPowerRows = packRfPowerRows(RfPriTxPowerTableDefault)
  PackedBzPowerRows = packRfPowerRows(RfPriBzTxPowerTableDefault)

func rfPowerRowField(word: uint32; field: static int): int16 {.inline.} =
  const shift = block:
    var offset = 0
    for slot in 0 ..< field:
      offset += RfPowerFieldWidths[slot]
    offset
  const width = RfPowerFieldWidths[field]
  when field < 7:
    int16((word shr shift) and ((1'u32 shl width) - 1))
  else:
    int16(ashr(cast[int32](word shl (32 - shift - width)), 32 - width))

proc decodeRfPowerRow(word: uint32): RfPriTxPowerTableRow {.noinline.} =
  result = [rfPowerRowField(word, 0), rfPowerRowField(word, 1),
    rfPowerRowField(word, 2), rfPowerRowField(word, 3), rfPowerRowField(word, 4),
    rfPowerRowField(word, 5), rfPowerRowField(word, 6), rfPowerRowField(word, 7),
    rfPowerRowField(word, 8)]

static:
  for index, row in RfPriTxPowerTableDefault:
    doAssert decodeRfPowerRow(PackedWlanPowerRows[index]) == row
  for index, row in RfPriBzTxPowerTableDefault:
    doAssert decodeRfPowerRow(PackedBzPowerRows[index]) == row

template rfPriDefaultWlanPowerField(row: int; field: static int): int16 =
  rfPowerRowField(PackedWlanPowerRows[row], field)

template rfPriDefaultWlanPowerRow(row: int): RfPriTxPowerTableRow =
  decodeRfPowerRow(PackedWlanPowerRows[row])

template rfPriDefaultBzPowerRow(row: int): RfPriTxPowerTableRow =
  decodeRfPowerRow(PackedBzPowerRows[row])

from std/bitops import countSetBits

type RfChannelRow = object
  first, step, extraSteps: uint32

func encodeRfChannelRows[T: uint16 | uint32](
    words: array[6, array[RfLoChannelCount, T]]): array[6, RfChannelRow] =
  static: doAssert RfLoChannelCount in 2 .. 32
  for slot, values in words:
    var step = high(uint32)
    for i in 1 ..< values.len:
      doAssert values[i] >= values[i - 1]
      step = min(step, values[i].uint32 - values[i - 1].uint32)
    var extraSteps: uint32
    for i in 1 ..< values.len:
      let extra = values[i].uint32 - values[i - 1].uint32 - step
      doAssert extra <= 1
      extraSteps = extraSteps or (extra shl (i - 1))
    result[slot] = RfChannelRow(first: values[0].uint32,
                               step: step, extraSteps: extraSteps)

const
  RfChannelDivRows = encodeRfChannelRows(RfChannelDivTables)
  RfChannelCntRows = encodeRfChannelRows(RfChannelCntTables)

proc rfChannelRowValue(row: ptr RfChannelRow; channel: int): uint32 {.noinline.} =
  # Each successive entry adds step and optionally one more.
  let precedingSteps = (1'u32 shl channel) - 1
  row.first + channel.uint32 * row.step +
    countSetBits(row.extraSteps and precedingSteps).uint32

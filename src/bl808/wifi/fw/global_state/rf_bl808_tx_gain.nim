## Native BL808 rf_pri.o gain rows and rf_pri_gain_table_WR2REG.
## Uses the containing RF module's rfTxPowerCompTableRegs and volatile MMIO.

type Bl808TxGainRow = array[7, int16]

# Calibration can run before NimMain. The firmware reads these vendor
# defaults through the flash-resident tables derived below.
const
  bl808TxGainRows: array[17, Bl808TxGainRow] = [
    [0'i16, 0, 0, 0, 0, 0, 0],
    [0'i16, 0, 0, 0, 0, 0, 0],
    [0'i16, 0, 0, 0, 0, 0, 0],
    [0'i16, 0, 0, 0, 0, 0, 0],
    [0'i16, 1, 7, 26, 0, -8, 200],
    [0'i16, 1, 7, 22, 0, -8, 190],
    [0'i16, 1, 7, 17, 0, -4, 180],
    [0'i16, 1, 7, 17, 0, -8, 170],
    [0'i16, 1, 7, 12, 0, -2, 160],
    [0'i16, 1, 7, 12, 0, -6, 150],
    [0'i16, 1, 7,  9, 0, -2, 140],
    [0'i16, 1, 7,  9, 0, -6, 130],
    [0'i16, 1, 7,  7, 0, -2, 120],
    [0'i16, 1, 7,  7, 0, -6, 110],
    [0'i16, 1, 6,  7, 0, -6, 100],
    [0'i16, 0, 0, 0, 0, 0, 0],
    [0'i16, 0, 0, 0, 0, 0, 0]]
  bl808TxGainIndices: array[8, int16] = [4'i16, 5, 6, 7, 8, 9, 10, 14]

func bl808TxGainRow(slot: int): Bl808TxGainRow =
  bl808TxGainRows[bl808TxGainIndices[slot].int]

const
  Bl808TxGainSelected = block:
    var rows: array[8, Bl808TxGainRow]
    for slot in 0 ..< rows.len:
      rows[slot] = bl808TxGainRow(slot)
    rows
  Bl808TxcalGains = block:
    var gains: array[8, tuple[mixer, tone: int16]]
    for slot, row in Bl808TxGainSelected:
      gains[slot] = (row[0], row[3])
    gains
  Bl808TxGainTenths = block:
    var gains: array[8, int16]
    for slot, row in Bl808TxGainSelected:
      gains[slot] = row[6]
    gains

proc bl808TxGainDb(slot: int): int32 =
  Bl808TxGainTenths[slot].int32 div 10

func bl808TxGainRegisterBits(rows: array[8, Bl808TxGainRow]): array[10, uint32] =
  for header in 0 ..< 2:
    var word = 0'u32
    for field in countdown(3, 0):
      let shift = 6 * field
      let gain = rows[4 * header + field][6].int32 div 10
      word = (word and not (0x3F'u32 shl shift)) or (cast[uint32](gain) shl shift)
    result[header] = word

  for slot, row in rows:
    var word = 0'u32
    # Vendor LH sign-extends before shifting. Keep the original packing order
    # because each field can affect bits outside its own mask.
    template put(column, shift: int; mask: uint32) =
      word = (word and not (mask shl shift)) or
             (cast[uint32](row[column].int32) shl shift)
    put(5, 11, 0x7F'u32)
    put(3, 21, 0x1F'u32)
    put(2, 18, 0x07'u32)
    put(1, 28, 0x03'u32)
    put(0, 26, 0x03'u32)
    result[2 + slot] = word

const Bl808TxGainBits = bl808TxGainRegisterBits(Bl808TxGainSelected)

proc programBl808TxGainTable() =
  let table = rfTxPowerCompTableRegs()
  for header in countdown(1, 0):
    updateReg32(addr table.txPowerCompWords700[header], 0xFF000000'u32,
                Bl808TxGainBits[header])
  for slot in countdown(7, 0):
    updateReg32(addr table.txPowerCompWords700[2 + 2 * slot], 0xC00007FF'u32,
                Bl808TxGainBits[2 + slot])

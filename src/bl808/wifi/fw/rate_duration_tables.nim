# Nanosecond duration tables from the BL808 rc.o reference archive.
const
  RcDurationCck = [10452000'u32, 10548000, 5380000, 5476000,
    2315000, 2411000, 1439000, 1535000]
  RcDurationNonHt = [1600000'u32, 1068000, 800000, 536000,
    400000, 268000, 200000, 180000]
  RcDurationHtAmpdu = [
    1477000'u32, 1329350, 711250, 640175, 328250, 295475, 164250, 147875,
    738500, 664700, 355750, 320225, 164250, 147875, 82250, 74075,
    492500, 443300, 237250, 213575, 109500, 98600, 54750, 49325,
    369250, 332375, 178000, 160250, 82250, 74075, 40000, 36050,
    246250, 221675, 118750, 106925, 54750, 49325, 27500, 24800,
    184750, 166325, 89000, 80150, 41250, 37175, 20750, 18725,
    164250, 147875, 79250, 71375, 36500, 32900, 18250, 16475,
    147750, 133025, 71250, 64175, 33000, 29750, 16500, 14900,
    123250, 110975, 59500, 53600, 27500, 24800, 13750, 12425,
    111000, 99950, 53500, 48200, 24750, 22325, 12500, 11300]

func scaleDurationTable[N: static[int]](durations: array[N, uint32];
                                        quantum: uint32): array[N, uint16] =
  for i, duration in durations:
    doAssert duration mod quantum == 0 and duration div quantum <= high(uint16).uint32
    result[i] = (duration div quantum).uint16

const
  LegacyDurationQuantum = 1000'u32
  HtDurationQuantum = 25'u32
  RcDurationCckScaled = scaleDurationTable(RcDurationCck, LegacyDurationQuantum)
  RcDurationNonHtScaled = scaleDurationTable(RcDurationNonHt, LegacyDurationQuantum)
  RcDurationHtAmpduScaled = scaleDurationTable(RcDurationHtAmpdu, HtDurationQuantum)

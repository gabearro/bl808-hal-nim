proc runBl808WlanFullCal(preserveCalibration: bool): bool {.discardable.} =
  if not preserveCalibration:
    return runRfPriFullCalibration(true)

  # TXCAL needs the newly measured LO records, but the hardware VCO
  # table is published only after the whole sequence succeeds.
  var priorLo {.noinit.}: array[RfLoChannelCount, uint16]
  for slot in 0 ..< priorLo.len:
    priorLo[slot] = rfCalibHalf(RfCalibLoVcoHalfwordBase + slot)
  let priorLastFcal = nim_wifi_rf_last_lo_fcal
  let priorLastAcal = nim_wifi_rf_last_lo_acal

  # ROSCAL and RCCAL publish their trims before the TXCAL channel can fail.
  const trimWords = [18, 20, 22, 24, RfCalibRccalReplayWordIndex]
  let rf = rfRegs()
  let trimRegisters = [addr rf.roscalCal0, addr rf.roscalCal1,
                       addr rf.rbbRccalCtrl80, addr rf.roscalCtrl7c, addr rf.calMode14]
  var priorTrimWords {.noinit.}: array[trimWords.len, uint32]
  var priorTrimRegisters {.noinit.}: array[trimRegisters.len, uint32]
  for slot, index in trimWords:
    priorTrimWords[slot] = rfCalibWord(index)
  for slot, reg in trimRegisters:
    priorTrimRegisters[slot] = volatileLoad(reg)

  if runRfPriFullCalibration(true, preserveTxcal = true):
    return true
  for slot, record in priorLo:
    rfCalibSetHalf(RfCalibLoVcoHalfwordBase + slot, record)
    channelFcalTable[slot] = record and 0xFF'u16
    channelAcalTable[slot] = (record shr 8) and 0x1F'u16
  nim_wifi_rf_last_lo_fcal = priorLastFcal
  nim_wifi_rf_last_lo_acal = priorLastAcal
  for slot, index in trimWords:
    rfCalibSetWord(index, priorTrimWords[slot])
  for slot, reg in trimRegisters:
    volatileStore(reg, priorTrimRegisters[slot])
  false

proc finishBl808WlanRfInit() =
  ## BL808 demo rf_pri_init+0x2de..0x3be. The mirror gain defaults must
  ## preserve the low bits written by the eight TXCAL correction records.
  programBl808TxGainTable()
  applyRfRegisterProgram([
    rfRmwStep(rfGainTable760, 0xFF000000'u32, 0x00003189'u32),
    rfRmwStep(rfGainTable75c, 0xFF000000'u32, 0x0030F495'u32),
    rfRmwStep(rfGainTable79c, 0xC00007FF'u32, 0xD037D000'u32),
    rfRmwStep(rfGainTable794, 0xC00007FF'u32, 0xD06FF000'u32),
    rfRmwStep(rfGainTable78c, 0xC00007FF'u32, 0xD077E000'u32),
    rfRmwStep(rfGainOrBzTempComp784, 0xC00007FF'u32, 0x10940000'u32),
    rfRmwStep(rfGainTable77c, 0xC00007FF'u32, 0x109C0000'u32),
    rfRmwStep(rfGainTable774, 0xC00007FF'u32, 0x11180000'u32),
    rfRmwStep(rfGainTable76c, 0xC00007FF'u32, 0x115C0000'u32),
    rfRmwStep(rfGainTable764, 0xC00007FF'u32, 0x11FC0000'u32),
    rfRmwStep(synthCtrl2c, not 0'u32, 0x6'u32),
    rfRmwStep(synthCtrl2c, not 0'u32, 0x4001'u32),
    rfRmwStep(synthDfePathControl63c, not 0'u32, 0x8080'u32)])

proc initializeBl808WlanRf(): bool =
  let preserveCalibration = rfBankHasBl808WlanCal()
  beginManagedRfCalibration(rfCalBl808Wlan)
  bl808WlanCalibrationInProgress = true
  defer: bl808WlanCalibrationInProgress = false
  rfPriSnapshotStage(0xF400'u32)
  rf_pri_xtalfreq()
  prepareBl808RfColdRegisters()
  rfPriSnapshotStage(0xF403'u32)
  if not runBl808WlanFullCal(preserveCalibration):
    # Retain the completed records for the next attempt. RF readiness is
    # published separately after a successful modem initialization.
    if preserveCalibration:
      managedRfCalibration = rfCalBl808Wlan
    return false
  rfPriSnapshotStage(0xF404'u32)
  finishBl808WlanRfInit()
  managedRfCalibration = rfCalBl808Wlan
  rfPriSnapshotStage(0xF40B'u32)
  rfPhyTraceCheckpoint(0x22'u32)
  true

proc programBl808ChannelNotch() =
  # BL808 demo rfc_config_channel+0xfc..0x1a2: the notch provider
  # returns disabled with a zero frequency, but these stores still run.
  let notch = addr rfRegs().notchCtrl680
  updateReg32(notch, 0x87FFFFFF'u32, 0x08000000'u32)
  updateReg32(notch, 0xF800FFFF'u32, 0'u32)
  updateReg32(notch, 0x7FFFFFFF'u32, 0'u32)

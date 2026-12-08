## BL808 WiFi demo rf_pri.o: rf_pri_rccal and rf_pri_rccal.part.0.

proc stageBl808RccalTone(reference: bool) =
  let rf = rfRegs()
  let tone = if reference: 0x3100'u32 else: 0x6200'u32
  let frequency = if reference: 0x00030000'u32 else: 0x00B50000'u32
  updateReg32(addr rf.rccalTone48, 0xFFFF8CFF'u32, tone)
  updateReg32(addr rf.calSingenCtrl20c, 0xFC00FFFF'u32, frequency)
  updateReg32(addr rf.calSingenAmpLo214, 0x003FFFFF'u32, 0'u32)
  updateReg32(addr rf.calSingenAmpHi218, 0x003FFFFF'u32, 0xC0000000'u32)
  if reference:
    updateReg32(addr rf.calSingenAmpLo214, 0xFFFFF800'u32, 0xFF'u32)
    updateReg32(addr rf.calSingenAmpHi218, 0xFFFFF800'u32, 0xFF'u32)
  updateReg32(addr rf.calSingenCtrl20c, 0x7FFFFFFF'u32, 0'u32)
  updateReg32(addr rf.calSingenCtrl20c, not 0'u32, 0x80000000'u32)
  startRfPriTxDfeForCal()
  let measure = if reference: 0xC00'u32 else: 0x2D400'u32
  updateReg32(addr rf.measureCtrl618, 0xFFF00000'u32, measure)

proc prepareBl808Rccal() =
  let rf = rfRegs()
  programRfPriModeRegisters(0x2DF8F8FF'u32, 0x2DF87800'u32)
  waitBl808RfCalUs(0'u32)
  startRfPriTxDfeForCal()
  applyRfRegisterProgram([
    rfRmwStep(rxMode220, not 0x60'u32, 0'u32),
    rfRmwStep(rxMode220, not 0'u32, 0x21'u32),
    rfRmwStep(rxMode220, not 0'u32, 0x40'u32),
    rfRmwStep(rccalReplay84, not 0x30000'u32, 0'u32),
    rfRmwStep(rccalReplay84, 0xFCFFFFFF'u32, 0x02000000'u32),
    rfRmwStep(calPathConfig8c, not 0'u32, 0x1000'u32),
    rfRmwStep(calCtrl1c, not 0'u32, 0x800'u32),
    rfRmwStep(calMeasurePrep60c, not 0x400'u32, 0'u32),
    rfRmwStep(calMeasurePrep60c, not 0'u32, 0x04000000'u32)])
  stageBl808RccalTone(true)

  # The priming trigger reads I only; the following reference sample reads I/Q.
  updateReg32(addr rf.measureCtrl618, not RfMeasureRccalTriggerMask, 0'u32)
  updateReg32(addr rf.measureMode61c, 0x0000FFFF'u32, 0x04000000'u32)
  updateReg32(addr rf.measureCtrl618, not 0'u32, RfMeasureStartMask)
  if waitRfRccalMeasurementReady(): discard volatileLoad(addr rf.measureI620)
  updateReg32(addr rf.measureCtrl618, not RfMeasureRccalTriggerMask, 0'u32)

proc searchBl808Rccal(): tuple[ok: bool, code: uint32] =
  let rf = rfRegs()
  let baseline = sampleRfRccalPower()
  # A zero reference lets noise cross a zero target and pass the search.
  if baseline == 0'u32 or baseline == high(uint32):
    return (false, high(uint32))
  # +0x2e2..0x302: truncate unsigned power * binary64 0.81. Across the
  # signed-16 I/Q power range this is floor(power * 81 / 100), without wrap.
  let target = (baseline div 100) * 81 + ((baseline mod 100) * 81) div 100
  nim_wifi_rf_last_rccal_baseline = baseline
  nim_wifi_rf_last_rccal_target = target
  clearRfRccalSearchLog()
  stageBl808RccalTone(false)
  searchRfRccalLanes(addr rf.rbbRccalCtrl80, target, true)

proc publishBl808Rccal() =
  let word = storeRfRccalLanes(addr rfRegs().rbbRccalCtrl80)
  # The native path retains four diagnostic readbacks before restore.
  if word != nil:
    for _ in 0 ..< 4:
      discard volatileLoad(word)

proc runBl808Rccal() =
  let rf = rfRegs()
  if (volatileLoad(addr rf.capability20) and RfRccalCapabilityMask) == 0:
    updateReg32(addr rf.calMode14, not RfRccalModeMask, 0'u32)
    return
  if rfCalibDataGlobal == nil:
    return
  inc nim_wifi_rf_pri_rccal_count
  updateReg32(addr rf.calMode14, not RfRccalModeMask, RfRccalStartMode)
  let saved = saveBl808CalibrationState()
  let priorTrim = volatileLoad(addr rf.rbbRccalCtrl80)
  prepareBl808Rccal()
  let search = searchBl808Rccal()
  if search.ok: publishBl808Rccal()
  restoreBl808CalibrationState(saved)
  updateReg32(addr rf.calPathConfig8c, not 0x1000'u32, 0'u32)
  if search.ok:
    updateReg32(addr rf.calMode14, not 0'u32, RfRccalDoneMode)
  else:
    volatileStore(addr rf.rbbRccalCtrl80, priorTrim)
    updateReg32(addr rf.calMode14, not RfRccalModeMask, RfRccalFailMode)

proc searchBl808RoscalCode(iBranch: bool): int32 =
  searchRfRoscalCode(iBranch, addr rfRegs().roscalCtrl7c, high(uint32))

proc publishBl808RoscalCode(iBranch: bool; code: int32) =
  storeRfRoscalCode(iBranch, cast[uint32](code), true)

proc runBl808Roscal() =
  let rf = rfRegs()
  if (volatileLoad(addr rf.capability20) and RfRoscalCapabilityMask) == 0:
    updateReg32(addr rf.calMode14, not RfRoscalModeMask, 0'u32)
    return
  if rfCalibDataGlobal == nil:
    return
  inc nim_wifi_rf_pri_roscal_count
  updateReg32(addr rf.calMode14, not RfRoscalModeMask, RfRoscalStartMode)
  let saved = saveBl808CalibrationState()
  programRfPriModeRegisters(0x21F0FEFF'u32, 0x21F06E00'u32)
  waitBl808RfCalUs(0'u32)
  startRfPriTxDfeForCal()
  applyRfRegisterProgram([
    rfRmwStep(rxMode220, not 0x60'u32, 0'u32),
    rfRmwStep(rxMode220, not 0'u32, 0x21'u32),
    rfRmwStep(rxMode220, not 0'u32, 0x40'u32),
    rfRmwStep(calCtrl1c, not 0'u32, 0x200'u32),
    rfRmwStep(rccalTone48, 0xFFFF8CFF'u32, 0x3137'u32),
    rfRmwStep(roscalCtrl7c, 0x7FFFFFFF'u32, 0'u32)])
  publishBl808RoscalCode(true, searchBl808RoscalCode(true))
  publishBl808RoscalCode(false, searchBl808RoscalCode(false))
  restoreBl808CalibrationState(saved)
  updateReg32(addr rf.calMode14, not 0'u32, RfRoscalDoneMode)

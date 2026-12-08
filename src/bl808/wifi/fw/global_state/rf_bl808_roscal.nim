proc searchBl808RoscalCode(iBranch: bool): int32 =
  searchRfRoscalCode(iBranch, addr rfRegs().roscalCtrl7c, true)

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
    rfRmwStep(rccalTone48, 0xFFFF8CFF'u32, 0x3137'u32)])
  let priorControl = volatileLoad(addr rf.roscalCtrl7c)
  volatileStore(addr rf.roscalCtrl7c, priorControl and 0x7FFFFFFF'u32)
  var converged = false
  defer:
    restoreBl808CalibrationState(saved)
    if converged:
      updateReg32(addr rf.calMode14, not 0'u32, RfRoscalDoneMode)
    else:
      volatileStore(addr rf.roscalCtrl7c, priorControl)
      updateReg32(addr rf.calMode14, not RfRoscalModeMask, 0'u32)

  let iCode = searchBl808RoscalCode(true)
  if iCode == low(int32):
    return
  # Q is measured with the new I correction active. Save the prior I
  # values so a failed Q search leaves the previous correction pair intact.
  let records = cast[ptr UncheckedArray[uint32]](rfCalibDataGlobal)
  const recordIndices = [24, 22, 20, 18]
  var priorRecords: array[recordIndices.len, uint32]
  for slot, index in recordIndices:
    priorRecords[slot] = volatileLoad(addr records[index])
  let priorCal0 = volatileLoad(addr rf.roscalCal0)
  let priorCal1 = volatileLoad(addr rf.roscalCal1)
  let priorI = nim_wifi_rf_last_roscal_i
  publishBl808RoscalCode(true, iCode)
  let qCode = searchBl808RoscalCode(false)
  if qCode == low(int32):
    for slot, index in recordIndices:
      volatileStore(addr records[index], priorRecords[slot])
    volatileStore(addr rf.roscalCal0, priorCal0)
    volatileStore(addr rf.roscalCal1, priorCal1)
    nim_wifi_rf_last_roscal_i = priorI
    return
  publishBl808RoscalCode(false, qCode)
  converged = true

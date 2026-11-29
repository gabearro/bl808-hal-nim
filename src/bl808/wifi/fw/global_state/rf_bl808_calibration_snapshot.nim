template rfCalibrationOffset(field: untyped): uint16 =
  offsetof(RfRegBlock, field).uint16

const
  CalibrationDfeBank = 0x8000'u16
  LegacySynthSlot = 1
  LegacyDfeSlot = 8
  LegacyCalibrationRegisters = [
    rfCalibrationOffset(baseCtrl1),
    rfCalibrationOffset(synthCtrl2c),
    rfCalibrationOffset(calCtrl1c),
    rfCalibrationOffset(priModeCtrl30),
    rfCalibrationOffset(txcalCtrlB8),
    rfCalibrationOffset(sdmCtrlC0),
    rfCalibrationOffset(sdmDivC4),
    CalibrationDfeBank or offsetof(RfDfeInitBlock, hbnCtrl30).uint16,
    rfCalibrationOffset(txcalDfe88),
    rfCalibrationOffset(calPathCtrl90),
    rfCalibrationOffset(txcalTosdac600),
    rfCalibrationOffset(calMeasurePrep60c),
    rfCalibrationOffset(measureCtrl618),
    rfCalibrationOffset(measureMode61c),
    rfCalibrationOffset(rccalTone48),
    rfCalibrationOffset(calSingenCtrl20c),
    rfCalibrationOffset(calSingenAmpLo214),
    rfCalibrationOffset(calSingenAmpHi218),
    rfCalibrationOffset(calDfeGate23c),
    rfCalibrationOffset(calDfeState240),
    rfCalibrationOffset(calDfeState244),
    rfCalibrationOffset(calMixerStateF0),
    rfCalibrationOffset(txcalGain64),
    rfCalibrationOffset(txcalBias58),
    rfCalibrationOffset(rxMode220),
    rfCalibrationOffset(txcalParam74),
    rfCalibrationOffset(acalCtrlA4)]
  Bl808CalibrationRegisters = block:
    var registers = LegacyCalibrationRegisters
    # The BL808 WLAN calibration owns three different RF words.
    registers[LegacyDfeSlot] = rfCalibrationOffset(rccalReplay84)
    registers[9] = rfCalibrationOffset(calPathConfig8c)
    registers[25] = rfCalibrationOffset(txcalParam70)
    registers

type
  RfCalibrationRegisterList = typeof(LegacyCalibrationRegisters)
  Bl808RfCalibrationSnapshot = array[LegacyCalibrationRegisters.len, uint32]

static:
  doAssert sizeof(RfRegBlock) < int(CalibrationDfeBank)
  doAssert sizeof(RfDfeInitBlock) < int(CalibrationDfeBank)
  doAssert LegacyCalibrationRegisters[LegacySynthSlot] == rfCalibrationOffset(synthCtrl2c)
  doAssert LegacyCalibrationRegisters[LegacyDfeSlot] == rfCalibrationOffset(txcalDfe88)

proc calibrationRegister(rf, dfe: uint; offset: uint16): ptr uint32 {.inline.} =
  let bank = if (offset and CalibrationDfeBank) != 0: dfe else: rf
  cast[ptr uint32](bank + (offset and not CalibrationDfeBank).uint)

proc saveCalibrationRegisters(registers: RfCalibrationRegisterList;
                              state: var Bl808RfCalibrationSnapshot) {.noinline.} =
  let rf = cast[uint](rfRegs())
  let dfe = cast[uint](rfDfeInitRegs())
  for index, offset in registers:
    state[index] = volatileLoad(calibrationRegister(rf, dfe, offset))

proc restoreCalibrationRegisters(registers: RfCalibrationRegisterList;
                                 state: Bl808RfCalibrationSnapshot) {.noinline.} =
  let rf = cast[uint](rfRegs())
  let dfe = cast[uint](rfDfeInitRegs())
  for index, offset in registers:
    volatileStore(calibrationRegister(rf, dfe, offset), state[index])

proc saveBl808CalibrationState(): Bl808RfCalibrationSnapshot {.noinit.} =
  saveCalibrationRegisters(Bl808CalibrationRegisters, result)

proc restoreBl808CalibrationState(state: Bl808RfCalibrationSnapshot) =
  restoreCalibrationRegisters(Bl808CalibrationRegisters, state)

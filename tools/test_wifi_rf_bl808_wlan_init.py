"""BL808-native WLAN calibration ownership and RF init/retune dispatch."""

from pathlib import Path

import pytest

from test_wifi_disconnect_tx import procedure
from test_wifi_message_allocation import run_program
from test_wifi_rf_bz_comp import compensation_source
from test_wifi_rf_channel_entry import rf_procedure, rfc_source
from test_wifi_rf_init_lifecycle import core_procedure, init_source
from test_wifi_rf_power_replay import RF, full_calibration_sequence_source


def native_init_source() -> str:
    code = init_source().replace(
        "proc rfPriEfuseInit() =\n",
        "var expectScrubbedLegacy: bool\n"
        "proc rfPriEfuseInit() =\n"
        "  if expectScrubbedLegacy:\n"
        "    for b in wifiBl808WlRmem.calib: doAssert b == 0\n"
        "    expectScrubbedLegacy = false\n",
    ).replace(
        "  doAssert rfCalibDataGlobal == wlCalGlobal\n", "",
    )
    start = code.index("proc rf_pri_restore_cal_reg()")
    end = code.index("\ntype RegisterImage", start)
    code = code[:start] + code[end:]
    start = code.index("proc rfPriEfuseInit()")
    code = code[:start] + r'''
type
  RadioPhyMode = uint32
  FixtureWlMemory = object
    calib: array[320, uint8]
  WlRfConfig = object
    xtalfreqHz: uint32
var wifiBl808WlRmem: FixtureWlMemory
var fixtureRfConfig = WlRfConfig(xtalfreqHz: WlXtal40M)
var wlCfgGlobal: pointer = addr fixtureRfConfig
''' + RF.with_name("rf_bl808_calibration_owner.nim").read_text() + code[start:]
    start = code.index("proc initializeRfPri(coldInit, mode: uint32)")
    stages_setup = r'''
const
  RfLoChannelCount = 21
  RfCalibLoVcoHalfwordBase = 14
var
  channelFcalTable, channelAcalTable: array[RfLoChannelCount, uint16]
  nim_wifi_rf_last_lo_fcal, nim_wifi_rf_last_lo_acal: uint32
  replaceLo: bool
proc rfCalibSetHalf(index: int; value: uint16) =
  cast[ptr UncheckedArray[uint16]](rfCalibDataGlobal)[index] = value
proc rfCalibSetWord(index: int; value: uint32) =
  cast[ptr UncheckedArray[uint32]](rfCalibDataGlobal)[index] = value
var fcalOk = true
proc runRfPriLoFcal(): bool =
  stages.add(10)
  fcalOk
proc runRfPriLoAcal() =
  stages.add(11)
  if replaceLo:
    for slot in 0 ..< RfLoChannelCount:
      rfCalibSetHalf(RfCalibLoVcoHalfwordBase + slot, 0x115A)
      channelFcalTable[slot] = 0x5A
      channelAcalTable[slot] = 0x11
    nim_wifi_rf_last_lo_fcal = 0x5A
    nim_wifi_rf_last_lo_acal = 0x11
proc runBl808Roscal() =
  stages.add(12)
  if replaceLo:
    for index in [18, 20, 22, 24]: rfCalibSetWord(index, 0x11223344)
    rfRegs().roscalCal0 = 1
    rfRegs().roscalCal1 = 2
    rfRegs().roscalCtrl7c = 3
proc runBl808Rccal() =
  stages.add(13)
  if replaceLo:
    rfCalibSetWord(RfCalibRccalReplayWordIndex, 0xAABBCCDD'u32)
    rfRegs().rbbRccalCtrl80 = 4
    rfRegs().calMode14 = 5
var txcalOk = true
var txcalPreserves: seq[bool]
proc runBl808Txcal(preserveRows: bool): bool =
  stages.add(14)
  txcalPreserves.add(preserveRows)
  if txcalOk: wifiBl808WlRmem.calib[0x68] = 0xBD
  txcalOk
proc programBl808TxGainTable() = stages.add(15)
proc programRfcVcoTable() =
  doAssert rfBankHasBl808WlanCal()
  stages.add(16)
proc runRfPriRoscal() = doAssert false, "legacy ROSCAL in native calibration"
proc runRfPriRccal() = doAssert false, "legacy RCCAL in native calibration"
proc runRfPriTxcal(): bool = doAssert false, "legacy TXCAL in native calibration"
proc runRfPriBzTxcal(): bool = doAssert false, "Bluetooth TXCAL in native calibration"
proc runRfPriRxcal(): bool = doAssert false, "legacy RXCAL in native calibration"
'''
    shared = full_calibration_sequence_source(RF.read_text())
    code = code[:start] + stages_setup + shared.split("proc runRfPriFullCalRestoreBaseline", 1)[0].replace(
        "defined(bl808WifiNativeWlanCalibration)", "true"
    ) + RF.with_name("rf_bl808_wlan_init.nim").read_text() + code[start:]
    rf = RF.read_text()
    code += core_procedure(rf, "initializeLpRfPri")
    for name in ("lp_rf_pri_init", "rf_pri_full_cal", "rf_pri_restore_cal_reg"):
        code += core_procedure(RF.read_text(), name)
    start = code.index("proc initializeRfPri(coldInit, mode: uint32)")
    return code[:start] + code[start:].replace("defined(bl808WifiNativeWlanCalibration)", "true")


@pytest.mark.parametrize("mode", ["checked", "asan", "firmware"])
def test_native_warm_remeasures_and_first_coex_restore_calibrates(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, native_init_source() + r'''
initSetup(1)
let foreign = addr calibration[0]
let internal = cast[pointer](addr wifiBl808WlRmem.calib[0])
let nativeStages = @[3, 9, 10, 11, 12, 13, 14, 15]
wlCalGlobal = internal
bl808RfPriXtal40mFlag = 1
initializeRfPri(1, wifiOnly)
doAssert rfBankHasBl808WlanCal() and stages == nativeStages
doAssert txcalPreserves == @[false]
stages.setLen(0)
rf_pri_full_cal()
doAssert rfBankHasBl808WlanCal() and stages == @[10, 11, 12, 13, 14, 16]
doAssert txcalPreserves == @[false, true]

stages.setLen(0)
wlCalGlobal = foreign
initializeRfPri(0, wifiOnly)
doAssert not rfBankHasBl808WlanCal() and stages == @[2, 3, 4, 5, 7, 8]
doAssert managedRfCalibration == rfCalBl808Wlan
doAssert wifiBl808WlRmem.calib[0x68] == 0xBD

stages.setLen(0)
wlCalGlobal = internal
initializeRfPri(0, wifiOnly)
doAssert rfBankHasBl808WlanCal() and stages == nativeStages
doAssert txcalPreserves == @[false, true, true]
expectScrubbedLegacy = true
stages.setLen(0)
initializeRfPri(0, 3)
doAssert not expectScrubbedLegacy and managedRfCalibration == rfCalLegacyFull
doAssert stages == @[2, 3, 4, 5, 6, 8]
for api in [3'u32, wifiOnly]:
  stages.setLen(0)
  initializeRfPri(0, api)
  doAssert managedRfCalibration == rfCalLegacyFull
  doAssert stages == @[2, 3, 4, 5, 7, 8]

stages.setLen(0)
initializeRfPri(1, wifiOnly)
doAssert rfBankHasBl808WlanCal() and stages == nativeStages
doAssert txcalPreserves == @[false, true, true, false]
wlCalGlobal = foreign
expectScrubbedLegacy = true
stages.setLen(0)
lp_rf_pri_init(0, 0)
doAssert rfCalibDataGlobal == internal and wlCalGlobal == foreign
doAssert not expectScrubbedLegacy and managedRfCalibration == rfCalLegacyFull
doAssert stages == @[2, 3, 4, 5, 6, 8]
''')


@pytest.mark.parametrize("mode", ["checked", "asan", "firmware"])
def test_native_standalone_vco_publication_requires_completed_calibration(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, native_init_source() + r'''
for restore in [false, true]:
  for failureStage in [0, 10, 14]:
    initSetup(1)
    wlCalGlobal = addr wifiBl808WlRmem.calib[0]
    bl808RfPriXtal40mFlag = 1
    fcalOk = true
    txcalOk = true
    doAssert initializeRfPri(1, wifiOnly)
    doAssert 16 notin stages, "modem initialization owns VCO publication"
    var previous: array[RfLoChannelCount, uint16]
    for slot in 0 ..< previous.len:
      previous[slot] = 0xA300'u16 or (0x80 + slot).uint16
      rfCalibSetHalf(RfCalibLoVcoHalfwordBase + slot, previous[slot])
      channelFcalTable[slot] = previous[slot] and 0xFF
      channelAcalTable[slot] = 3
    nim_wifi_rf_last_lo_fcal = channelFcalTable[^1].uint32
    nim_wifi_rf_last_lo_acal = channelAcalTable[^1].uint32
    let oldFcal = channelFcalTable
    let oldAcal = channelAcalTable
    let trimRegs = [addr rfRegs().roscalCal0, addr rfRegs().roscalCal1,
                    addr rfRegs().roscalCtrl7c, addr rfRegs().rbbRccalCtrl80,
                    addr rfRegs().calMode14]
    let trimWords = [18, 20, 22, 24, RfCalibRccalReplayWordIndex]
    for slot, reg in trimRegs: reg[] = (slot + 100).uint32
    for slot, index in trimWords: rfCalibSetWord(index, (slot + 200).uint32)
    stages.setLen(0)
    fcalOk = failureStage != 10
    txcalOk = failureStage != 14
    replaceLo = true
    if restore: rf_pri_restore_cal_reg()
    else: rf_pri_full_cal()
    replaceLo = false
    doAssert rfBankHasBl808WlanCal()
    if failureStage == 0:
      doAssert stages == (if restore: @[3, 9, 10, 11, 12, 13, 14, 15, 16]
                          else: @[10, 11, 12, 13, 14, 16])
      for slot in 0 ..< previous.len:
        doAssert rfCalibHalf(RfCalibLoVcoHalfwordBase + slot) == 0x115A
      for slot, reg in trimRegs: doAssert reg[] == (slot + 1).uint32
      for index in trimWords[0 ..< 4]: doAssert rfCalibWord(index) == 0x11223344
      doAssert rfCalibWord(RfCalibRccalReplayWordIndex) == 0xAABBCCDD'u32
    else:
      doAssert stages[^1] == failureStage and 16 notin stages
      for slot, record in previous:
        doAssert rfCalibHalf(RfCalibLoVcoHalfwordBase + slot) == record
      doAssert channelFcalTable == oldFcal and channelAcalTable == oldAcal
      doAssert nim_wifi_rf_last_lo_fcal == oldFcal[^1].uint32
      doAssert nim_wifi_rf_last_lo_acal == oldAcal[^1].uint32
      for slot, reg in trimRegs: doAssert reg[] == (slot + 100).uint32
      for slot, index in trimWords: doAssert rfCalibWord(index) == (slot + 200).uint32
''')


@pytest.mark.parametrize("mode", ["checked", "asan", "firmware"])
def test_native_init_preserves_gain_and_synth_write_order(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, native_init_source() + r'''
const expectedGainWrites = [
  (0x760, 0xFF000000'u32, 0x00003189'u32),
  (0x75C, 0xFF000000'u32, 0x0030F495'u32),
  (0x79C, 0xC00007FF'u32, 0xD037D000'u32),
  (0x794, 0xC00007FF'u32, 0xD06FF000'u32),
  (0x78C, 0xC00007FF'u32, 0xD077E000'u32),
  (0x784, 0xC00007FF'u32, 0x10940000'u32),
  (0x77C, 0xC00007FF'u32, 0x109C0000'u32),
  (0x774, 0xC00007FF'u32, 0x11180000'u32),
  (0x76C, 0xC00007FF'u32, 0x115C0000'u32),
  (0x764, 0xC00007FF'u32, 0x11FC0000'u32),
  (0x02C, high(uint32), 0x00000006'u32),
  (0x02C, high(uint32), 0x00004001'u32),
  (0x63C, high(uint32), 0x00008080'u32)]
for seed in [0'u32, 0x20'u32, 0xA5CCB208'u32]:
  initSetup(1)
  for (offset, _, _) in expectedGainWrites:
    registerStorage[offset div 4] = seed
  var expected = registerStorage
  mmioWrites.setLen(0)
  finishBl808WlanRfInit()
  doAssert mmioWrites.len == expectedGainWrites.len
  for index, (offset, keep, bits) in expectedGainWrites:
    let word = offset div 4
    expected[word] = (expected[word] and keep) or bits
    doAssert mmioWrites[index] == (cast[uint](addr registerStorage[word]), expected[word])
''')


@pytest.mark.parametrize("mode", ["checked", "asan", "firmware"])
def test_fallback_xtal_flag_cannot_select_native_wlan(tmp_path: Path, mode: str) -> None:
    run_program(tmp_path, mode, native_init_source() + r'''
initSetup(1)
wlCalGlobal = addr wifiBl808WlRmem.calib[0]
bl808RfPriXtal40mFlag = 1  # the modem uses this selector for unknown rates
fixtureRfConfig.xtalfreqHz = 39_000_000
initializeRfPri(1, wifiOnly)
doAssert not rfBankHasBl808WlanCal() and managedRfCalibration == rfCalLegacyFull
doAssert stages == @[3, 9, 6, 8]

fixtureRfConfig.xtalfreqHz = WlXtal40M
stages.setLen(0)
fcalOk = false
doAssert not initializeRfPri(1, wifiOnly)
doAssert stages == @[3, 9, 10]
doAssert not rfBankHasBl808WlanCal() and not bl808WlanCalibrationInProgress

stages.setLen(0)
fcalOk = true
doAssert initializeRfPri(1, wifiOnly)
doAssert rfBankHasBl808WlanCal() and stages == @[3, 9, 10, 11, 12, 13, 14, 15]
''')


@pytest.mark.parametrize("mode", ["checked", "asan", "firmware"])
def test_native_retune_uses_notch_tail_without_legacy_replay(tmp_path: Path, mode: str) -> None:
    code = rfc_source()
    start = code.index("proc waitRfRfcUs")
    code = (
        code[:start]
        + "proc rfBankHasBl808WlanCal(): bool = true\n"
        + procedure(RF.with_name("rf_bl808_wlan_init.nim").read_text(), "programBl808ChannelNotch")
        + code[start:].replace("defined(bl808WifiNativeWlanCalibration)", "true")
    )
    run_program(tmp_path, mode, code + r'''
for frequency in [2412'u32, 2417, 2422, 2427, 2432, 2437, 2442,
                  2447, 2452, 2457, 2462, 2467, 2472, 2484]:
  for seed in [0'u32, high(uint32), 0x5A5AA5A5'u32]:
    setup()
    events.setLen(0)
    rfRegs().notchCtrl680 = seed
    rfRegs().channelFreqMhz264 = seed
    rfRegs().channelTuneStrobe268 = seed
    let tune = cast[uint](addr rfRegs().channelFreqMhz264)
    let strobe = cast[uint](addr rfRegs().channelTuneStrobe268)
    let p = cast[uint](addr rfRegs().notchCtrl680)
    let first = (seed and 0x87FFFFFF'u32) or 0x08000000
    let second = first and 0xF800FFFF'u32
    let third = second and 0x7FFFFFFF'u32
    rfc_config_channel(frequency)
    doAssert events[^4 .. ^1] == @[(1'u, frequency), (p, first), (p, second), (p, third)]
    doAssert rfRegs().channelFreqMhz264 == ((seed and 0xFFFFF000'u32) or frequency)
    var delays: seq[uint32]
    var tuneWrites: seq[uint32]
    var strobeWrites: seq[uint32]
    for event in events:
      doAssert event.address notin [0'u, 3'u, 4'u]
      if event.address == 5'u: delays.add(event.value)
      if event.address == tune: tuneWrites.add(event.value)
      if event.address == strobe: strobeWrites.add(event.value)
    doAssert tuneWrites == @[rfRegs().channelFreqMhz264]
    doAssert strobeWrites == @[seed or 0x20000'u32, seed and not 0x20000'u32]
    doAssert delays == @[1'u32, 1, 1, 1, 1, 100, 1]
''')


@pytest.mark.parametrize("mode", ["checked", "asan", "firmware"])
def test_native_power_keeps_legacy_compensation_off_shared_registers(tmp_path: Path, mode: str) -> None:
    rf = RF.read_text()
    code = r'''
var nativeBank: bool
proc rfBankHasBl808WlanCal(): bool = nativeBank
''' + compensation_source()
    code += RF.with_name("rf_bl808_tx_gain.nim").read_text()
    code += r'''
var
  bl808RfAppliedPowerComp: int16
  bl808RfChannelPowerComp, bl808RfChannelLpPowerComp: array[14, int16]
'''
    for name in ("rfPriApplyTotalPowerRuntimeDelta", "rfPriWriteTotalPowerComp",
                 "rf_pri_set_channel_lp_pwr_comp", "rf_pri_set_channel_pwr_comp",
                 "rfPriTxGainDbForTableIndex",
                 "rfPriGetTxGainIndex", "rf_pri_get_txgain_max", "rf_pri_get_txgain_min",
                 "rfc_get_power_level"):
        code += rf_procedure(rf, name)
    for name in ("rf_pri_set_bz_temp_comp", "rfPriBzChannelTestBody", "rfPriWriteTotalPowerComp",
                 "rf_pri_set_channel_lp_pwr_comp", "rf_pri_set_channel_pwr_comp",
                 "rf_pri_get_txgain_max", "rf_pri_get_txgain_min", "rfc_get_power_level"):
        body = rf_procedure(code, name)
        code = code.replace(body.rstrip(), body.replace("defined(bl808WifiNativeWlanCalibration)", "true").rstrip())
    run_program(tmp_path, mode, code + r'''
compSetup(0)
let registers = registerStorage
let channels = bl808RfBzChannelPowerComp
let temperatures = bl808RfBzTempPowerComp
let index = bl808RfChannelPowerIndex
let legacyRows = powerRows()
nativeBank = true
rfPriWriteTotalPowerComp(1)
rf_pri_set_channel_lp_pwr_comp(1)
rf_pri_set_channel_pwr_comp(2)
rf_pri_set_bz_channel_pwr_comp()
rf_pri_set_bz_temp_comp(60)
doAssert mmioWrites.len == 0 and registerStorage == registers
doAssert channels == bl808RfBzChannelPowerComp and temperatures == bl808RfBzTempPowerComp
doAssert index == bl808RfChannelPowerIndex and legacyRows == powerRows()
doAssert rf_pri_get_txgain_max() == 20 and rf_pri_get_txgain_min() == 10
doAssert rfc_get_power_level(0, low(int32)) == 0

nativeBank = false
rf_pri_set_bz_channel_pwr_comp()
rf_pri_set_bz_temp_comp(60)
doAssert mmioWrites.len == 4 and registerStorage != registers
doAssert rfc_get_power_level(0, low(int32)) == 60
''')

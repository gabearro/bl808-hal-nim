type Bl808AgcRc2Tail {.packed.} = object
  fromC80c: array[8, uint32]
  inbandPowerValidCountC82c: uint32
  toLna: array[8, uint32]
  lnaIndexGainC850: uint32
  toMaxGain: array[2, uint32]
  maxGainC85c: uint32

static:
  const origin = offsetof(BbaAgcBlock, agcCoreTableC80c)
  doAssert origin + offsetof(Bl808AgcRc2Tail, inbandPowerValidCountC82c) == 0x182C
  doAssert origin + offsetof(Bl808AgcRc2Tail, lnaIndexGainC850) == 0x1850
  doAssert origin + offsetof(Bl808AgcRc2Tail, maxGainC85c) == 0x185C

var bl808PhyRxGainOffset = -128'i8

proc configureBl808PhyRxGain(offset: int32) =
  # phy_config_rxgain+0x08..0x14 compares before narrowing. The first gain
  # uses the argument; each later byte reloads the cached signed offset.
  if volatileLoad(addr bl808PhyRxGainOffset).int32 == offset:
    return
  let narrowed = cast[int8](offset)
  volatileStore(addr bl808PhyRxGainOffset, narrowed)
  let mdm = wifiModemRegs()
  for i, base in [8'i32, 15, 22, 29, 35, 42, 48, 54, 60]:
    let delta = if i == 0: narrowed else: volatileLoad(addr bl808PhyRxGainOffset)
    let gain = cast[uint32](base + delta.int32) and 0xFF'u32
    let reg = if i < 4: addr mdm.rxGainTable0C080
              elif i < 8: addr mdm.rxGainTable1C084
              else: addr mdm.rxGainTable2C088
    let shift = (i mod 4) * 8
    updateReg32(reg, not (0xFF'u32 shl shift), gain shl shift)

proc programBl808PhyAgcRegisters() =
  # Pinned BL808 phy.o:agc_config; phy_init owns the surrounding RAM copies.
  let bba = bbaAgcRegs()
  let rc2 = cast[ptr Bl808AgcRc2Tail](addr bba.agcCoreTableC80c)
  applyAgcFields([
    agcBbaField(pdGain390, 0xFFFEFFFF'u32, 0'u32),
    agcBbaField(pdGain390, 0xFFFFFBFF'u32, 0'u32),
    agcBbaField(agcCoreWindow3a4, 0xFFFFFF00'u32, 0'u32),
    agcBbaField(agcCoreWindow3a4, 0xFFFF00FF'u32, 0'u32),
    agcBbaField(agcCoreDetect394, 0xFF00FFFF'u32, 0xF80000'u32),
    agcBbaField(agcCoreDetect398, 0xFFFF00FF'u32, 0x9E00'u32),
    agcBbaField(macActiveB3c4, 0xFFFFFF00'u32, 0xCE'u32),
    agcBbaField(agcCoreProfile364, 0xE0FFFFFF'u32, 0x8000000'u32),
    agcBbaField(agcCoreProfile364, 0xFFC0FFFF'u32, 0x3C0000'u32),
    agcBbaField(agcCoreProfile364, 0xFFFFC0FF'u32, 0x3800'u32),
    agcBbaField(agcCoreProfile364, 0xFFFFFFC0'u32, 0x39'u32),
    agcBbaField(macActiveB368, 0xFFC00FFF'u32, 0x70000'u32),
    agcBbaField(macActiveB368, 0xFFFFFC00'u32, 0x70'u32),
    agcBbaField(pdComp36c, 0xFFFFFF00'u32, 0x10'u32),
    agcBbaField(pdComp36c, 0xFFFFF8FF'u32, 0x500'u32),
    agcBbaField(pdComp36c, 0xFF00FFFF'u32, 0x280000'u32),
    agcBbaField(pdComp36c, 0xF8FFFFFF'u32, 0x7000000'u32),
    agcBbaField(agcCoreProfile370, 0xFF80FFFF'u32, 0x580000'u32),
    agcBbaField(pdSlope3c0, 0x00FFFFFF'u32, 0x18000000'u32),
    agcBbaField(agcCoreStage0B380, 0xFFF03FFF'u32, 0xF8000'u32),
    agcBbaField(agcCoreStage0B380, 0xFC0FFFFF'u32, 0x3700000'u32),
    agcBbaField(agcCoreStage0B380, 0x03FFFFFF'u32, 0x4000000'u32),
    agcBbaField(agcCoreStage0B380, 0xFFFFDFFF'u32, 0'u32),
    agcBbaField(agcCoreStage0B380, 0xFFFFE3FF'u32, 0x400'u32),
    agcBbaField(macActiveB384, 0x03FFFFFF'u32, 0xE4000000'u32),
    agcBbaField(macActiveB384, 0xFC0FFFFF'u32, 0x3700000'u32),
    agcBbaField(macActiveB384, 0xFFF03FFF'u32, 0x50000'u32),
    agcBbaField(macActiveB384, 0xFFFFDFFF'u32, 0'u32),
    agcBbaField(macActiveB384, 0xFFFFE3FF'u32, 0x800'u32),
    agcBbaField(agcCoreStage2B388, 0x03FFFFFF'u32, 0x3C000000'u32),
    agcBbaField(agcCoreStage2B388, 0xFC0FFFFF'u32, 0x1700000'u32),
    agcBbaField(agcCoreStage2B388, 0xFFF03FFF'u32, 0xA8000'u32),
    agcBbaField(agcCoreStage2B388, 0xFFFFDFFF'u32, 0'u32),
    agcBbaField(agcCoreStage2B388, 0xFFFFE3FF'u32, 0x1400'u32),
    agcBbaField(macActiveB38c, 0x03FFFFFF'u32, 0x64000000'u32),
    agcBbaField(macActiveB38c, 0xFC0FFFFF'u32, 0'u32),
    agcBbaField(macActiveB38c, 0xFFF03FFF'u32, 0x38000'u32),
    agcBbaField(macActiveB38c, 0xFFFFE3FF'u32, 0x800'u32),
    agcBbaField(pdCompC830, 0x03FFFFFF'u32, 0xFC000000'u32),
    agcBbaField(pdCompC830, 0xFC0FFFFF'u32, 0x100000'u32),
    agcBbaField(pdCompC830, 0xFFF03FFF'u32, 0xD8000'u32),
    agcBbaField(pdCompC830, 0xFFFFE3FF'u32, 0x1400'u32),
    agcModemField(lowPowerRxPathCtrlC814, 0xFFFFFFFC'u32, 0'u32)
  ])
  # +0x34a and +0x35a are two separate RMWs of the same field.
  applyAgcFields([
    agcModemField(lowPowerRxPathCtrlC814, 0xFFFFFFC3'u32, 0x8'u32),
    agcModemField(lowPowerRxPathCtrlC814, 0xFFFFFFC3'u32, 0x8'u32),
    agcModemField(rxGainInitC040, 0xFE0FFFFF'u32, 0xC00000'u32),
    agcModemField(rxGainInitC040, 0xFFF07FFF'u32, 0x18000'u32),
    agcModemField(rxGainTimingC044, 0xFFFF00FF'u32, 0x800'u32),
    agcModemField(rxGainTimingC044, 0xFFFFFF00'u32, 0'u32)
  ])
  configureBl808PhyRxGain(0'i32)
  applyAgcFields([
    agcBbaField(macActiveB3a0, 0xFFFFFF00'u32, 0x9E'u32),
    agcBbaField(pdSlope3c0, 0xFFFFFF00'u32, 0xB0'u32),
    agcBbaField(pdSlope3c0, 0xFFFF00FF'u32, 0xA300'u32),
    agcBbaField(pdCompRampC838, 0x7FFFFFFF'u32, 0x80000000'u32),
    agcBbaField(pdCompRampC838, 0xFFF80000'u32, 0x40'u32),
    agcBbaField(pdCompRampC83c, 0x7FFFFFFF'u32, 0x80000000'u32),
    agcBbaField(pdCompRampC83c, 0xFFF00000'u32, 0x40'u32),
    agcBbaField(pdCompRampC840, 0x7FFFFFFF'u32, 0x80000000'u32),
    agcBbaField(pdCompRampC840, 0xFFC00000'u32, 0x40'u32)
  ])
  updateReg32(addr rc2.inbandPowerValidCountC82c, 0xFF007FFF'u32, 0x00200000'u32)
  updateReg32(addr rc2.lnaIndexGainC850, 0x00FFFFFF'u32, 0x08000000'u32)
  updateReg32(addr rc2.lnaIndexGainC850, 0xFF00FFFF'u32, 0x003C0000'u32)
  updateReg32(addr bba.agcCoreLowPowerThreshold304, 0xFFFF80FF'u32, 0x4200'u32)
  updateReg32(addr rc2.maxGainC85c, 0xFF00FFFF'u32, 0x00300000'u32)

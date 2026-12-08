proc bl808WifiBackendApplyHighPowerProfile() =
  var ch: array[14, int8]
  var pwr11b = [0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8]
  var pwr11g = [0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8]
  var pwr11n = [0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8]
  phy_powroffset_set(addr ch[0])
  bl_tpc_update_power_rate_11b(addr pwr11b[0])
  bl_tpc_update_power_rate_11g(addr pwr11g[0])
  bl_tpc_update_power_rate_11n(addr pwr11n[0])

when defined(bl808WifiDsssHighPower):
  proc bl808WifiBackendApplyDsssHighPower() =
    ## Opt-in link-margin boost for the native BL808 RF path: request 28 dBm
    ## for the 1 to 11 Mbps DSSS/CCK rates, which carry management frames and
    ## low-rate data. The native gain table tops out at its 20 dBm row, so the
    ## radio adds the remaining 8 dB as digital gain and the PA runs towards
    ## saturation: about 4 to 5 dB more signal at a nearby receiver on the
    ## Ox64. This exceeds the vendor's rated 20 dBm; OFDM rates keep the
    ## vendor table because they do not tolerate the compression.
    var pwr11b = [0x1c'i8, 0x1c'i8, 0x1c'i8, 0x1c'i8]
    bl_tpc_update_power_rate_11b(addr pwr11b[0])

proc bl808WifiBackendReport(step: cstring) =
  validationPutsRaw("[WIFI-NIMFW] ")
  validationPutsRaw(step)
  validationPutsRaw("\r\n")
  vendorPutsRaw("[WIFI-NIMFW] ")
  vendorPutsRaw(step)
  vendorPutsRaw("\r\n")

template bl808WifiBackendTrace(step: cstring) =
  when not defined(bl808m0) or defined(bl808WifiNimFwDiag) or
      defined(bl808WifiConnectTrace) or defined(bl808WifiPreserveCallSites):
    bl808WifiBackendReport(step)

proc bl808WifiBackendFwStart(): bool {.discardable.} =
  if fwStarted: return true
  bl808WifiBackendTrace("fw_start setup_bl_ops")
  setupBlOps()
  bl808WifiBackendTrace("fw_start setup_hosal")
  setupHosal()
  if bl_pm_init() != 0:
    bl808WifiBackendReport("fw_start pm_init failed")
    return false
  bl808WifiBackendTrace("fw_start wireless_domain_reset")
  bl808WifiBackendPrepareWirelessDomain(forceReset = true)
  bl808WifiBackendTrace("fw_start clock_enable")
  discard bl_wifi_clock_enable()
  bl808WifiBackendTrace("fw_start intc_toggle_begin")
  let irqState = osEnterCritical()
  regWrite32(IntcPend, regRead32(IntcPend) or 0x10)
  arch_delay_us(100)
  regWrite32(IntcPend, regRead32(IntcPend) and not 0x10'u32)
  arch_delay_us(100)
  osExitCritical(irqState)
  bl808WifiBackendTrace("fw_start intc_toggle_done")
  bl808WifiBackendTrace("wifi_hosal_rf_turn_on begin")
  if wifi_hosal_rf_turn_on(nil) != 0:
    bl808WifiBackendReport("wifi_hosal_rf_turn_on failed")
    return false
  bl808WifiBackendTrace("wifi_hosal_rf_turn_on done")
  bl808WifiBackendTrace("wifi_rf_core_init begin")
  wifiRfCoreInit(40_000_000)
  if not wifiRfCoreReady():
    bl808WifiBackendReport("wifi_rf_core_init failed")
    return false
  bl808WifiBackendTrace("wifi_rf_core_init done")
  # Match the firmware entry point before MPIF/MAC/IPC initialization.
  regWrite32(BcnStatus, regRead32(BcnStatus) or 0x01'u32)
  if not wifiRfCoreUsesNativeWlan():
    bl808WifiBackendTrace("high_power_profile begin")
    bl808WifiBackendApplyHighPowerProfile()
    bl808WifiBackendTrace("high_power_profile done")
  else:
    when defined(bl808WifiDsssHighPower):
      bl808WifiBackendApplyDsssHighPower()
  bl808WifiBackendTrace("mpif_clk_init begin")
  mpif_clk_init()
  bl808WifiBackendTrace("mpif_clk_init done")
  bl808WifiBackendTrace("sysctrl_init begin")
  sysctrl_init()
  bl808WifiBackendTrace("sysctrl_init done")
  bl808WifiBackendTrace("intc_init begin")
  intc_init()
  bl808WifiBackendTrace("intc_init done")
  bl808WifiBackendTrace("ipc_emb_init begin")
  ipc_emb_init()
  if ipcEmbEnv == nil:
    bl808WifiBackendReport("ipc_emb_init failed")
    return false
  bl808WifiBackendTrace("ipc_emb_init done")
  bl808WifiBackendClearEmbIpc()
  bl808WifiBackendClearHostIpc()
  bl808WifiBackendTrace("bl_init begin")
  if not bl_init():
    bl808WifiBackendReport("bl_init failed")
    return false
  bl808WifiBackendTrace("bl_init done")
  bl808WifiBackendTrace("bl_pm_ops_register begin")
  discard bl_pm_ops_register()
  bl808WifiBackendTrace("bl_pm_ops_register done")
  regWrite32(BcnStatus + 4, 0x0024_f037'u32)
  regWrite32(BcnStatus, regRead32(BcnStatus) or 0x01)
  regWrite32(BcnStatus, regRead32(BcnStatus) and not 0x01'u32)
  regWrite32(BcnStatus, 0x68)
  regWrite32(BcnStatus, regRead32(BcnStatus) or 0x01)
  regWrite32(BcnStatus, regRead32(BcnStatus) and not 0x20'u32)
  regWrite32(CoexCtrl, 0x5010_001f'u32)
  fwStarted = true
  true

{.emit: "extern struct bl_hw wifi_hw;".}
var wifi_hw {.importc, header: "bl_defs.h".}: BlHw
var ipc_shared_env {.importc, header: "ipc_shared.h".}: uint8
var ke_env {.importc.}: array[1, uint32]
var vif_info_tab {.importc.}: array[CfgVirtDevMax.int * VendorVifEntrySize.int, uint8]
var gBlOpsFuncsStorage {.exportc: "g_bl_ops_funcs".}: BlOpsFuncs
# Each manager handle owns the netif it registers with lwIP.
var staInterface, apInterface: WifiWlanIface
var g_wifi_hosal_funcs* {.exportc.}: WifiHosalFuncs

var wifiStarted: bool
var hostPollEnabled: bool
var fwStarted: bool
var staEnabled: bool
var apEnabled: bool
var apRegistered: bool
var osMutexDepth: uint32
var osMutexSavedIrq: uint32
var osTaskNotifications: uint32
var wifiSchedulerWorkHook: proc() {.cdecl, raises: [].}
when defined(radioDiag):
  var wifiCpsNestedWaitPolls, wifiCpsSleepPolls, wifiCpsLegacyPollCalls: uint32
var osTimerHead: ptr SimpleTimer
var connectDone = -1'i32
var disconnectDone: int32
var scanDoneCount: uint32
var scanItemCount: uint32
var scanConfirmationStatus: uint32
var macIrqCount: uint32
var macPollIrqCount: uint32
var macTrapIrqCount: uint32
var ipcTrapIrqCount: uint32
var ipcPollIrqCount: uint32
var lastStatusCode = -1'i32
var lastReasonCode = -1'i32
var stationChannel: uint8
var sm_state {.importc.}: uint16
# Keep the diagnostic history and the optional connection cache in separate
# linker sections so enabling scan reporting alone only retains the history.
when defined(bl808AllcoreWasmHttp):
  {.pragma: allcoreHttpPsramBss,
    codegenDecl: "$1 $2 __attribute__((section(\".psrambss.$2\"), aligned(16), used))".}
else:
  {.pragma: allcoreHttpPsramBss, codegenDecl: "$# $# __attribute__((nocommon))".}

when defined(bl808WifiApp):
  # The application clears PSRAM before starting Wi-Fi. Scan history is
  # infrequent to read and need not occupy cached OCRAM during playback.
  var scanDiag {.codegenDecl: "$1 $2 __attribute__((section(\".psrambss.$2\"), aligned(16)))".}:
    array[VendorScanDiagMax, ScanDiagItem]
else:
  var scanDiag {.allcoreHttpPsramBss.}: array[VendorScanDiagMax, ScanDiagItem]
var scanCache {.allcoreHttpPsramBss.}: array[VendorScanDiagMax, ScanCacheItem]
var scanCacheFailureUsed {.allcoreHttpPsramBss.}: array[VendorScanDiagMax, uint8]
var scanCacheFailureCount {.allcoreHttpPsramBss.}: array[VendorScanDiagMax, uint8]
var scanCacheFailureBssid {.allcoreHttpPsramBss.}: array[VendorScanDiagMax, array[6, uint8]]
var scanCachePendingBssid: array[6, uint8]
var scanCacheConnectPending: bool
when defined(bl808WifiConnectCacheHint):
  var scanCacheHintArmed: bool
var nimfwDbgScanCacheFind* {.exportc: "nimfw_dbg_scan_cache_find".}: uint32
var nimfwDbgScanCacheHit* {.exportc: "nimfw_dbg_scan_cache_hit".}: uint32
var nimfwDbgScanCacheCandidates* {.exportc: "nimfw_dbg_scan_cache_candidates".}: uint32
var nimfwDbgScanCacheSelectedSlot* {.exportc: "nimfw_dbg_scan_cache_selected_slot".}: uint32
var nimfwDbgScanCacheSelectedMeta* {.exportc: "nimfw_dbg_scan_cache_selected_meta".}: uint32
var nimfwDbgScanCacheSelectedBssidLo* {.exportc: "nimfw_dbg_scan_cache_selected_bssid_lo".}: uint32
var nimfwDbgScanCacheSelectedBssidHi* {.exportc: "nimfw_dbg_scan_cache_selected_bssid_hi".}: uint32
var nimfwDbgScanCacheFailureMarks* {.exportc: "nimfw_dbg_scan_cache_failure_marks".}: uint32
var nimfwDbgScanCacheFailureCount* {.exportc: "nimfw_dbg_scan_cache_failure_count".}: uint32
var nimfwDbgStaConnectStage* {.exportc: "nimfw_dbg_sta_connect_stage".}: uint32
var nimfwDbgStaConnectResult* {.exportc: "nimfw_dbg_sta_connect_result".}: uint32
var nimfwDbgStaConnectState* {.exportc: "nimfw_dbg_sta_connect_state".}: uint32
var nimfwDbgStaConnectFreq* {.exportc: "nimfw_dbg_sta_connect_freq".}: uint32
var nimfwDbgStaConnectBssidLo* {.exportc: "nimfw_dbg_sta_connect_bssid_lo".}: uint32
var nimfwDbgStaConnectBssidHi* {.exportc: "nimfw_dbg_sta_connect_bssid_hi".}: uint32

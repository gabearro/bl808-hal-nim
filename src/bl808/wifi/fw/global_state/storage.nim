# =============================================================================
# Global firmware state
# =============================================================================
# MAC AC to U-APSD bit mapping from mac.o: BK, BE, VI, VO.
var mac_ac2uapsd* {.exportc.}: array[4, uint8] = [
  0x04'u8, 0x08, 0x02, 0x01
]
var mac_tid2ac* {.exportc.}: array[9, uint8] = [
  1'u8, 0, 0, 1, 2, 2, 3, 3, 3
]

when defined(radioWeakLink):
  var mmTrafficProbeLastAttempt {.wifiCtrl.}: array[MAX_VIFS, uint32]

var
  # Kernel message queues: sent, saved, timer
  keMsgQueueSent* {.wifiCtrl.}: CoList
  keMsgQueueSaved* {.wifiCtrl.}: CoList
  keTimerQueue* {.wifiCtrl.}: CoList
  keSavedReschedTask* {.wifiCtrl.}: uint8 = TASK_NONE
  keSavedReschedMask* {.wifiCtrl.}: uint16
  keSavedReschedRemaining {.wifiCtrl.}: array[TASK_API.int, uint32]
  # A firmware step is running (wifiStepEnter in task_init_main.nim).
  wifiStepActive {.wifiCtrl.}: bool

  # Task state array (per task)
  keTaskStates* {.wifiCtrl.}: array[TASK_MAX.int, uint16]
  keTasksReady {.wifiCtrl.}: bool

  # Memory allocator function pointers (set by platform at init)
  keAllocFunc* {.wifiCtrl.}: proc(size: uint32): pointer {.cdecl.}
  keFreeFunc* {.wifiCtrl.}: proc(p: pointer) {.cdecl.}
  keScheduleFunc* {.wifiCtrl.}: proc() {.cdecl.}
  keNotifyFunc* {.wifiCtrl.}: proc(ipcBit: uint32) {.cdecl.}
  keWaitFunc* {.wifiCtrl.}: proc(sem: pointer, timeout: int32): int32 {.cdecl.}

  # Platform callback table (from bl_init)
  platformOps* {.wifiCtrl.}: pointer
  platformIpcEnv* {.wifiCtrl.}: pointer
  platformIpcWaitCount* {.wifiCtrl.}: uint32
  # Global IPC wait counter — blob symbol `ipc_emb_counter` (4 bytes BSS).
  ipc_emb_counter* {.exportc.}: uint32

  # MM environment (68-byte struct from mm_env_init memset)
  # Layout from disassembly:
  #   offset 0x00: word 0  (config flags / rx_filter default = 0x7FFFFFDE)
  #   offset 0x04: word 1  (zero)
  #   offset 0x12: half 9  (zero = beacon state)
  #   offset 0x1A: half 13 (0x101 = version/config)
  #   offset 0x1C: word 7  (0x4E20 = 20000 = keep-alive interval in ticks)
  #   offset 0x20: word 8  (10 = keep-alive count limit)
  #   offset 0x34: word 13 (0xFA0 = 4000 = max AMPDU duration)
  mm_env* {.wifiCtrlExport.}: array[17, uint32]  # 68 bytes = 17 words
  mmBcnInitDone*: bool
  mmBcnStopping*: bool
  mmBcnGeneration: uint32
  mmBcnActiveUpdate: ptr MmBcnUpdateScope
  mmActiveVifCount*: uint8
  mmMonitorEnabled*: bool
  mmRxFilterMask*: uint32
  mmKeepAliveEnabled*: bool
  mmKeepAliveTimestamp*: uint32
  mmKeepAliveCounter*: uint32
  mmLastBeaconLogTime {.wifiCtrl.}: uint32
  mmTbttActive {.wifiCtrl.}: bool
  mmBeaconProbeEpochs {.wifiCtrl.}: array[MAX_VIFS, uint32]
  mmTrafficProbeEpochs {.wifiCtrl.}: array[MAX_VIFS, uint32]

  # MM timer list (sorted CoList of mm_timer entries)
  # Each entry layout: [0]=next ptr, [4]=callback ptr, [8]=env ptr, [12]=time
  mm_timer_list* {.wifiCtrlExport.}: CoList
  mmTimerRevision {.wifiCtrl.}: uint32
  mmTimerMutationTop {.wifiCtrl.}: ptr MmTimerMutation
  mmTimerScheduling {.wifiCtrl.}: bool

  # TX buffer management
  txBufferEnv* {.wifiFwBss.}: TxBufferDesc

  # TX control environment (92-byte struct from txl_cntrl_init memset)
  # Layout: per-AC struct (16 bytes each) x 5 ACs + global busy flag
  # Per-AC layout:
  #   offset 0: uint32 - first TX descriptor pointer
  #   offset 4: CoList (8 bytes) - pending frame list
  #   offset 12: uint16 - MAC HW descriptor address (half-word)
  #   offset 14: uint8 - busy flag
  #   offset 15: uint8 - padding
  txl_cntrl_env* {.wifiCtrlExport.}: array[23, uint32]  # 92 bytes = 23 words
  txlSeqRetained* {.exportc: "txl_seq_retained".}: uint16
  txlCntrlBusy*: uint16  # Global TX busy flag (from blob)
  txlAcPending*: array[NUM_TX_QUEUES, uint32]
  txlAcBusy*: array[NUM_TX_QUEUES, bool]
  txActiveFlush {.wifiCtrl.}: ptr TxFlushBatch
  txRecoveryPostponed {.wifiCtrl.}: CoList
  txResetActive {.wifiCtrl.}: bool
  txResetEpoch {.wifiCtrl.}: uint32
  txRetiringVifMask {.wifiCtrl.}: uint32
  txRetiringVifEpochs {.wifiCtrl.}: array[MAX_VIFS, uint32]
  ipcTxDispatchActive {.wifiCtrl.}: bool
  txActiveDmaOwner {.wifiCtrl.}: ptr TxDmaOwner
  txActiveTriggerOwner {.wifiCtrl.}: ptr TxDmaOwner
  txDmaRescan {.wifiCtrl.}: bool

  # TX confirm environment (40-byte struct = 5 CoLists)
  txl_cfm_env* {.wifiCtrlExport.}: array[10, uint32]  # 40 bytes = 10 words (5 CoLists of 8 bytes)
  txlCfmList*: CoList

  # Per-AC event bit for TX confirm (matches blob txl_cfm_evt_bit anchor table)
  txl_cfm_evt_bit* {.exportc.}: array[5, uint32] = [
    0x00004000'u32, 0x00008000, 0x00010000, 0x00020000, 0x00040000,
  ]

  # RX environment
  rxSwDescs* {.wifiFwBss.}: array[RX_BUFFER_POOL_SIZE, RxSwDesc]
  # Session identity for each DMA slot, outside the hardware descriptor layout.
  rxStationIdentities {.wifiCtrl.}: array[WifiRxRingSlots, RxStationIdentity]
  rxUploadEpochs {.wifiCtrl.}: array[WifiRxRingSlots, uint32]
  # Only DMA-owned frames need key history. Queued management messages copy the peer identity.
  rxHarvestKeyRevisions {.wifiCtrl.}: array[WifiRxRingSlots, uint64]
  rxCapturedChannels {.wifiCtrl.}: array[WifiRxRingSlots, bool]
  rxVifEpochs {.wifiCtrl.}: array[MAX_VIFS, uint32]
  rxMgtIdentities {.wifiCtrl.}: ptr KeMsgIdentity
  rxlControlActive {.wifiCtrl.}: bool
  rxInitializationEpoch {.wifiCtrl.}: uint32
  # Management receive state is separate from the eight data-TID counters.
  rxMgtReplayStates {.wifiCtrl.}: array[STA_INFO_TAB_ENTRIES + MAX_VIFS * 6, KeyReplayCounterView]
  rxMgtReplayValid {.wifiCtrl.}: array[STA_INFO_TAB_ENTRIES + MAX_VIFS * 6, bool]
  rxKeyRevision {.wifiCtrl.}: uint64 = 1
  rxKeyLastChanged {.wifiCtrl.}: array[STA_INFO_TAB_ENTRIES + MAX_VIFS * 6, uint64]

  # Keep the exported descriptor layouts. RX queue nodes are CPU-owned.
  rx_dma_hdrdesc* {.exportc, wifiRxDmaHd.}:
    array[WifiRxRingSlots * sizeof(RxHeaderHwDescView), uint8]
  rx_payload_desc* {.exportc, wifiRxDmaPd.}:
    array[WifiRxRingSlots * sizeof(RxPayloadHwDescView), uint8]
  rx_swdesc_tab* {.exportc, wifiRxQueue.}:
    array[WifiRxRingSlots * sizeof(RxSwTableDescView), uint8]
  rx_payload_desc_buffer* {.exportc, wifiRxDmaBuf.}:
    array[WifiRxRingSlots * sizeof(RxPayloadBufferView), uint8]

  # RX HW descriptor callback environment (from rxl_hwdesc.c).
  # The blob calls the function pointers at +20 and +24 directly in
  # rxl_hwdesc_init, rxl_mpdu_free, and rxu_swdesc_upload_evt.
  rxl_hwdesc_env* {.exportc.}: array[7, uint32]  # 28 bytes = 7 words
  # rxl_cntrl_env: RX lower control environment (28 bytes)
  rxl_cntrl_env* {.wifiCtrlExport.}: array[7, uint32]

  # Channel management environment (132-byte struct from chan_init memset).
  # Channel context storage is the separate 140-byte chan_ctxt_pool blob
  # COMMON symbol; chan_env itself holds lists, timers, callbacks, and state.
  chan_env* {.wifiCtrlExport.}: array[33, uint32]  # 132 bytes = 33 words
  mmRssiReportUs {.wifiCtrl.}: uint32  # Vendor mm.o:.bss.last_us, not part of chan_env.
  chanConflictCount*: uint32
  chanSlotConfigCycles: uint8  # Vendor config_lasting_cycle.1, separate from flags.
  cde_evt_tmr_msg* {.exportc.}: uint8
  sm_reconn_dominant_flag* {.exportc.}: uint32

  # Scan lower-MAC environment (exported as "scan_env", 24 bytes)
  # offset 10 (0x0A): abort request flag byte
  scan_env* {.wifiCtrlExport.}: ScanEnvObj
  scanDurationActive*: uint32
  scanDurationPassive*: uint32
  scanDurationJoinActive*: uint32
  scanChanIdx*: uint32
  scanProbeDelay*: uint32

  # Scan probe request IE buffer (236 bytes, COMMON symbol in blob).
  scan_probe_req_ie* {.exportc.}: ScanProbeReqIeObj

  # Scan-upper environment (exported as "scanu_env")
  scanu_env* {.wifiCtrlExport.}: ScanuEnvObj
  scanuCachedSsids {.wifiCtrl.}: array[SCANU_MAX_RESULT_ENTRIES, ScanuCachedSsid]
  scanuCachedChannels {.wifiCtrl.}: array[SCANU_MAX_RESULT_ENTRIES, ScanChannelEntry]
  scanuJoinHandler*: pointer  # Function pointer stored during scanu_init
  scanuResults*: array[MAX_SCAN_RESULTS, pointer]
  scanuResultCount*: uint32

  # Power save environment (ps_env is the C-exported 56-byte struct)
  psEnabled*: bool
  psMode*: uint8
  psPollPending*: bool
  psNullPending*: bool
  psTrafficStatus*: uint32

  # Power save environment struct matching blob layout (56 bytes = 14 words)
  # Exported as C symbol "ps_env" for blob ABI compatibility.
  # Layout (from disassembly):
  #   offset 0x00: word 0 (general flags / enabled)
  #   offset 0x04: word 1 (status flags; bit 2 = idle req pending)
  #   offset 0x08: word 2
  #   offset 0x0C: word 3
  #   offset 0x10: word 4 (ptr to ps_uapsd_timer_handle)
  #   ...
  #   offset 0x28: word 10 (ptr to ps_tx_null_timer_handle)
  #   ...up to offset 0x34 (word 13)
  ps_env* {.wifiCtrlExport.}: array[14, uint32]

  # Platform PS params (ps.o): 5 uint32 entries.
  # Blob hex: 40420f00 409c0000 02000000 06000000 10270000
  bl_ps_params* {.exportc.}: array[5, uint32] = [
    1000000'u32,  # 0x000F4240: traffic detection period
    40000'u32,    # 0x00009C40: default TIM activity period
    2'u32,        # traffic detection threshold
    6'u32,        # null-frame retry limit
    10000'u32,    # 0x00002710: TX-null timeout
  ]

  # Time domain environment (per-VIF: 44 bytes each, 2 VIFs)
  # td_env is the base; td_reset uses stride=44 to index per-VIF.
  td_env* {.wifiCtrlExport.}: array[22, uint32]  # 88 bytes = 22 words (2 * 44 bytes)
  # td_cfm_set_timer armed the VIF's detector during its td_timer_end.
  tdCfmArmed {.wifiCtrl.}: array[MAX_VIFS, bool]

  cfgApiEntries {.wifiCtrl.}: array[13, CfgApiElementEntryView]

  # ME environment (136-byte struct from me_init memset)
  me_env* {.wifiCtrlExport.}: array[34, uint32]  # 136 bytes = 34 words

  # rc.o's pool has one record per unicast peer. The broadcast slots do
  # not run rate control. Station entries point into this table at +324.
  sta_stats* {.wifiCtrlExport, align: 4.}:
    array[STA_MGMT_FREE_STAS * RC_STATS_SIZE, uint8]

  # The pinned rc.o starts its independent rate-control stream at one.
  rcPrngState* {.exportc: "rc_prng".}: uint32 = 1'u32
  rcTrialSerial {.wifiCtrl.}: array[5, uint32]
  txRateTrialTag {.wifiCtrl.}: array[
    (when defined(bl808WifiSplitTxSlots): hostIpc.WifiTxDmaRecordCount else: 4), uint32]
  # CPU-owned feedback metadata sits with the rate stats pool.
  rcRateSampleEpoch {.wifiCtrl.}: array[5, uint16]
  txRateSampleTag {.wifiCtrl.}: typeof(txRateTrialTag)

  # Private WEP IV seed from sta_mgmt.o's initialized `next` variable.
  staKeyPrngState: uint32 = 1
  # vif_mgmt.o has a distinct copy, also initialized to 1.
  vifKeyPrngState: uint32 = 1
  # sm.o owns a separate initialized stream for SA Query transaction IDs.
  smQueryPrngState: uint32 = 1

  # IPC environment (20-byte struct from ipc_emb_init memset)
  # Layout:
  #   offset 0x00: word 0  (general)
  #   offset 0x04: word 1  (status flags; bit 0 cleared by dma_int_handler_backup)
  #   offset 0x08: word 2
  #   offset 0x0C: word 3  (ptr callback 1)
  #   offset 0x10: word 4  (ptr callback 2)
  ipcEmbEnvStruct* {.exportc: "ipc_emb_env".}: array[5, uint32]  # 20 bytes = 5 words
  ipcEmbEnv*: pointer
  ipcEmbCallbacks*: array[5, pointer]

  # IPC shared memory: host writes current message fields here and triggers IRQ.
  # Layout (from blob ipc_emb_msg_evt disassembly):
  #   offset 0x04 (u16): msgId
  #   offset 0x06 (u8):  msgDst (task id)
  #   offset 0x07 (u8):  counter slot (embedded writes ipc_emb_env[0] here)
  #   offset 0x08 (u32): paramLen (payload size in bytes)
  #   offset 0x0C+:      payload
  # Total size is 0x24dc = 9436 bytes in blob.
  ipcSharedEnv* {.exportc: "ipc_shared_env", wifiMacDma.}: array[2359, uint32]  # 9436 bytes

  # Coexistence
  coexPtaAutoControl*: uint32 = high(uint32) # No previous state on first call
  coexPtaTimestamp*: uint32          # Timestamp of last state change
  pds_slept_time* {.exportc.}: uint32 # Time attributed to BLE
  pds_woken_time* {.exportc.}: uint32 # Time attributed to WiFi

  # SM state
  smConnecting*: bool
  smAuthRetryLimit*: uint8
  smReconnectTrigger*: bool

  # APM (AP Management) environment.
  # Byte-level layout (from disasm):
  #   offset 0:  pointer to current APM connect-info struct
  #   offset 4..15: additional APM state
  #   offset 16: pointer to beacon buffer (used by apm_bcn_set)
  #   offset 90: APM task instance number (set by apm_start_cfm)
  # Sized at 96 bytes to cover all accessed offsets (incl. apm_start_cfm offset 90).
  apm_env* {.wifiCtrlExport, align: 4.}: array[176, uint8]
  apmPendingAssociations: array[5, ApmPendingAssociation]
  apmPendingCancelMask: uint8
  apmStoppingVifs: uint8
  apmStartConfirmation: pointer
  apmStartBeaconMessage: pointer
  apmStartVifMessage: pointer
  apmStartRequest: pointer
  apmStartReply: pointer
  apmStartReplyId: uint16
  apmStartReplySource: uint8
  apmStartReplyPublished: bool
  apmStartSideEffects: bool
  apmRollbackActive: bool
  apmRollbackHaltPending: bool
  apmRollbackStatus: uint8
  apmStopActive: bool
  apmStopVifIdx: uint8
  apmStopRequest: pointer
  meControlCommand: pointer
  meControlReply: pointer
  meControlReplyReady: bool
  meControlExpectedId: uint16
  meControlFinalId: uint16
  meControlRequester: uint8
  mmTimIdentities {.wifiCtrl.}: ptr KeMsgIdentity
  staDeleteEpochs: array[STA_MGMT_FREE_STAS, uint32]
  mmStaAddInProgress: array[MAX_VIFS, bool]
  mmStaAddVifEpoch: array[MAX_VIFS, uint32]

  # Hostapd context pointer and enabled flag for embedded AP.
  hostapd_ctx* {.exportc.}: pointer
  hostapd_enabled* {.exportc.}: uint8

  # VIF management environment (20 bytes).
  # Byte-level layout:
  #   offset 0:  pointer to active VIF list head
  #   offset 8:  pointer to VIF list node pool
  #   offset 16: STA-mode VIF count
  #   offset 17: AP-mode VIF count
  #   offset 18: most-recent STA vifIdx
  vif_mgmt_env* {.wifiCtrlExport, align: 4.}: array[20, uint8]

  # Station info table (7 entries, STA_ENTRY_SIZE=368 bytes each)
  # Exported as C symbol "sta_info_tab" for blob ABI compatibility.
  # Blob sta_info_tab is 2576 bytes = 7 * 368. Entries 0..4 are the normal
  # free STA pool; entries 5 and 6 are the two broadcast STA slots.
  sta_info_tab* {.wifiCtrlExport, align: 4.}: array[STA_INFO_TAB_ENTRIES * STA_ENTRY_SIZE, uint8]

  # VIF info table (MAX_VIFS=2 entries, VIF_ENTRY_SIZE=1504 bytes each)
  # Exported as C symbol "vif_info_tab" for blob ABI compatibility.
  vif_info_tab* {.wifiCtrlExport, align: 4.}: array[MAX_VIFS * VIF_ENTRY_SIZE, uint8]

  # SM environment (connection manager state).
  # Byte-level layout (from disasm):
  #   offset 0:  pointer to current connect-info struct
  #   offset 44: uint8  connection state (2 = WPS mode)
  # Sized at 48 bytes to cover all accessed offsets.
  sm_env* {.wifiCtrlExport, align: 4.}: array[56, uint8]
  assocSecIeStore* {.wifiCtrl.}: array[MAX_VIFS, array[255, uint8]]

  # WPS callback pointer.  Points to callback struct:
  #   [0]=ptr, ..., [8]=wps_sta_add_cb function ptr.
  # NULL when WPS is not active.
  wps_cbs* {.exportc.}: pointer

  # WPA callback pointer.  Points to callback struct:
  #   ..., [12]=key_write_cb function ptr.
  wpa_cbs* {.exportc.}: pointer

  # Platform operations function table (set by bl_init).
  # Byte-level access; offset 204 = log function pointer.
  g_bl_ops_funcs* {.importc: "g_bl_ops_funcs", header: "bl_os_adapter.h".}: BlOpsFuncs

  # Nap hook linked list head pointer (each entry: [0]=next, [4]=callback).
  napHookListHead*: pointer

  # Sleep/nap scheduling state.
  napScheduleState*: uint32   # current nap VIF state for sleep scheduling
  napSleepActive*: uint8      # sleep-active flag (non-zero = sleep management active)
  napSleepListPtr*: pointer   # associated list pointer (at napSleepActive+4 in blob)

  # Debug / assert environment (40 bytes).
  # Layout from blob (base at 0x24b08180 in linked binary):
  #   offset 0:  uint32 - assert type (0=ERR, 1=WARN, 2=REC)
  #   offset 4:  pointer - file/condition string
  #   offset 8:  uint32 - saved register / backtrace word 0
  #   offset 12: uint32 - saved register / backtrace word 1
  #   offset 16: uint32 - saved register / backtrace word 2
  #   offset 20: uint32 - saved register / backtrace word 3
  #   offset 24: uint32 - saved register / backtrace word 4
  #   offset 28: uint32 - saved register / backtrace word 5
  #   offset 32: uint32 - saved register / backtrace word 6
  #   offset 36: uint32 - saved register / backtrace word 7
  dbg_assert_block* {.exportc.}: array[10, uint32]

  # Interrupt controller handler table.
  # Indexed by IRQ source from MAC_PL_IRQ_HANDLER register.
  # Each entry is a function pointer (ISR callback).
  intc_handler_tab* {.wifiCtrlExport.}: array[64, pointer]

  # BL60x firmware MPDU environment.
  # Layout (from disassembly of bl60x_firmwre_mpdu_free):
  #   offset 20: function pointer - pre-free callback (txl notification)
  #   offset 24: function pointer - post-free callback (rxl notification)
  bl60x_fw_env* {.exportc.}: array[8, uint32]  # 32 bytes = 8 words
  bl_env* {.exportc.}: array[2, uint32]  # 8 bytes (bl_env from blob)
  bam_env* {.wifiCtrlExport, align: 4.}: array[96, uint8]        # blob: 96 bytes
  mm_timer_env* {.exportc.}: array[8, uint8]    # blob: 8 bytes
  rx_hwdesc_env* {.exportc, align: 4.}: array[8, uint8]   # blob: 8 bytes (distinct from rxl_hwdesc_env)
  # Blob C globals absent from earlier Nim — declared as exportc so that
  # code relocations to these symbols resolve to the right memory:
  chan_ctxt_pool* {.wifiCtrlExport, align: 4.}: array[140, uint8]  # 5 × 28-byte contexts
  bcn_dwnld_desc* {.exportc, wifiMacDma.}: array[16, uint8]
  scanu_add_ie* {.exportc.}: array[216, uint8]
  # Config TLV scratch storage is not DMA descriptor memory. Keep it out of the
  # uncached WiFi descriptor BSS so TX/RX descriptor anchors match the vendor path.
  cfg_start_req_u_tlv_t* {.wifiCtrlExport.}: array[12, uint8]
  txl_frame_buf_ctrl* {.exportc, wifiMacDma.}: array[240, uint8]
  txl_frame_hwdesc_cfms* {.exportc, wifiMacDma.}: array[80, uint8]
  txl_frame_hwdesc_pool* {.exportc, wifiMacDma.}: array[288, uint8]
  txl_frame_pool* {.exportc, wifiMacDma.}: array[3440, uint8]
  # Private txl_frame.o descriptor array (.LANCHOR0 in the vendor object):
  # 4 descriptors * 220 bytes. These list nodes are what txl_frame_env holds.
  txl_frame_desc_storage {.align: 4.}: array[4 * 220, uint8]
  txFrameIdentities {.wifiCtrl.}: array[4, TxFrameIdentity]
  txFrameGeneration {.wifiCtrl.}: uint32
  txActiveFrameCallback {.wifiCtrl.}: ptr TxFrameCallbackScope
  txl_buffer_control_desc* {.exportc, wifiMacDma.}: array[300, uint8]
  txl_buffer_env* {.wifiCtrlExport, align: 4.}: array[220, uint8]
  fw_nap_chain* {.exportc.}: array[3, uint32]  # 12 bytes
  fw_nap_chain_ptr {.exportc: "fw_nap_chain_ptr".}: pointer  # BSS pointer to fw_nap_chain

  # RXL environment for MPDU tracking.
  # offset 20: uint32 - pending MPDU count
  rxl_mpdu_env* {.exportc.}: array[8, uint32]  # 32 bytes

  # Channel env timer target (for chan_ctxt_get_remaining_time_ms).
  chanEnvTimerTarget*: uint32

  # Beacon TX descriptor pools (used by mm_bcn_init_vif and mm_bcn_transmit).
  # txl_bcn_pool: main beacon frame descriptor pool (passed to txl_frame_init_desc)
  txl_bcn_pool* {.exportc, wifiMacDma.}: array[860, uint8]
  # txl_bcn_hwdesc_pool: beacon HW descriptor pool
  txl_bcn_hwdesc_pool* {.exportc, wifiMacDma.}: array[72, uint8]
  # txl_bcn_hwdesc_cfms: beacon HW descriptor confirmation pool (20 bytes
  # per blob nm output, not a single pointer).
  txl_bcn_hwdesc_cfms* {.exportc, wifiMacDma.}: array[20, uint8]
  # txl_bcn_buf_ctrl: beacon buffer control descriptor
  txl_bcn_buf_ctrl* {.exportc, wifiMacDma.}: array[60, uint8]
  # txl_bcn_end_desc: beacon end descriptor (24+ bytes, used as linked list node)
  txl_bcn_end_desc* {.exportc, wifiMacDma.}: array[20, uint8]
  # txl_tim_desc: TIM update descriptor (20+ bytes)
  txl_tim_desc* {.exportc, wifiMacDma.}: array[40, uint8]
  # txl_tim_ie_pool: TIM IE data pool (contains TIM IE bytes)
  txl_tim_ie_pool* {.exportc, wifiMacDma.}: array[6, uint8]
  # 251 bitmap bytes plus the vendor's padding byte for initialization.
  txl_tim_bitmap_pool* {.exportc, wifiMacDma.}: array[252, uint8]
  # txl_buffer_control_desc_bcmc: broadcast/multicast TX buffer control descriptor
  txl_buffer_control_desc_bcmc* {.exportc, wifiMacDma.}: array[120, uint8]
  # txl_buffer_control_24G: 2.4GHz TX buffer control (60 bytes = 0x3C)
  txl_buffer_control_24G* {.exportc, wifiMacDma.}: array[15, uint32]
  # mm_bcn_env: beacon management environment struct
  # Layout: [0]=ptr(list head), [4]=pending count, [8]=flag, [9]=defer,
  #         [12]=CoList(tim update queue), ...
  mm_bcn_env* {.wifiCtrlExport, align: 4.}: array[20, uint8]  # blob: 20 bytes (not 32)
  # txl_frame_env: TX frame descriptor environment
  txl_frame_env* {.wifiCtrlExport, align: 4.}: array[20, uint8]  # blob: 20 bytes
  # sta_info_env: STA info free list (CoList)
  sta_info_env* {.exportc.}: CoList
  # ke_env: kernel event environment (first word = event bitmap, at offset 28 = bcn PS flags)
  ke_env* {.wifiCtrlExport, align: 4.}: array[36, uint8]  # blob: 36 bytes
  # TBTT aging countdown static variables (used by mm_tbtt_evt)
  mmTbttAgingCount0*: uint8 = 2   # .LANCHOR0: aging period counter
  mmTbttAgingCount1*: uint8 = 10  # .LANCHOR1: second aging counter

# Keep the native Nim and C names for the same rate-control records.
template rcStaStatsPool*: untyped = sta_stats
{.emit: """asm(".globl rc_ss\n.set rc_ss, sta_stats");""".}

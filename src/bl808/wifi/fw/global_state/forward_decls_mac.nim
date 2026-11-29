proc sm_assoc_req_send_pre*() {.exportc, cdecl.}
proc sm_send_next_bss_param*() {.exportc, cdecl.}
proc me_build_capability*(param: pointer): uint16 {.exportc, cdecl, raises: [].}
proc txl_frame_push_force*(param: pointer, ac: uint8) {.exportc, cdecl.}
proc txl_transmit_trigger*() {.exportc, cdecl, raises: [].}
proc txl_cntrl_clear_ac*(ac: uint8): bool {.exportc, cdecl.}
proc apm_send_next_bss_param*(param: pointer) {.exportc, cdecl, raises: [].}
proc apm_embedded_enabled*(vifEntry: pointer): bool {.exportc, cdecl, noinline, raises: [].}
proc me_add_ie_customer*(buf: pointer, ieData: pointer = nil,
                         length: uint32 = 0): uint32 {.exportc, cdecl, raises: [].}
proc apm_bcn_set*(param: pointer) {.exportc, cdecl.}
proc vif_mgmt_get_first_ap_inf*(): pointer {.exportc, cdecl, raises: [].}
proc sm_handle_connection*(vifIdx: uint8, status: uint16, callbackCtx: pointer, failureFn: pointer) {.exportc, cdecl.}
proc sm_connect_ind*(statusCode: uint16, reasonCode: uint16) {.exportc, cdecl, noinline.}
proc sm_deauth_send*() {.exportc, cdecl.}
proc sm_get_bss_params*(selectedBssResultOut: ptr pointer, selectedBssChannelOut: ptr pointer) {.exportc, cdecl.}
proc sm_scan_bss*(bssid: pointer, ssid: pointer, chanInfo: pointer) {.exportc, cdecl.}
proc sm_join_bss*(bssid: pointer, ssid: pointer, joinInfo: pointer, flag: bool) {.exportc, cdecl.}
proc sm_auth_handler*(param: pointer) {.exportc, cdecl, noinline.}
proc me_beacon_check*(vifIdx: uint8, frameLength: uint16, frame: pointer) {.exportc, cdecl.}
proc mmBcnApplyUpdate(request: pointer; callbackIrq: uint32): pointer
proc rc_update_bw_nss_max*(staIdx: uint8, maxBandwidth: uint8, maxNss: uint8) {.exportc, cdecl, raises: [].}
proc me_build_deauthenticate*(buf: pointer, reason: uint16): uint32 {.exportc, cdecl, noinline, raises: [].}
proc me_build_beacon*(buf: pointer, vifIdx: uint8, lenOut: ptr uint16,
                     flagsOut: ptr uint8, hiddenSsid: uint8): uint32 {.exportc, cdecl, raises: [].}
proc me_build_authenticate*(buf: pointer, authAlgo: uint16, authSeq: uint16,
    statusCode: uint16, challengeText: pointer): uint32 {.exportc, cdecl, noinline, raises: [].}
proc me_build_associate_rsp_impl(buf: pointer, vifIdx: uint8,
    statusCode: uint16, staRequest: pointer): uint32 {.exportc: "me_build_associate_rsp", cdecl, raises: [].}
proc me_build_associate_rsp*(buf: pointer, vifIdx: uint8,
    statusCode: uint16, staRequest: pointer): uint32 {.inline.} =
  me_build_associate_rsp_impl(buf, vifIdx, statusCode, staRequest)
proc me_build_sae_authenticate*(buf: pointer, authAlgo: uint16, authSeq: uint16, statusCode: uint16, vifIdx: uint32): uint32 {.exportc, cdecl.}
proc me_build_probe_rsp*(buf: pointer, vifIdx: uint8,
    lenOut: ptr uint16): uint32 {.exportc, cdecl, raises: [].}
proc meBuildProbeResponse(buf: pointer; vifIdx: uint8; capacity: uint32;
                          lenOut: ptr uint16; countryAt: ptr uint16 = nil): uint32 {.raises: [].}
proc writeWmmParameterIe(ieBuf: pointer; vif: ptr VifChannelView): pointer {.raises: [].}
proc vif_mgmt_entry_init*(vifEntry: pointer): bool {.exportc, cdecl.}
proc vif_mgmt_bcn_to_prog*(vifEntry: pointer) {.exportc, cdecl, raises: [].}
proc vif_mgmt_bcn_to_evt*(vifEntry: pointer) {.exportc, cdecl, raises: [].}

# Forward declarations for channel management helpers
proc chan_distribute_slots*() {.exportc, cdecl, raises: [].}
proc chan_tbtt_insert*(tbttNode: pointer) {.exportc, cdecl, raises: [].}
proc scanu_cached_scanresult_clear*() {.exportc, cdecl, raises: [].}
proc chan_update_tx_power*(ctxt: pointer) {.exportc, cdecl, raises: [].}
proc vif_mgmt_send_postponed_frame*(vifEntry: pointer) {.exportc, cdecl.}
proc rxl_timer_int_handler*() {.exportc, cdecl, raises: [].}
proc rxl_cntrl_evt*() {.exportc, cdecl.}
proc scanu_scan_next*() {.exportc, cdecl.}
proc chan_tbtt_schedule*(tbttEntry: pointer) {.exportc, cdecl, raises: [].}
proc chanTimerInvalidate(timer: pointer = nil) {.raises: [].}
proc chanTimerArming(timer: pointer) {.raises: [].}
proc chanTimerPublished(timer: pointer) {.raises: [].}
proc chanTimerCapture(timer: pointer): uint32 {.raises: [].}
proc chanTimerDispatch(timer, callback, argument: pointer; serial: uint32): bool
proc chan_upd_ctxt_status*(chanCtxtPtr: pointer, newStatus: uint8) {.exportc, cdecl, raises: [].}
proc scan_send_cancel_cfm*(status: uint8, destId: uint8)
    {.exportc, cdecl, noinline, raises: [].}
proc chan_goto_idle_cb*() {.exportc, cdecl.}
proc chan_sta_tx_cfm*(param: pointer, status: uint32) {.exportc, cdecl.}
proc chan_ap_tx_cfm*(param: pointer, status: uint32) {.exportc, cdecl.}
proc chan_switch_start*(chanCtxt: pointer) {.exportc, cdecl, raises: [].}
proc chanSwitchForget(header: pointer): bool {.raises: [].}
proc chanSwitchReset() {.raises: [].}
proc chanSwitchRetire(target: pointer) {.raises: [].}
proc chanSwitchSerial(): uint32 {.raises: [].}
proc chanSwitchFinish(arrived: bool) {.raises: [].}
proc chanHomeWakeRequest(vifEntry: pointer; home: uint8)
proc chanUpdateStorageLength(id: uint16; destination: uint8; length: uint32): uint32 {.raises: [].}
proc chanUpdateRegister(header: ptr KeMsgHdr) {.raises: [].}
proc chanUpdateCaptureMessage(header: ptr KeMsgHdr) {.raises: [].}
proc chanUpdateForget(header: pointer) {.raises: [].}
proc chanUpdateAdmit(request: pointer): bool {.raises: [].}
proc chanBcnRequestAllocate(identity: MmVifIdentity; lease: ChanCtxtLease;
                           channel: ChanCtxtDefView; interval, resetEpoch: uint32): pointer {.raises: [].}
proc chanBcnRequestPublish(p: pointer): bool {.raises: [].}
proc chanBcnRequestPrune() {.raises: [].}
proc chanBcnRequestAdmit(p: pointer): bool {.raises: [].}
proc chanBcnRequestClaim(p: pointer; taskId: uint8): bool {.raises: [].}
proc chanBcnRequestFinish(p: pointer; status: uint8) {.raises: [].}
proc chanBcnRequestForget(header: pointer) {.raises: [].}
proc chanBcnRequestReset() {.raises: [].}
proc chan_get_next_chan*(): pointer {.exportc, cdecl, raises: [].}
proc chan_conn_less_delay_prog*() {.exportc, cdecl, raises: [].}
proc mm_force_idle_req*(): bool {.exportc, cdecl, discardable.}
proc mm_back_to_host_idle*() {.exportc, cdecl, raises: [].}
proc phy_mdm_isr*() {.exportc, cdecl, raises: [].}
proc phy_rc_isr*() {.exportc, cdecl.}
proc intc_spurious*() {.exportc, cdecl, raises: [].}

# Forward declarations for security/station management helpers called before definition
proc mmDeleteSecurityKey(keyIdx: uint8): bool
proc mmDeleteSecurityAddress(staIdx: uint8): bool {.raises: [].}
proc mm_sec_machwkey_del*(keyIdx: uint8) {.exportc, cdecl.}
proc mm_sec_machwaddr_del*(staIdx: uint8) {.exportc, cdecl, raises: [].}
proc apm_tx_int_ps_clear*(vifEntry: pointer, staIdx: uint8) {.exportc, cdecl.}
proc vif_mgmt_del_key*(vifEntry: pointer, keySlot: uint8) {.exportc, cdecl, noinline, raises: [].}
proc sta_mgmt_del_key*(staEntry: pointer) {.exportc, cdecl, raises: [].}
proc apm_send_mlme*(vifEntry: pointer, frameType: uint16, destAddr: pointer, callback: pointer, callbackArg: pointer, extraParam: pointer) {.exportc, cdecl.}
proc apm_sta_add*(staIdx: uint8): uint8 {.exportc, cdecl, raises: [].}
proc aidListDelete(macAddr: pointer) {.exportc: "aid_list_delete", cdecl, noinline.}
proc apmCancelPendingForVif(vifIdx: uint8)
proc apmPrepareStartReplies(): bool {.raises: [].}
proc apmSendStartRequest(request: pointer) {.raises: [].}
proc apmTakeStartReply(request: pointer, id: uint16, length: uint32): pointer {.raises: [].}
proc apmConsumeStartReply(reply: pointer): bool {.raises: [].}
proc apmStartPendingForVif(vifIdx: uint8): bool {.raises: [].}
proc apmVifRunning(vifIdx: uint8): bool {.raises: [].}
proc apmContinueStartRollback()
proc apmResumeHaltRollback()
proc apm_start_cfm*(param: pointer) {.exportc, cdecl.}
proc apmPrepareVifRemoval(vifIdx: uint8): bool
proc meTakeControlReply(request: pointer, id: uint16, length: uint32): pointer {.raises: [].}
proc meControlReset() {.raises: [].}
proc smActivationStart(vif, station: uint8; aid: uint16; notifyWps: bool)
proc smActivationConfirmed()
proc smActivationCancel()
proc smActivationNotifyCurrent(): bool
proc smActivationConsumeSuccess(station: uint8): bool {.raises: [].}
proc smAwaits(request: pointer): bool {.raises: [].}
proc scanDwellPost(id: uint16) {.raises: [].}
proc scanRelease(failed = false) {.raises: [].}
proc scanuAbandon() {.raises: [].}
proc smTakeReply(request: pointer; id: uint16): pointer {.raises: [].}
proc txlRebasePostponedLeases() {.raises: [].}
proc smSaQueryQueueTimeout(serial: uint32) {.raises: [].}
proc smSaQueryBeginReset(): bool {.raises: [].}
proc smSaQueryEndReset(previous: bool) {.raises: [].}

template smSaQueryResetScope() =
  let previousSaQueryReset = smSaQueryBeginReset()
  defer: smSaQueryEndReset(previousSaQueryReset)

proc smBssBegin()
proc smBssNext()
proc smBssCancel() {.raises: [].}
proc smDeferredCancel() {.raises: [].}
proc smDeferredPublish(vifEntry: pointer) {.raises: [].}
proc smDeferredDispatch(payload: pointer): cint
proc smDisconnectStorageLength(id: uint16; destination: uint8; length: uint32): uint32 {.raises: [].}
proc smDisconnectRegister(header: ptr KeMsgHdr) {.raises: [].}
proc smDisconnectForget(header: pointer) {.raises: [].}
proc smDisconnectStamp(header: ptr KeMsgHdr) {.raises: [].}
proc chanForceIdle(): bool
proc smJoinPeer(vifIdx: uint8; station: var uint8; peer: var MacAddrView): bool {.raises: [].}
proc smAuthRecordResponse(stamp: uint32; algorithm: uint8; txSequence: uint16): bool {.raises: [].}
proc smAuthCancelResponse(stamp: uint32) {.raises: [].}
proc smAuthResponseMatches(algorithm, responseSequence: uint16): bool {.raises: [].}
proc smAuthConsumeResponse(algorithm, responseSequence: uint16): bool {.raises: [].}
proc smTxFits(frame: pointer; buffer: pointer; length: uint32): bool {.raises: [].}
proc meBuildSaeAuthenticate(buf: pointer; authAlgo, authSeq, statusCode: uint16;
                            vifIdx: uint32; frame: pointer;
                            peerOverride: pointer = nil;
                            ownOverride: pointer = nil): uint32
proc meBuildAssociateReq(buf, assocInfo, reassocBssid, capParam, cursorOut,
                        bodyLenOut, connInfo: pointer; frame: pointer): uint32 {.raises: [].}
proc txl_frame_try_push_force(param: pointer; ac: uint8): uint8
proc smCleanupCancel() {.raises: [].}
proc smAbandon()
proc smCleanupBegin(vifEntry: pointer; indication: pointer = nil;
                    disconnected = false; status = 0'u16; reason = 0'u16): bool
proc psCancel() {.raises: [].}
proc psDwellBegin() {.raises: [].}
proc psDwellEnd() {.raises: [].}
proc psAwake(): bool {.raises: [].}
proc mm_sta_del*(staIdx: uint8) {.exportc, cdecl.}
proc staMgmtBeginRemoval(staIdx: uint8; owner: var StaQueueIdentity): pointer
proc staMgmtFinishRemoval(owner: StaQueueIdentity): bool {.discardable.}
proc staRemovalCurrent(owner: StaQueueIdentity): bool {.raises: [].}
proc staMgmtResetEntry(owner: StaQueueIdentity; requireRetired: bool): bool
proc staReleasePostponed(identity: StaQueueIdentity;
                        flag, callbackIrqState: uint32): uint32
proc txlHaltStationQueues(staIdx: uint8; selected: var uint8): bool {.raises: [].}
proc txlHaltVifQueues(vifIdx: uint8; selected: var uint8): bool {.raises: [].}
proc txl_retire_station(staIdx: uint8; selected: uint8)
proc txl_retire_vif(vifIdx: uint8; selected: uint8)
proc txuCancelFrame(param: pointer; ac: uint8) {.raises: [].}
proc txlInvalidateDmaFrame(desc: pointer) {.raises: [].}
proc txlInvalidateDmaAc(ac: uint8) {.raises: [].}
proc txlInvalidateDmaVif(vif: uint8) {.raises: [].}
proc txlInvalidateDmaStation(station: uint8) {.raises: [].}
proc txlInvalidateDmaAll() {.raises: [].}
proc txlInvalidateDmaPool() {.raises: [].}
proc txlResetting(): bool {.inline, raises: [].}
proc txlVifIsRetiring(vifIdx: uint8): bool {.raises: [].}
proc txlFrameSessionCurrent(desc: ptr HostTxDescView): bool {.raises: [].}
proc txlFrameLeaseToken(desc: ptr HostTxDescView): uint32 {.raises: [].}
proc txlFrameLeaseMatches(desc: ptr HostTxDescView; generation: uint32): bool {.raises: [].}
proc txlFramePreparationCurrent(desc: ptr HostTxDescView;
    identity {.byref.}: TxSessionIdentity; generation: uint32): bool
proc txlFrameCallbackCurrent(resetEpoch: uint32 = txResetEpoch): bool {.raises: [].}
proc staDeleteEpoch(staIdx: uint8): uint32 {.raises: [].}
proc staDeleteIsCurrent(staIdx: uint8, epoch: uint32): bool {.raises: [].}
proc staPostponedOwner(staEntry: pointer): StaQueueIdentity {.raises: [].}
proc staPostponedOwnerCurrent(identity {.byref.}: StaQueueIdentity): bool {.raises: [].}
proc staPostponedListValid(queue: ptr CoList): bool {.raises: [].}
proc txlDrainRetiredPostponed(queue: ptr CoList)
proc txlFlushScopeExit(previous: ptr TxFlushBatch) {.raises: [].}
proc rxForgetStation(header: pointer) {.raises: [].}
proc rxInvalidateVif(vifIdx: uint8): bool
proc rxInvalidateQuiescentVif(vifIdx: uint8; selected: uint8)
proc rxMgtMessageCurrent(header: pointer; protection: ptr RxMgtProtection = nil): bool {.raises: [].}
proc rxMgtForget(header: pointer) {.raises: [].}
proc rxCaptureFrameHeader(header, vifEntry, staEntry: pointer): RxFrameIdentity {.raises: [].}
proc rxFrameCurrent(identity {.byref.}: RxFrameIdentity): bool {.raises: [].}
proc apm_sta_fw_delete*(staIdx: uint8, statusCode, reasonCode: uint16) {.exportc, cdecl.}
# Forward declarations for station/beacon management helpers
proc sta_mgmt_entry_init*(staEntry: pointer) {.exportc, cdecl.}
proc sta_mgmt_postponed_desc_release*(staEntry: pointer, flag: uint32): uint32 {.exportc, cdecl.}
proc sta_mgmt_aging_postponed_desc*(staEntry: pointer, maxCount: uint32): uint32 {.exportc, cdecl.}
proc sta_mgmt_send_postponed_frame*(vifEntry: pointer, staEntry: pointer, maxCount: uint32): uint32 {.exportc, cdecl.}
proc vif_mgmt_bcn_recv*(vifEntry: pointer) {.exportc, cdecl, raises: [].}
proc ps_check_beacon*(rxHdr: pointer, unused: uint32, vifEntry: pointer) {.exportc, cdecl.}
proc mm_bcn_transmitted*(vifEntry: pointer) {.exportc, cdecl.}
proc mm_active*() {.exportc, cdecl, raises: [].}
proc td_start*(vifIdx: uint8) {.exportc, cdecl, raises: [].}
proc mm_bcn_init_vif*(vifEntry: pointer) {.exportc, cdecl, raises: [].}
proc mm_bcn_stop*(vifEntry: pointer): bool {.exportc, cdecl.}
proc mm_bcn_flush_updates*(notify: bool) {.exportc, cdecl, raises: [].}
proc mmBeaconPoolIdle(): bool {.raises: [].}
proc mmBeaconChangeConfirm(header: ptr KeMsgHdr, status: uint8) {.raises: [].}
proc mm_hw_ap_info_set*(vifIdx: uint8) {.exportc, cdecl, raises: [].}
proc mm_hw_info_set*(macAddr: pointer) {.exportc, cdecl, raises: [].}
proc txl_cntrl_halt_ac*(ac: uint8): bool {.exportc, cdecl, raises: [].}
proc txl_cntrl_flush_ac*(ac: uint8, flushMask: uint32) {.exportc, cdecl.}
proc txl_cntrl_clear_bcn_ac*(): bool {.exportc, cdecl.}
proc txl_cntrl_tx_check*(vifEntry: pointer): bool {.exportc, cdecl, raises: [].}
proc rxl_reset*(): bool {.exportc, cdecl, discardable.}
proc txl_reset*(): bool {.exportc, cdecl, discardable.}
proc chan_tbtt_switch_update*(vifEntry: pointer, tbttTime: uint32) {.exportc, cdecl, raises: [].}
proc chan_is_on_channel*(vifEntry: pointer): bool {.exportc, cdecl, noinline, raises: [].}
proc chan_get_dominant_chan*(): pointer {.exportc, cdecl, noinline, raises: [].}
proc chan_pre_switch_channel*() {.exportc, cdecl.}
proc ps_check_tbtt*(vifEntry: pointer) {.exportc, cdecl, raises: [].}
proc mm_bcn_transmit*(vifIdx: uint8) {.exportc, cdecl.}
proc chan_is_on_operational_channel*(vifEntry: pointer): bool {.exportc, cdecl, noinline, raises: [].}
proc phy_get_channel_raw*(info: pointer, index: uint8)
    {.exportc: "phy_get_channel", cdecl, raises: [].}
proc mm_rx_filter_set*() {.exportc, cdecl, raises: [].}
proc apm_tx_int_ps_check*(txDesc: pointer): bool {.exportc, cdecl, raises: [].}
proc apm_tx_int_ps_get_postpone*(vifEntry: pointer, staEntry: pointer, postponeFlag: ptr uint32): pointer {.exportc, cdecl.}
proc txl_frame_send_null_frame*(staIdx: uint8, cfmCallback: pointer, cfmArg: uint32): uint8 {.exportc, cdecl, discardable.}
proc txl_frame_send_qosnull_frame*(staIdx: uint8, qosCtrl: uint16,
  cfmCallback: pointer, cfmArg: uint32): uint8 {.exportc, cdecl, discardable.}
proc txlDiscardFrame(param: pointer) {.noinline, raises: [].}
proc txl_frame_release*(param: pointer; doCallback: bool) {.exportc, cdecl.}
# A caller that discards an internal frame has no completion to capture.
template txl_frame_release(param: pointer; doCallback: static[bool]) =
  when doCallback:
    let withCallback: bool = doCallback
    txl_frame_release(param, withCallback)
  else:
    txlDiscardFrame(param)

proc txl_int_fake_transfer*(txDesc: pointer, queueIdx: uint32) {.exportc, cdecl, raises: [].}
proc txl_payload_handle_backup*(param: pointer) {.exportc, cdecl, raises: [].}
proc txl_machdr_format*(param: pointer) {.exportc, cdecl, raises: [].}
proc txu_cntrl_tkip_mic_append*(txdesc: pointer) {.exportc, cdecl, raises: [].}
proc txl_frame_init_desc*(desc: pointer, linkDesc: pointer, hwDesc: pointer, payloadDesc: pointer) {.exportc, cdecl, raises: [].}
proc txl_frame_cfm*(param: pointer) {.exportc, cdecl, raises: [].}
proc txl_frame_evt*() {.exportc, cdecl.}
proc ps_check_tx_frame*(staIdx: uint8, txTid: uint8): bool {.exportc, cdecl.}

# Forward declarations for init sub-functions called from mm_init and others
proc ke_task_init*() {.exportc, cdecl, raises: [].}
proc mm_env_init*() {.exportc, cdecl, raises: [].}
proc mm_env_max_ampdu_duration_set*(duration: uint32) {.exportc, cdecl, raises: [].}
proc vif_mgmt_init*(): bool {.exportc, cdecl.}
proc td_init*() {.exportc, cdecl, raises: [].}
proc ps_init*() {.exportc, cdecl, raises: [].}
proc chan_init*() {.exportc, cdecl, raises: [].}
proc scan_init*() {.exportc, cdecl, raises: [].}
proc sta_mgmt_init*() {.exportc, cdecl.}
proc mm_bcn_init*() {.exportc, cdecl, raises: [].}
proc mm_timer_init*() {.exportc, cdecl, raises: [].}
proc mmTimerSetLocked(timer: pointer; targetTime, saved: uint32) {.raises: [].}
proc mmTimerActiveDelivery(timer: pointer): ptr MmTimerMutation {.inline, raises: [].}
proc mm_timer_set*(timer: pointer, targetTime: uint32) {.exportc, cdecl, raises: [].}
proc mm_timer_clear*(timer: pointer) {.exportc, cdecl, raises: [].}
proc mm_timer_schedule*() {.exportc, cdecl.}
proc txl_frame_init*(preservePostponed: uint32) {.exportc, cdecl, raises: [].}
proc txu_cntrl_cfm*(param: pointer) {.exportc, cdecl, raises: [].}
proc ipc_emb_txcfm*(desc: pointer) {.exportc, cdecl, raises: [].}
proc ipc_emb_txcfm_ind*(acBit: uint32 = 0) {.exportc, cdecl, noinline, raises: [].}
proc txl_cntrl_init*() {.exportc, cdecl, raises: [].}
proc txl_cntrl_env_dump*() {.exportc, cdecl, noinline.}
proc txl_frame_dump*() {.exportc, cdecl, noinline.}
proc rxl_hwdesc_dump*() {.exportc, cdecl, noinline.}
proc txl_cfm_dump*() {.exportc, cdecl, noinline.}
proc rxl_cntrl_dump*() {.exportc, cdecl, noinline.}
proc ipc_emb_dump*() {.exportc, cdecl, noinline, raises: [].}
proc coex_dump_wifi*() {.exportc, cdecl.}
proc coex_dump_pta*() {.exportc, cdecl.}
proc bugkiller_fw_task_dump*() {.exportc, cdecl.}
proc puts_space*(buf: pointer, count: cint): pointer {.exportc: "_puts_space", cdecl, discardable, raises: [].}
proc txl_cfm_init*() {.exportc, cdecl, raises: [].}
proc txl_buffer_reinit*() {.exportc, cdecl, raises: [].}
proc txl_hwdesc_reset*() {.exportc, cdecl, noinline, raises: [].}
proc txl_buffer_init*() {.exportc, cdecl, raises: [].}
proc txl_hwdesc_init*() {.exportc, cdecl, noinline, raises: [].}
proc rxl_init*(): bool {.exportc, cdecl, discardable.}
proc rxu_cntrl_init*() {.exportc, cdecl, raises: [].}
proc hal_machw_init*(): bool {.exportc, cdecl, discardable.}
proc hal_machw_reset*(): bool {.exportc, cdecl, discardable, raises: [].}
proc hal_machw_disable_int*() {.exportc, cdecl, raises: [].}
proc td_reset*(vifIdx: uint8) {.exportc, cdecl, raises: [].}
# CRC utility functions (external, used by mm_check_beacon for beacon change detection)
proc utils_crc32_stream_init*(state: pointer) {.importc, cdecl.}
proc utils_crc32_stream_feed_block*(state: pointer, data: pointer, len: uint32) {.importc, cdecl.}
proc utils_crc32_stream_results*(state: pointer): uint32 {.importc, cdecl.}
# External host message handler (called by ke_msg_send for API tasks)
proc bl_rx_e2a_handler*(msgPtr: pointer) {.importc, cdecl.}
# Platform PM functions (external, called by bl_sleep_schedule)
proc wifi_hosal_pm_state_run*(): cint {.importc, cdecl, header: "wifi_hosal.h".}
proc arch_delay_us*(us: uint32) {.importc, cdecl.}
proc nim_wifi_rf_latch_service_enable*(enable: uint32) {.importc, cdecl.}
proc wifi_hosal_pm_post_event*(typ: uint32; sev: uint32; resultPtr: ptr uint32): cint
  {.importc, cdecl, discardable, header: "wifi_hosal.h".}
type
  IpcHostList {.importc: "struct utils_list", header: "utils_list.h".} = object
  IpcHostListNode {.importc: "struct utils_list_hdr", header: "utils_list.h".} = object

proc hostListPopFront(list: ptr IpcHostList): ptr IpcHostListNode
  {.importc: "utils_list_pop_front", cdecl, header: "utils_list.h".}
proc hostListPushBack(list: ptr IpcHostList; elem: ptr IpcHostListNode)
  {.importc: "utils_list_push_back", cdecl, header: "utils_list.h".}

proc utils_list_pop_front*(list: ptr CoList): ptr CoListHdr {.inline.} =
  cast[ptr CoListHdr](hostListPopFront(cast[ptr IpcHostList](list)))

proc utils_list_push_back*(list: ptr CoList; elem: ptr CoListHdr) {.inline.} =
  hostListPushBack(cast[ptr IpcHostList](list), cast[ptr IpcHostListNode](elem))
# External IPC host function (called by bl_irq_handler to disable E2A IRQs)
proc ipc_host_disable_irq_e2a*() {.importc, cdecl.}
# External TRPC power control functions (called by bl_tpc_* wrappers)
proc trpc_power_get*(powerTable: pointer) {.exportc, cdecl, raises: [].}
proc trpc_update_power*(powerTable: pointer) {.exportc, cdecl, raises: [].}
proc trpc_update_power_11b*(powerTable: pointer) {.exportc, cdecl, raises: [].}
proc trpc_update_power_11g*(powerTable: pointer) {.exportc, cdecl, raises: [].}
proc trpc_update_power_11n*(powerTable: pointer) {.exportc, cdecl, raises: [].}
proc trpcLoadPowerFromConfig(channelType: uint8) {.raises: [].}
proc phy_get_ntx*(): uint8 {.exportc, cdecl, raises: [].}
proc phy_get_nss*(): uint8 {.exportc, cdecl, raises: [].}
proc phy_ldpc_tx_supported*(): bool {.exportc, cdecl, raises: [].}
proc phy_get_rf_gain_idx*(txPowerElem: pointer, rateParam: pointer)
    {.exportc, cdecl.}
proc rf_pri_input_xtalfreq(xtalfreqHz: uint32) {.exportc, cdecl, raises: [].}
proc rf_pri_get_xtalfreq(): uint32 {.exportc, cdecl, raises: [].}
proc rf_pri_xtalfreq() {.exportc, cdecl, raises: [].}
proc rf_pri_init_calib_mem() {.exportc, cdecl, raises: [].}
proc rf_pri_init(coldInit, mode: uint32) {.exportc, cdecl.}
proc lp_rf_pri_init(coldInit, chipVersion: uint32) {.exportc, cdecl.}
proc rf_pri_config_mode(mode: uint32) {.exportc, cdecl, raises: [].}
proc rf_pri_cfg_init() {.exportc, cdecl, raises: [].}
proc rf_pri_input_device_info(deviceInfo: uint32) {.exportc, cdecl, raises: [].}
proc rf_pri_input_chip_ver(chipVersion: uint32) {.exportc, cdecl, raises: [].}
proc rf_pri_get_wl_cfg(): uint32 {.exportc, cdecl, raises: [].}
proc rf_pri_get_txgain_max(): int32 {.exportc, cdecl.}
proc rf_pri_get_txgain_min(): int32 {.exportc, cdecl.}
proc rf_pri_roscal() {.exportc, cdecl.}
proc rf_pri_rccal() {.exportc, cdecl.}
proc rf_pri_manual_incremental_cal_start() {.exportc, cdecl, raises: [].}
proc rf_pri_manual_incremental_cal_stop() {.exportc, cdecl, raises: [].}
proc rf_pri_set_rcal_code(code0, code1: uint32) {.exportc, cdecl, raises: [].}
proc rf_pri_save_state_before_cal() {.exportc, cdecl, raises: [].}
proc rf_pri_restore_state_after_cal() {.exportc, cdecl, raises: [].}
proc rf_pri_cw_start(targetPowerDbm: int32; channelMhz: uint32)
    {.exportc, cdecl, raises: [].}
proc rf_pri_cw_stop() {.exportc, cdecl, raises: [].}
proc rf_pri_lo_fcal() {.exportc, cdecl.}
proc rf_pri_lo_acal() {.exportc, cdecl.}
proc rf_pri_txcal() {.exportc, cdecl.}
proc rf_pri_bz_txcal() {.exportc, cdecl.}
proc rf_pri_rxcal() {.exportc, cdecl, raises: [].}
proc rf_pri_full_cal() {.exportc, cdecl.}
proc rf_pri_restore_cal_reg() {.exportc, cdecl.}
proc rf_pri_update_param(channelMhz: uint32) {.exportc, cdecl, raises: [].}
proc rf_pri_read(reg: ptr uint32): uint32 {.exportc, cdecl, raises: [].}
proc rf_pri_optimize(channelMhz: uint32) {.exportc, cdecl, raises: [].}
proc rf_pri_bz_optimize(channelMhz: uint32) {.exportc, cdecl, raises: [].}
proc rf_pri_bz_optimize_restore() {.exportc, cdecl, raises: [].}
proc rf_pri_input_channel_pwr_comp(comp: pointer) {.exportc, cdecl, raises: [].}
proc rf_pri_input_channel_lp_pwr_comp(comp: pointer) {.exportc, cdecl, raises: [].}
proc rf_pri_set_channel_lp_pwr_comp(channelIndex: uint32) {.exportc, cdecl, raises: [].}
proc rf_pri_input_temp_comp_param(channels: pointer; highOffsets: pointer;
                                  lowOffsets: pointer; roomOffset: int16;
                                  enable: uint8) {.exportc, cdecl, raises: [].}
proc rf_pri_set_temp_comp(sensorTemperatureC: int32) {.exportc, cdecl.}
proc rf_pri_input_bz_channel_pwr_comp(comp: pointer) {.exportc, cdecl, raises: [].}
proc rf_pri_set_bz_channel_pwr_comp() {.exportc, cdecl, raises: [].}
proc rf_pri_set_bz_temp_comp(sensorTemperatureC: int32) {.exportc, cdecl, raises: [].}
proc rf_pri_get_bz_temp_mp_comp() {.exportc, cdecl, raises: [].}
proc rf_pri_input_bz_target_power(targetPowerDbm: int32) {.exportc, cdecl, raises: [].}
proc rf_pri_set_channel_pwr_comp(channelIndex: uint32) {.exportc, cdecl.}
proc rf_pri_set_bandwidth(bandwidthMhz: uint32) {.exportc, cdecl, raises: [].}
proc rf_pri_get_vco_freq_cw(channelMhz: uint32): uint32 {.exportc, cdecl, raises: [].}
proc rf_pri_get_vco_idac_cw(channelMhz: uint32): uint32 {.exportc, cdecl, raises: [].}
proc rfc_config_bandwidth*(bandwidth: uint32) {.exportc, cdecl, raises: [].}
proc rfc_config_channel*(channelMhz: uint32) {.exportc, cdecl.}
proc rfc_get_power_level*(rateClass: uint32; requestedPowerTenths: int32): uint32
    {.exportc, cdecl, raises: [].}
proc rfc_power_meas*(clockSelect: uint32; offsetHz: int32;
                     sampleCount: uint32; measureFlags: uint32;
                     iOut, qOut: ptr int32): uint32 {.exportc, cdecl, raises: [].}
proc rfc_sg_start*(frequencyHz: int32; amplitude: uint32;
                   signedQuadraturePath: uint32) {.exportc, cdecl, raises: [].}
proc rfc_sg_stop*() {.exportc, cdecl, raises: [].}
proc rfc_rf_fsm_force*(mode: uint32) {.exportc, cdecl, raises: [].}
proc rfc_rc_fsm_force*(mode: uint32) {.exportc, cdecl, raises: [].}
proc ps_uapsd_timer_handle*() {.exportc, cdecl.}
proc ps_tx_null_timer_handle*(env: pointer) {.exportc, cdecl.}
proc mm_ps_change_ind*(staIdx: uint8, psState: uint8) {.exportc, cdecl, raises: [].}
proc apmPsCapture(staEntry: pointer): ApmPsSession {.raises: [].}
proc apmPsSessionCurrent(identity {.byref.}: ApmPsSession): bool {.raises: [].}
proc ps_disable_cfm*(env: pointer, statusFlags: uint32) {.exportc, cdecl.}
proc ps_enable_cfm*(env: pointer, status: uint32) {.exportc, cdecl.}
proc ps_check_tx_status_part0_nim*(vifEntry: pointer, completionFn: pointer): uint32
  {.exportc: "ps_check_tx_status_part0_nim", cdecl.}
proc ps_enable_cfm_handle*(vifEntry: pointer) {.exportc, cdecl, noinline.}
proc ps_disable_cfm_handle*(vifEntry: pointer): uint32 {.exportc, cdecl, raises: [].}
proc sta_mgmt_add_key*(param: pointer, hwKeyIdx: uint8) {.exportc, cdecl, raises: [].}
proc vif_mgmt_add_key*(param: pointer, hwKeyIdx: uint8) {.exportc, cdecl, raises: [].}
proc replay_counter_validate*(param: pointer; received: uint64): bool {.exportc, cdecl, raises: [].}
proc mm_tim_update_proceed*(param: pointer) {.exportc, cdecl, noinline, raises: [].}
proc sm_disconnect*(vifIdx: uint8) {.exportc, cdecl.}
proc sm_issue_sa_query_request*() {.exportc, cdecl.}
proc coex_pta_force_autocontrol_set*(mode: uint32): uint32 {.exportc, cdecl, raises: [].}
proc sm_delete_resources*(param: pointer = nil) {.exportc, cdecl.}
proc sm_auth_assoc_send_according_chan*(nextState: uint16 = 0, authSequence: uint16 = 0, challenge: pointer = nil) {.exportc, cdecl.}
proc apm_sta_delete*(staIdx: uint8, macAddr: pointer, statusCode, reasonCode: uint16): bool {.exportc, cdecl.}
proc apm_tx_cfm_handler*(param: pointer; txStatus: uint32) {.exportc, cdecl.}
proc cfm_raw_send*(param: pointer; status: uint32) {.exportc, cdecl.}
proc sm_supplicant_deauth_cfm*(param: pointer; status: uint32) {.exportc, cdecl.}
proc ps_check_frame*(rxHdr: pointer, frameFlags: uint32, vifEntry: pointer) {.exportc, cdecl.}
proc ps_send_pspoll*(vifEntry: pointer): uint8 {.exportc, cdecl, noinline.}
proc phy_set_channel*(channel: ptr ChanCtxtDefView, force: uint32)
    {.exportc, cdecl.}
  ## BL808 RF ABI: a0 points at the packed channel descriptor and a1 must
  ## be zero to apply it. Non-zero a1 returns without changing the PHY channel.

proc phySetChannel*(channel: ptr ChanCtxtDefView) {.inline.} =
  phy_set_channel(channel, 0'u32)

proc phySetChannel*(band: uint8, chanType: uint8, primFreq: uint16,
                    centerFreq1: uint16, centerFreq2: uint16,
                    txPower: uint8) {.inline.} =
  var channel = ChanCtxtDefView(
    band: band,
    chanType: chanType,
    primFreq: primFreq,
    centerFreq1: centerFreq1,
    centerFreq2: centerFreq2,
    txPower: txPower,
    phyEnvFlags: 0'u8)
  phySetChannel(addr channel)

proc packChannelMeta(channel: ptr ChanCtxtDefView): uint32 {.inline.} =
  channel.band.uint32 or
    (channel.chanType.uint32 shl 8) or
    (channel.txPower.uint8.uint32 shl 16)

proc packChannelFreq(channel: ptr ChanCtxtDefView): uint32 {.inline.} =
  channel.primFreq.uint32 or (channel.centerFreq1.uint32 shl 16)

proc snapshotPhyChannel(dst: var array[4, uint32]) {.inline.} =
  phy_get_channel_raw(cast[pointer](addr dst[0]), 0)
# External RF/PHY functions called from wifi_main (platform-provided)
proc phy_init*(cfg: pointer) {.exportc, cdecl.}
proc phy_get_version*(versionOut: pointer, buf: pointer) {.exportc, cdecl.}
proc wifi_hosal_rf_turn_on*(arg: pointer = nil): cint {.importc, cdecl, discardable.}
proc wifi_hosal_rf_turn_off*(arg: pointer = nil): cint {.importc, cdecl, discardable.}

proc keTaskDescriptor(task: uint8): ptr KeTaskDesc {.raises: [].}

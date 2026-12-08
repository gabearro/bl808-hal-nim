"""Run complete station auth/association builders across callback boundaries."""

from pathlib import Path
import re
import shutil
import subprocess

import pytest

from test_wifi_auth_frames import layouts
from test_wifi_disconnect_tx import FW, ROOT, procedure, station_sm_source

PLATFORM = r'''
import bl808/wifi/fw_constants/states
import bl808/wifi/fw_constants/status_codes
{.pragma: wifiCtrl.}
const
  MAX_VIFS = 2
  VIF_TYPE_STA = 0'u8
  STA_MGMT_FREE_STAS = 5
  STA_INFO_TAB_ENTRIES = 7
  TxlFramePayloadSize = 512'u32
  TASK_SM = 4'u8
  SM_RSP_TIMEOUT_IND = 0x1006'u16
  KE_TIMER_MAX_DELAY = 0x11E1A2FF'u32
  KeMsgConsumed = 0.cint
  KeMsgTailSlack = 4'u32
  MACHW_BASE = 0'u
  MACHW_RX_CNTRL_REG = 0x60'u
  SCAN_ACTIVE_RX_FILTER_BITS = 0x10'u32
  IE_ID_RSN = 48'u8
type
  Header {.packed.} = object
    frameControl, duration: uint16
    addr1, addr2, addr3: array[6, uint8]
    seqCtrl: uint16
  MacDataFrameHeaderView = Header
  Hw = object
    payloadStart, payloadEnd, frameLen, ackPolicyControl, retryLimitControl: uint32
  Link = object
    macHeader: array[512, uint8]
    ackPolicyControl, retryLimitControl: uint32
  HostTxDescView = object
    bufDesc, hwDesc, callback, callbackArg: pointer
    vifIdx, staIdx, staInfoIdx, hdrLen, secTailLen: uint8
    frameLen, seqPassthrough: uint16
  TxSessionIdentity = object
    vifEpoch, stationEpoch, resetEpoch: uint32
    vif, station: uint8
    captured: bool
  Conn = object
    vifIdx, authType, qosInfo, retry: uint8
    listenInterval: uint16
  SmEnv = object
    connectInfo, connectIndMsg: pointer
    authRetryLimit: uint32
    connectFlags: uint8
    primaryFreq, centerFreq: uint16
  Vif = object
    vifIdx, vifType, state, staIdx: uint8
    macAddr, bssid, currentBssid: array[6, uint8]
    basicRates: array[13, uint8]
    channelFreqPair: uint32
    chanCtxt: pointer
    rsnIePtr: pointer
    rsnIeLen: uint8
  Sta = object
    macAddr: array[6, uint8]
    valid, instNbr: uint8
  ChanCtxt = object
    channel: ChanCtxtDefView
  Indication = SmConnectIndPayload
  Mm = object
    rxFilterExtra, rxFilterBase: uint32
  KeTimerEntry = object
    id: uint16
    taskId: uint8
    time, stamp: uint32
  KeMsgHdr = object
    id: uint16
    destId, srcId: uint8
    paramLen: uint32
  WpaCallbacks = object
    authTimeout: pointer
  TxFrameIdentity = object
    resetEpoch: uint32
  TxFrameCallbackScope = object
    identity: TxFrameIdentity
    vif, station: uint8
var
  sm: SmEnv
  conn, replacementConn: Conn
  vifs: array[2, Vif]
  operationalCtxt: ChanCtxt
  stas: array[7, Sta]
  indication, replacementIndication: Indication
  mm: Mm
  descriptors: array[2, HostTxDescView]
  hardware: array[2, Hw]
  links: array[2, Link]
  leased: array[2, bool]
  frameIdentities: array[2, tuple[reset: uint32; vifs: array[2, uint32];
                                  stations: array[7, uint32]]]
  generations: array[2, uint32]
  rxVifEpochs: array[2, uint32]
  stationEpochs: array[7, uint32]
  txResetEpoch: uint32
  activeFrame: ptr HostTxDescView
  replacementDesc: HostTxDescView
  replacementHw: Hw
  replacementLink: Link
  currentState: uint16
  timerDelay: uint32
  now: uint32
  timerEntry: KeTimerEntry
  expiryMessage: pointer
  wpa_cbs: pointer
  smConnecting: bool
  allocationFailure, pushFailure, timerFailure, saeBuildFails: bool
  hook, action: int
  hookFired: bool
  pushes, releases, failures, timerSetCalls: int
  failureStatus, failureReason: uint16
  encodedLength: uint32
  encodedIeId: uint8
  encodedIeSize: uint16
  invalidCursor: bool
  onHandoff: proc()
  txActiveFrameCallback: ptr TxFrameCallbackScope
  interruptsEnabled = true
  nimFwBleWifiRoleWindowEnabled: uint32
  channelOperational, channelTxAllowed, radioMatches: bool
  channelPrepares: int
const WifiAuthForceFreq = 0
proc observe(point: int)
proc smEnvView(): ptr SmEnv = addr sm
proc connectInfoView(p: pointer): ptr Conn = cast[ptr Conn](p)
proc connectInfoAuthRetry(p: pointer): ptr uint8 = addr connectInfoView(p).retry
proc wpaCallbacks(): ptr WpaCallbacks = cast[ptr WpaCallbacks](wpa_cbs)
proc vifChannelForIdx(i: uint8): ptr Vif = addr vifs[i]
proc vifChannelAt(vif: pointer): ptr Vif = cast[ptr Vif](vif)
proc chanCtxtAt(ctxt: pointer): ptr ChanCtxt = cast[ptr ChanCtxt](ctxt)
proc staInfoForIdx(i: uint8): ptr Sta = addr stas[i]
proc mmEnvView(): ptr Mm = addr mm
proc vifSecurity(p: ptr Vif): ptr Vif = p
proc vifHtCapabilities(p: ptr Vif): ptr Vif = p
proc smConnectIndPayloadAt(p: pointer): ptr Indication = cast[ptr Indication](p)
proc hostTxDescAt(p: pointer): ptr HostTxDescView = cast[ptr HostTxDescView](p)
proc hostTxLinkDescAt(p: pointer): ptr Link = cast[ptr Link](p)
proc hostTxHwDescAt(p: pointer): ptr Hw = cast[ptr Hw](p)
proc hostTxDataHeader(p: ptr HostTxDescView): ptr Header =
  cast[ptr Header](addr hostTxLinkDescAt(p.bufDesc).macHeader[0])
proc macAddrAt(p: pointer): ptr MacAddrView = cast[ptr MacAddrView](p)
proc lowLe(p: ptr MacAddrView): uint32 = 0
proc highLe(p: ptr MacAddrView): uint16 = 0
proc pointerAddrU32(p: pointer): uint32 = cast[uint32](cast[uint](p))
proc irqSave(): uint32 =
  result = if interruptsEnabled: 8'u32 else: 0'u32
  interruptsEnabled = false
proc irqRestore(saved: uint32) = interruptsEnabled = (saved and 8) != 0
proc regWrite(p: uint; value: uint32) = discard
proc regRead(p: uint): uint32 = 0
proc c_memcpy(dst, src: pointer; n: csize_t): pointer =
  copyMem(dst, src, n.int)
  dst
proc c_memset(dst: pointer; value: cint; n: csize_t): pointer =
  let bytes = cast[ptr UncheckedArray[uint8]](dst)
  for i in 0..<n.int: bytes[i] = value.uint8
  dst
proc ensureVifMgmtMac(p: ptr Vif): pointer = addr p.macAddr[0]
proc vifMgmtTxSa(p: ptr Vif): pointer = addr p.macAddr[0]
proc frameIndex(p: pointer): int =
  for i in 0..1:
    if p == addr descriptors[i]: return i
  doAssert false
proc txlFrameLeaseToken(p: ptr HostTxDescView): uint32 = generations[frameIndex(p)]
proc txlFrameLeaseMatches(p: ptr HostTxDescView; generation: uint32): bool =
  let i = frameIndex(p)
  leased[i] and generations[i] == generation
proc staDeleteEpoch(i: uint8): uint32 =
  if i < 7: stationEpochs[i] else: 0
proc txl_frame_release(p: pointer; callback: bool) =
  let i = frameIndex(p)
  doAssert leased[i] and not callback, "frame released twice"
  leased[i] = false
  inc releases
proc txlSessionCurrent(identity: TxSessionIdentity; p: ptr HostTxDescView): bool =
  identity.resetEpoch == txResetEpoch and
    p.vifIdx == identity.vif and p.staInfoIdx == identity.station and
    rxVifEpochs[identity.vif] == identity.vifEpoch and
    staDeleteEpoch(identity.station) == identity.stationEpoch
proc txlStationAdmits(p: ptr HostTxDescView): bool =
  p.staInfoIdx == 0xFF or
    (stas[p.staInfoIdx].valid != 0 and stas[p.staInfoIdx].instNbr == p.vifIdx)
proc txlFramePreparationCurrent(p: ptr HostTxDescView; identity: TxSessionIdentity; generation: uint32): bool =
  if not txlFrameLeaseMatches(p, generation): return false
  if not txlSessionCurrent(identity, p) or not txlStationAdmits(p) or
      p.bufDesc == nil or p.hwDesc == nil:
    txl_frame_release(p, false)
    return false
  true
proc ke_state_get(task: uint8): uint16 = currentState
proc ke_state_set(task: uint8; state: uint16) =
  currentState = state
  observe(7)
proc ke_timer_set(id: uint16; task: uint8; delay: uint32) =
  inc timerSetCalls
  timerDelay = delay
  observe(8)
proc ke_timer_try_set(id: uint16; task: uint8; delay: uint32; stamp: uint32 = 0): bool =
  inc timerSetCalls
  observe(8)
  if timerFailure: return false
  timerEntry = KeTimerEntry(id: id, taskId: task, time: now + delay, stamp: stamp)
  timerDelay = delay
  true
proc ke_timer_clear(id: uint16; task: uint8) =
  timerDelay = 0
proc macTimeNow(): uint32 = now
proc assert_err(condition, file: cstring; line: cint) =
  doAssert false, "unexpected assertion at " & $line
proc keMsgHdrFromPayload(p: pointer): ptr KeMsgHdr =
  cast[ptr KeMsgHdr](cast[uint](p) - sizeof(KeMsgHdr).uint)
proc ke_msg_try_alloc(id: uint16; dest, src: uint8; length: uint32): pointer =
  let header = cast[ptr KeMsgHdr](alloc0(sizeof(KeMsgHdr) + length.int))
  header[] = KeMsgHdr(id: id, destId: dest, srcId: src, paramLen: length)
  cast[pointer](cast[uint](header) + sizeof(KeMsgHdr).uint)
proc ke_msg_free(header: pointer) =
  dealloc(header)
proc ke_msg_send(p: pointer) =
  doAssert expiryMessage == nil
  expiryMessage = p
proc sm_connect_ind(status, reason: uint16) =
  inc failures
  failureStatus = status
  failureReason = reason
  currentState = 10
  timerDelay = 0
  sm.connectInfo = nil
proc txl_frame_get(size: uint32): pointer =
  doAssert size == 512
  if allocationFailure: return nil
  for i in 0..1:
    if not leased[i]:
      leased[i] = true
      inc generations[i]
      # Like txlCaptureFrameIdentity: the epochs at entry, before pool
      # recovery can run frame callbacks (hook 1).
      frameIdentities[i] = (txResetEpoch, rxVifEpochs, stationEpochs)
      descriptors[i] = HostTxDescView(bufDesc: addr links[i], hwDesc: addr hardware[i])
      hardware[i].payloadStart = 0x1000
      activeFrame = addr descriptors[i]
      result = activeFrame
      observe(1)
      return
  nil
proc tpc_update_frame_tx_power(vif, frame: pointer) = observe(2)
proc txl_get_seq_ctrl(): uint16 = 0x1230
proc txu_cntrl_protect_mgmt_frame(p, hdr: pointer; n: uint32) =
  hostTxDescAt(p).hdrLen = 4
  hostTxDescAt(p).secTailLen = 4
  hostTxDataHeader(hostTxDescAt(p)).frameControl = 0x40B0
  observe(3)
proc me_build_authenticate(buf: pointer; algo, sequence, status: uint16; challenge: pointer): uint32 =
  cast[ptr AuthFixedBodyView](buf)[] = AuthFixedBodyView(authAlgo: algo, authSeq: sequence, statusCode: status)
  observe(3)
  6
proc me_build_sae_authenticate(buf: pointer; algo, sequence, status: uint16; vif: uint32): uint32 =
  result = me_build_authenticate(buf, algo, sequence, status, nil)
  if saeBuildFails: result = 0
proc me_build_associate_req_impl(buf, assocInfo, reassoc, cap, cursorOut, lengthOut, info: pointer): uint32 =
  let bytes = cast[ptr UncheckedArray[uint8]](buf)
  for i in 0..<4 + encodedIeSize.int: bytes[i] = 0
  bytes[4] = encodedIeId
  bytes[5] = (encodedIeSize - 2).uint8
  cast[ptr pointer](cursorOut)[] = cast[pointer](cast[uint](buf) +
    (if invalidCursor: 1'u else: 4'u))
  cast[ptr uint16](lengthOut)[] = encodedIeSize
  observe(3)
  encodedLength
proc nimFwTrace2U32(s: string; a, b: uint32) = observe(4)
proc nimFwConnectTrace2U32(s: string; a, b: uint32) = observe(4)
proc nimFwConnectTraceBytes(s: string; p: pointer; n, limit: uint32) = observe(4)
proc nimFwConnectTraceHw(s: string) = observe(4)
proc chan_is_on_operational_channel(vif: pointer): bool =
  doAssert vif == addr vifs[1]
  channelOperational
proc chan_is_tx_allowed(vif: pointer): bool =
  doAssert vif == addr vifs[1]
  channelTxAllowed
proc phyChannelTuneMatches(channel: ptr ChanCtxtDefView): bool =
  doAssert channel == addr operationalCtxt.channel
  radioMatches
proc wifi_nimfw_prepare_sta_tx_channel() =
  inc channelPrepares
  radioMatches = true
  observe(5)
proc mm_rx_filter_set() = observe(5)
proc rfPriApplyWb03AuthTxLatches() = observe(5)
proc applyConservativeMgmtTxRetryPolicy(p: ptr Link) = observe(5)
proc rfPriCaptureWb03AuthTxPrePush() = observe(5)
proc applyForcedInternalMgmtTxPower(p: ptr Hw) = observe(5)
proc captureAuthTxHwPrePush(p: ptr HostTxDescView; hw: ptr Hw) = observe(5)
proc txl_frame_push(p: pointer; ac: uint8): uint8 {.discardable.} =
  doAssert ac == 3
  inc pushes
  # The TX layer refuses a frame overtaken by a TX reset or whose VIF or
  # station was replaced since txl_frame_get (txlFramePreparationCurrent).
  let i = frameIndex(p)
  let desc = hostTxDescAt(p)
  let identity = frameIdentities[i]
  let current = identity.reset == txResetEpoch and
    identity.vifs[desc.vifIdx] == rxVifEpochs[desc.vifIdx] and
    identity.stations[desc.staInfoIdx] == stationEpochs[desc.staInfoIdx] and
    txlStationAdmits(desc)
  observe(6)
  if onHandoff != nil: onHandoff()
  if pushFailure or not current:
    txl_frame_release(p, false)
    return 0
  1
proc txlFrameCallbackCurrent(): bool = true
proc txl_frame_push_force(p: pointer; ac: uint8) = discard txl_frame_push(p, ac)
proc txl_frame_try_push_force(p: pointer; ac: uint8): uint8 = txl_frame_push(p, ac)
'''

CHECKS = r'''
proc observe(point: int) =
  if hookFired or hook != point: return
  hookFired = true
  case action
  of 1:
    # A replacement attempt: SM's state changes only through smGo.
    sm.connectInfo = addr replacementConn
    inc rxVifEpochs[1]
    smGo(9)
    timerDelay = 12345
    smConnecting = false
  of 2:
    doAssert activeFrame != nil
    let i = frameIndex(activeFrame)
    txl_frame_release(activeFrame, false)
    leased[i] = true
    inc generations[i]
    descriptors[i] = HostTxDescView(bufDesc: addr links[i], hwDesc: addr hardware[i],
      callback: cast[pointer](0x1234), callbackArg: cast[pointer](0x5678),
      frameLen: 321, vifIdx: 0, staIdx: 0, staInfoIdx: 0)
    for b in links[i].macHeader.mitems: b = 0xA5
    hardware[i] = Hw(payloadStart: 0xDEAD, payloadEnd: 0xBEEF, frameLen: 123)
    replacementDesc = descriptors[i]
    replacementHw = hardware[i]
    replacementLink = links[i]
  of 3: inc stationEpochs[2]
  of 4: activeFrame.bufDesc = nil
  of 5: stas[2].valid = 0
  of 6: vifs[1].staIdx = 3
  of 7:
    vifs[1].bssid = [0x12'u8, 0x13, 0x14, 0x15, 0x16, 0x17]
    vifs[1].macAddr = [0x22'u8, 0x23, 0x24, 0x25, 0x26, 0x27]
    stas[2].macAddr = [0x32'u8, 0x33, 0x34, 0x35, 0x36, 0x37]
  of 8:
    sm.connectIndMsg = addr replacementIndication
    smGo(9)
  of 9: inc txResetEpoch
  else: discard
proc setup(kind: int) =
  smOwn = default(typeof(smOwn))
  smAuthExpected = default(typeof(smAuthExpected))
  saeTxAttempts = default(typeof(saeTxAttempts))
  nimFwSaeTxStats = default(typeof(nimFwSaeTxStats))
  assocTxAttempt = default(typeof(assocTxAttempt))
  nimFwAssocTxStats = default(typeof(nimFwAssocTxStats))
  doAssert expiryMessage == nil
  sm = SmEnv(connectInfo: addr conn, connectIndMsg: addr indication, authRetryLimit: 2)
  conn = Conn(vifIdx: 1, authType: 0)
  replacementConn = conn
  currentState = if kind == 0: 5 else: 7
  timerDelay = 0
  now = 100
  smConnecting = false
  rxVifEpochs = [1'u32, 1]
  stationEpochs = default(typeof(stationEpochs))
  for i in 0..1:
    vifs[i] = Vif(vifIdx: i.uint8, staIdx: 2, state: 0,
      macAddr: [2'u8, 3, 4, 5, 6, 7], bssid: [4'u8, 5, 6, 7, 8, 9])
  stas[2] = Sta(valid: 1, instNbr: 1, macAddr: vifs[1].bssid)
  descriptors = default(typeof(descriptors))
  hardware = default(typeof(hardware))
  links = default(typeof(links))
  leased = [false, false]
  activeFrame = nil
  allocationFailure = false
  pushFailure = false
  timerFailure = false
  saeBuildFails = false
  hook = 0
  action = 0
  hookFired = false
  pushes = 0
  releases = 0
  failures = 0
  timerSetCalls = 0
  nimFwBleWifiRoleWindowEnabled = 0
  channelOperational = true
  channelTxAllowed = true
  radioMatches = true
  vifs[1].chanCtxt = addr operationalCtxt
  channelPrepares = 0
  encodedLength = 10
  encodedIeId = IE_ID_RSN
  encodedIeSize = 6
  indication = default(Indication)
  replacementIndication = default(Indication)
  invalidCursor = false
  onHandoff = nil
  smGo(currentState)  # SM's live operation, as after sm_init
proc perform(kind: int) =
  if kind == 0: sm_auth_send(1, nil)
  else: sm_assoc_req_send()
proc runTimerClockAt(target: uint32) =
  # ke_timer_schedule posts the expiry with the entry's stamp as its payload.
  now = target
  if timerDelay == 0 or now < timerEntry.time: return
  timerDelay = 0
  let message = ke_msg_try_alloc(timerEntry.id, timerEntry.taskId, 0xFF, 4)
  cast[ptr uint32](message)[] = timerEntry.stamp
  doAssert sm_rsp_timeout_ind_handler(message) == KeMsgConsumed
  ke_msg_free(keMsgHdrFromPayload(message))
'''

CASES = {
    "auth_channel_reclaim_gate": r'''
for kind in 0..1:
  for coex in [0'u32, 1'u32]:
    for operational in [false, true]:
      for txAllowed in [false, true]:
        for matching in [false, true]:
          setup(kind)
          if kind == 0: conn.authType = 3
          nimFwBleWifiRoleWindowEnabled = coex
          channelOperational = operational
          channelTxAllowed = txAllowed
          radioMatches = matching
          let restore = coex == 0 and not matching and operational and txAllowed
          onHandoff = proc() =
            doAssert radioMatches == (matching or restore)
          perform(kind)
          doAssert pushes == 1 and channelPrepares == restore.int
''',
    "handoff_replacement": r'''
for kind in 0..1:
  for rejected in [false, true]:
    setup(kind)
    pushFailure = rejected
    hook = 6
    action = 1
    perform(kind)
    doAssert hookFired
    doAssert currentState == 9 and timerDelay == 12345 and not smConnecting,
      "older TX handoff overwrote replacement connection state"
''',
    "submission_uses_response_deadline": r'''
for kind in 0..1:
  for rejected in [false, true]:
    setup(kind)
    pushFailure = rejected
    let expected = if kind == 0: SmAuthenticatingState else: SmAssocRspState
    let expectedDelay = if kind == 1 and rejected: MgmtTxRetryBackoffUs else: 0x7D000'u32
    perform(kind)
    for retry in 0..2:
      doAssert pushes == retry + 1 and failures == 0 and currentState == expected
      doAssert conn.retry == retry.uint8 and timerDelay == expectedDelay
      if not rejected: txl_frame_release(activeFrame, false) # Completion with no response.
      doAssert not leased[0] and not leased[1]
      runTimerClockAt(timerEntry.time - 1)
      doAssert pushes == retry + 1 and failures == 0
      runTimerClockAt(timerEntry.time)
    doAssert pushes == 3 and releases == 3 and failures == 1 and timerDelay == 0
    doAssert failureStatus == 11 and failureReason == 0xFFFF
    runTimerClockAt(now + 0x7D000)
    doAssert failures == 1
''',
    "response_visible_at_handoff": r'''
for kind in 0..1:
  setup(kind)
  let expected = if kind == 0: 6'u16 else: 8'u16
  onHandoff = proc() =
    doAssert currentState == expected and timerDelay != 0,
      "TX handoff preceded response-state publication"
    sm.connectInfo = nil
    currentState = 0
    timerDelay = 0
    smConnecting = false
  perform(kind)
  doAssert currentState == 0 and timerDelay == 0 and not smConnecting
''',
    "auth_response_binding": r'''
var challenge: array[128, uint8]
for sample in [(0'u8, 1'u16, 2'u16), (1'u8, 1'u16, 2'u16),
               (1'u8, 3'u16, 4'u16), (3'u8, 1'u16, 1'u16),
               (3'u8, 2'u16, 2'u16)]:
  let (algorithm, txSequence, responseSequence) = sample
  setup(0)
  conn.authType = algorithm
  onHandoff = proc() =
    doAssert smAuthExpected.txSequence == txSequence
    doAssert smAuthExpected.algorithm == algorithm
    doAssert smAuthExpected.stamp == smOwn.op.serial and timerEntry.stamp == smOwn.op.serial
    doAssert timerDelay != 0 and currentState == SmAuthenticatingState
  sm_auth_send(txSequence,
    if algorithm == 1 and txSequence == 3: addr challenge[0] else: nil)
  doAssert pushes == 1 and failures == 0
  doAssert smAuthConsumeResponse(algorithm.uint16, responseSequence)
  doAssert not smAuthConsumeResponse(algorithm.uint16, responseSequence)
  # A response to a request of an earlier operation does not match.
  sm_auth_send(txSequence,
    if algorithm == 1 and txSequence == 3: addr challenge[0] else: nil)
  smGo(SmAuthenticatingState)
  doAssert not smAuthConsumeResponse(algorithm.uint16, responseSequence)
''',
    "auth_failed_push_cancels_response": r'''
for algorithm in [0'u8, 1, 3]:
  setup(0)
  conn.authType = algorithm
  pushFailure = true
  sm_auth_send(1, nil)
  let expected = if algorithm == 3: MgmtTxRetryBackoffUs else: 0x7D000'u32
  doAssert pushes == 1 and failures == 0 and timerDelay == expected
  doAssert smAuthExpected.txSequence == (if algorithm == 3: 1'u16 else: 0'u16)
''',
    "sae_completions_belong_to_their_transaction": r'''
setup(0)
conn.authType = 3
sm_auth_send(1, nil)
let commit = activeFrame
let originalDeadline = timerEntry.time
let commitStamp = opEnvStamp(commit.callbackArg)
doAssert commit.callback == cast[pointer](mgmtTxComplete)
doAssert mgmtTxAttempt(commitStamp).admission == mgmtQueued
doAssert mgmtTxAttempt(commitStamp).peer == mgmtPeerPending
# The peer can move the state on before the old TX completion is delivered.
doAssert smAuthConsumeResponse(3, 1)
mgmtTxPeerResponse(commitStamp, true)
sm_auth_send(2, nil)
let confirmStamp = opEnvStamp(activeFrame.callbackArg)
mgmtTxComplete(commit.callbackArg, 0x80010700'u32)
doAssert mgmtTxAttempt(commitStamp).mac == mgmtNoAck
doAssert mgmtTxAttempt(commitStamp).peer == mgmtPeerAccepted
doAssert mgmtTxAttempt(confirmStamp).mac == mgmtMacPending
doAssert timerEntry.time == originalDeadline and nimFwSaeTxStats.fastRecovery == 0
mgmtTxComplete(activeFrame.callbackArg, 0x80800000'u32)
mgmtTxComplete(activeFrame.callbackArg, 0x80010700'u32)
doAssert mgmtTxAttempt(confirmStamp).mac == mgmtAcked
doAssert nimFwSaeTxStats.acked == 1 and nimFwSaeTxStats.noAck == 1
doAssert mgmtTxAttempt(confirmStamp).peer == mgmtPeerPending and timerEntry.time == originalDeadline
mgmtTxPeerResponse(confirmStamp, true)
doAssert currentState == SmAuthenticatingState and timerDelay == 1
''',
    "sae_no_ack_recovery_is_bounded": r'''
setup(0)
conn.authType = 3
# A fast completion can arrive before submission returns.
onHandoff = proc() =
  mgmtTxComplete(activeFrame.callbackArg, 0x80010700'u32)
  txl_frame_release(activeFrame, false)
sm_auth_send(1, nil)
doAssert timerDelay == MgmtTxNoAckGraceUs
for retry in 0 .. 2:
  let expiry = timerEntry.time
  runTimerClockAt(expiry - 1)
  doAssert conn.retry == retry.uint8 and pushes == retry + 1
  runTimerClockAt(expiry)
doAssert failures == 1 and pushes == 3 and timerDelay == 0
doAssert nimFwSaeTxStats.commits == 3 and nimFwSaeTxStats.admitted == 3
doAssert nimFwSaeTxStats.noAck == 3 and nimFwSaeTxStats.peerTimeout == 3
doAssert nimFwSaeTxStats.fastRecovery == 3
doAssert nimFwSaeTxStats.retries == 2 and nimFwSaeTxStats.exhausted == 1
''',
    "association_recovery_distinguishes_admission_ack_and_peer_timeout": r'''
setup(1)
pushFailure = true
sm_assoc_req_send()
doAssert timerDelay == MgmtTxRetryBackoffUs
doAssert nimFwAssocTxStats.rejected == 1 and nimFwAssocTxStats.noAck == 0

pushFailure = false
let firstExpiry = timerEntry.time
runTimerClockAt(firstExpiry - 1)
doAssert pushes == 1
runTimerClockAt(firstExpiry)
let noAckCookie = activeFrame.callbackArg
mgmtTxComplete(noAckCookie, 0x80010700'u32)
txl_frame_release(activeFrame, false)
doAssert timerDelay == MgmtTxNoAckGraceUs
doAssert nimFwAssocTxStats.admitted == 1 and nimFwAssocTxStats.noAck == 1
doAssert nimFwAssocTxStats.peerTimeout == 0

runTimerClockAt(timerEntry.time)
let deadline = timerEntry.time
let ackCookie = activeFrame.callbackArg
mgmtTxComplete(noAckCookie, 0x80800000'u32)
mgmtTxComplete(ackCookie, 0x80800000'u32)
txl_frame_release(activeFrame, false)
doAssert nimFwAssocTxStats.acked == 1 and timerEntry.time == deadline
runTimerClockAt(deadline)
doAssert pushes == 3 and failures == 1 and timerDelay == 0
doAssert nimFwAssocTxStats.submitted == 3 and nimFwAssocTxStats.admitted == 2
doAssert nimFwAssocTxStats.peerTimeout == 2 and nimFwAssocTxStats.fastRecovery == 2
doAssert nimFwAssocTxStats.retries == 2 and nimFwAssocTxStats.exhausted == 1
''',
    "sae_temporary_refusal_defers_only_the_active_commit_once": r'''
setup(0)
conn.authType = 3
sm_auth_send(1, nil)
let cookie = activeFrame.callbackArg
let stamp = opEnvStamp(cookie)
saeDeferTemporaryRefusal(stamp)
let due = timerEntry.time
doAssert timerDelay == SaeTemporaryRefusalBackoffUs
mgmtTxComplete(cookie, 0x80010700'u32)
txl_frame_release(activeFrame, false)
now += 10
saeDeferTemporaryRefusal(stamp)
doAssert timerEntry.time == due
runTimerClockAt(due - 1)
doAssert pushes == 1
runTimerClockAt(due)
doAssert pushes == 2 and conn.retry == 1
saeDeferTemporaryRefusal(smOwn.op.serial)
doAssert timerDelay == 0x7D000'u32
''',
    "sae_final_commit_temporary_refusal_gets_one_retry": r'''
setup(0)
conn.authType = 3
conn.retry = sm.authRetryLimit.uint8
sm_auth_send(1, nil)
mgmtTxComplete(activeFrame.callbackArg, 0x80800000'u32)
txl_frame_release(activeFrame, false)
saeDeferTemporaryRefusal(smOwn.op.serial)
doAssert timerDelay == SaeTemporaryRefusalBackoffUs
let due = timerEntry.time
runTimerClockAt(due - 1)
doAssert pushes == 1 and failures == 0
runTimerClockAt(due)
doAssert pushes == 2 and failures == 0 and smAuthExpected.txSequence == 1
doAssert conn.retry.uint32 == sm.authRetryLimit
let nextDeadline = timerEntry.time
saeDeferTemporaryRefusal(smOwn.op.serial)
doAssert timerEntry.time == nextDeadline
runTimerClockAt(nextDeadline)
doAssert pushes == 2 and failures == 1
doAssert nimFwSaeTxStats.retries == 1 and nimFwSaeTxStats.exhausted == 1
''',
    "association_peer_reply_is_independent_of_mac_completion": r'''
setup(1)
sm_assoc_req_send()
let cookie = activeFrame.callbackArg
let stamp = opEnvStamp(cookie)
let deadline = timerEntry.time
mgmtTxPeerResponse(stamp, true)
mgmtTxComplete(cookie, 0x80010700'u32)
doAssert mgmtTxAttempt(stamp).peer == mgmtPeerAccepted
doAssert mgmtTxAttempt(stamp).mac == mgmtNoAck
doAssert nimFwAssocTxStats.peerAccepted == 1 and nimFwAssocTxStats.noAck == 1
doAssert nimFwAssocTxStats.fastRecovery == 0 and timerEntry.time == deadline
''',
    "sae_confirm_delivery_runs_before_association": r'''
for peerFirst in [false, true]:
  setup(0)
  conn.authType = 3
  sm_auth_send(2, nil)
  let cookie = activeFrame.callbackArg
  let stamp = opEnvStamp(cookie)
  if peerFirst: mgmtTxPeerResponse(stamp, true)
  mgmtTxComplete(cookie, 0x80010700'u32)
  txl_frame_release(activeFrame, false)
  if not peerFirst: mgmtTxPeerResponse(stamp, true)
  doAssert timerDelay == SaeConfirmRetryBackoffUs and pushes == 1
  runTimerClockAt(timerEntry.time)
  doAssert currentState == SmAuthenticatingState and pushes == 2 and conn.retry == 1
  doAssert saeVerifiedConfirm(opEnvStamp(activeFrame.callbackArg)) != nil
  mgmtTxComplete(activeFrame.callbackArg, 0x80800000'u32)
  txl_frame_release(activeFrame, false)
  doAssert currentState == SmAuthenticatingState and timerDelay == 1
  runTimerClockAt(timerEntry.time)
  doAssert currentState == SmAssocRspState and pushes == 3 and conn.retry == 0
  doAssert nimFwSaeTxStats.confirms == 2 and nimFwAssocTxStats.admitted == 1
''',
    "verified_sae_confirm_without_mac_ack_attempts_association_after_retries": r'''
setup(0)
conn.authType = 3
onHandoff = proc() =
  mgmtTxComplete(activeFrame.callbackArg, 0x80010700'u32)
  txl_frame_release(activeFrame, false)
sm_auth_send(2, nil)
mgmtTxPeerResponse(smOwn.op.serial, true)
for retry in 0..2:
  doAssert pushes == retry + 1 and timerDelay == SaeConfirmRetryBackoffUs
  runTimerClockAt(timerEntry.time)
doAssert failures == 0 and currentState == SmAssocRspState and conn.retry == 0
doAssert nimFwAssocTxStats.submitted == 1 and nimFwAssocTxStats.admitted == 1
doAssert nimFwSaeTxStats.noAck == 3 and nimFwSaeTxStats.acked == 0
doAssert nimFwSaeTxStats.peerAccepted == 1 and nimFwSaeTxStats.peerTimeout == 0
doAssert nimFwSaeTxStats.retries == 2 and nimFwSaeTxStats.exhausted == 0
''',
    "verified_sae_confirm_still_fails_if_last_send_was_rejected": r'''
setup(0)
conn.authType = 3
pushFailure = true
sm_auth_send(2, nil)
mgmtTxPeerResponse(smOwn.op.serial, true)
for retry in 0..2:
  doAssert pushes == retry + 1 and timerDelay == SaeConfirmRetryBackoffUs
  runTimerClockAt(timerEntry.time)
doAssert failures == 1 and nimFwAssocTxStats.submitted == 0
doAssert nimFwSaeTxStats.rejected == 3 and nimFwSaeTxStats.noAck == 0
''',
    "sae_confirm_timeout_retries_confirm_without_clearing": r'''
setup(0)
conn.authType = 3
onHandoff = proc() =
  mgmtTxComplete(activeFrame.callbackArg, 0x80010700'u32)
  txl_frame_release(activeFrame, false)
sm_auth_send(2, nil)
for retry in 0..2:
  doAssert smAuthExpected.txSequence == 2 and pushes == retry + 1
  runTimerClockAt(timerEntry.time)
doAssert failures == 1 and nimFwSaeTxStats.confirms == 3 and nimFwSaeTxStats.commits == 0
doAssert nimFwSaeTxStats.retries == 2 and nimFwSaeTxStats.exhausted == 1
''',
    "sae_queue_rejection_and_missing_mac_completion": r'''
setup(0)
conn.authType = 3
pushFailure = true
sm_auth_send(1, nil)
let rejectedStamp = smOwn.op.serial
doAssert mgmtTxAttempt(rejectedStamp).admission == mgmtQueueRejected
doAssert nimFwSaeTxStats.noAck == 0 and timerDelay == MgmtTxRetryBackoffUs
pushFailure = false
runTimerClockAt(timerEntry.time)
doAssert nimFwSaeTxStats.peerTimeout == 0 and nimFwSaeTxStats.retries == 1
let cookie = activeFrame.callbackArg
let stamp = opEnvStamp(cookie)
let expiry = timerEntry.time
# Lost or late completions never extend the original bound.
now = expiry - 1
runTimerClockAt(expiry)
doAssert nimFwSaeTxStats.completionTimeout == 1
mgmtTxComplete(cookie, 0x80800000'u32)
doAssert nimFwSaeTxStats.acked == 0 and mgmtTxAttempt(stamp) == nil
''',
    "join_peer_snapshot": r'''
for kind in 0..1:
  setup(kind)
  if kind == 0: conn.authType = 3
  let expectedPeer = stas[2].macAddr
  let expectedOwn = vifs[1].macAddr
  hook = 1
  action = 7
  onHandoff = proc() =
    let header = hostTxDataHeader(activeFrame)
    doAssert header.addr1 == expectedPeer and header.addr3 == expectedPeer
    doAssert header.addr2 == expectedOwn
    doAssert activeFrame.staInfoIdx == 2 and activeFrame.vifIdx == 1
  perform(kind)
  doAssert hookFired and pushes == 1 and failures == 0
''',
    "bad_join_peer": r'''
for kind in 0..1:
  for problem in 0..8:
    setup(kind)
    let published = [0x12'u8, 0x13, 0x14, 0x15, 0x16, 0x17]
    vifs[1].currentBssid = published
    stas[5] = stas[2]
    stas[6] = stas[2]
    case problem
    of 0: vifs[1].staIdx = 0xFF
    of 1: vifs[1].staIdx = 5
    of 2: vifs[1].staIdx = 6
    of 3: stas[2].valid = 0
    of 4: stas[2].instNbr = 0
    of 5: stas[2].macAddr[5] = 0xF0
    of 6: vifs[1].bssid = default(typeof(vifs[1].bssid))
    of 7:
      stas[2].macAddr = default(typeof(stas[2].macAddr))
      vifs[1].bssid = stas[2].macAddr
    else:
      stas[2].macAddr[0] = 1
      vifs[1].bssid = stas[2].macAddr
    perform(kind)
    doAssert pushes == 0 and failures == 1 and timerSetCalls == 0
    doAssert activeFrame == nil and vifs[1].currentBssid == published
    doAssert failureStatus == (if kind == 0: 2'u16 else: 5'u16) and failureReason == 0xFFFF
''',
    # SM code run inside the build (by txl_frame_get's pool recovery or the
    # supplicant's SAE builder) moved SM on: the builder commits nothing and
    # drops its frame.
    "preparation_replacement": r'''
for kind in 0..1:
  for stage in 1..5:
    setup(kind)
    hook = stage
    action = 1
    perform(kind)
    doAssert hookFired
    doAssert pushes == 0 and failures == 0 and releases == 1
    doAssert currentState == 9 and timerDelay == 12345 and not smConnecting
''',
    # The supplicant's SAE builder (or a callback inside the association
    # builder) ends the attempt and the build then fails: the failure is not
    # reported against the new attempt.
    "failure_after_replacement": r'''
for kind in 0..1:
  setup(kind)
  if kind == 0:
    conn.authType = 3
    saeBuildFails = true
  else:
    encodedLength = 3
  hook = 3
  action = 1
  perform(kind)
  doAssert hookFired and pushes == 0 and failures == 0 and releases == 1
  doAssert currentState == 9 and timerDelay == 12345
# Without the replacement the same failure is reported.
for kind in 0..1:
  setup(kind)
  if kind == 0:
    conn.authType = 3
    saeBuildFails = true
  else:
    encodedLength = 3
  perform(kind)
  doAssert pushes == 0 and failures == 1 and releases == 1
''',
    "normal": r'''
for kind in 0..1:
  setup(kind)
  perform(kind)
  doAssert pushes == 1 and failures == 0
  doAssert currentState == (if kind == 0: 6'u16 else: 8'u16) and timerDelay == 0x7D000
''',
    # The builder does not watch the frame it builds. A station deleted, or a
    # TX reset, at any point of the build makes the TX layer refuse the frame
    # at the push; SM has entered state 6 or 8 by then, and the response
    # deadline retries as for a frame the AP did not answer.
    "station_replacement": r'''
for kind in 0..1:
  for change in [3, 9]:
    for stage in 1..5:
      setup(kind)
      hook = stage
      action = change
      perform(kind)
      let waiting = if kind == 0: SmAuthenticatingState else: SmAssocRspState
      let expectedDelay = if kind == 0: 0x7D000'u32 else: MgmtTxRetryBackoffUs
      doAssert hookFired and pushes == 1 and failures == 0 and releases == 1
      doAssert currentState == waiting and timerDelay == expectedDelay,
        "a frame the TX layer refused left SM without its response deadline"
      runTimerClockAt(timerEntry.time)
      doAssert pushes == 2 and failures == 0 and conn.retry == 1
''',
    "timer_failure": r'''
for kind in 0..1:
  setup(kind)
  timerFailure = true
  perform(kind)
  doAssert pushes == 0 and failures == 1 and releases == 1 and timerDelay == 0
  doAssert failureStatus == 11 and failureReason == 0xFFFF
''',
    "allocation_failure": r'''
for kind, expectedStatus in [1'u16, 4'u16]:
  setup(kind)
  allocationFailure = true
  perform(kind)
  doAssert pushes == 0 and releases == 0
  doAssert timerSetCalls == 0 and timerDelay == 0
  doAssert failures == 1 and failureStatus == expectedStatus and failureReason == 0xFFFF
''',
    "failed_handoff_replacement": r'''
for kind in 0..1:
  setup(kind)
  pushFailure = true
  hook = 6
  action = 1
  perform(kind)
  doAssert pushes == 1 and failures == 0 and releases == 1
  doAssert currentState == 9 and timerDelay == 12345 and not smConnecting
''',
    "association_ie_and_length": r'''
setup(1)
var securityIe = [48'u8, 4, 0, 0, 0, 0]
vifs[1].rsnIePtr = addr securityIe[0]
vifs[1].rsnIeLen = 6
perform(1)
doAssert pushes == 1 and descriptors[0].frameLen == 34,
  "association duplicated an existing security IE"
for length in [0'u32, 3, 489, high(uint32)]:
  setup(1)
  encodedLength = length
  perform(1)
  doAssert pushes == 0 and failures == 1 and releases == 1
setup(1)
invalidCursor = true
perform(1)
doAssert pushes == 0 and failures == 1 and releases == 1
''',
    "response_delays": r'''
for kind in 0..1:
  for algo in [0'u8, 3]:
    for flag in 0'u8..1:
      setup(kind)
      conn.authType = algo
      sm.connectFlags = flag
      perform(kind)
      let expected = if flag != 0 and (kind == 1 or algo != 3): 0x1E000'u32 else: 0x7D000'u32
      doAssert pushes == 1 and timerDelay == expected
''',
    "published_request_ies": r'''
for alreadyHasRsn in [false, true]:
  setup(1)
  encodedIeId = if alreadyHasRsn: IE_ID_RSN else: 1'u8
  var rsn = [48'u8, 4, 1, 0, 2, 3]
  vifs[1].rsnIePtr = addr rsn[0]
  vifs[1].rsnIeLen = rsn.len.uint8
  for b in indication.assocIeBuffer.mitems: b = 0xA5
  let length = if alreadyHasRsn: 6 else: 12
  var seen = false
  onHandoff = proc() =
    let bytes = hostTxLinkDescAt(activeFrame.bufDesc)
    let start = sizeof(Header) + 4
    doAssert indication.assocReqIeLen.int == length
    doAssert activeFrame.frameLen.int == start + length
    doAssert indication.assocIeBuffer[0..5] == [encodedIeId, 4, 0, 0, 0, 0]
    if not alreadyHasRsn: doAssert indication.assocIeBuffer[6..11] == rsn
    for i in 0..<length: doAssert indication.assocIeBuffer[i] == bytes.macHeader[start+i]
    doAssert indication.assocIeBuffer[length] == 0xA5 and indication.assocRspIeLen == 0
    seen = true
  perform(1)
  doAssert seen and pushes == 1 and failures == 0
''',
    "request_ie_append_bounds": r'''
const baseIeSize = 230
const room = TxlFramePayloadSize.int - sizeof(Header) - 4 - baseIeSize
var extra: array[room + 1, uint8]
extra[0..3] = [48'u8, 2, 1, 0]
extra[4] = 221
for i in 6..<extra.len: extra[i] = (i mod 251).uint8
for excess in 0..1:
  setup(1)
  encodedIeId = 221
  encodedIeSize = baseIeSize
  encodedLength = 4 + baseIeSize
  extra[5] = (room + excess - 6).uint8
  vifs[1].rsnIePtr = addr extra[0]
  vifs[1].rsnIeLen = (room + excess).uint8
  for b in indication.assocIeBuffer.mitems: b = 0xA5
  let before = indication
  perform(1)
  if excess == 0:
    doAssert pushes == 1 and failures == 0 and descriptors[0].frameLen == TxlFramePayloadSize
    doAssert indication.assocReqIeLen.int == baseIeSize + room
    for i in 0..<room: doAssert indication.assocIeBuffer[baseIeSize+i] == extra[i]
    doAssert indication.assocIeBuffer[baseIeSize+room] == 0xA5
  else:
    doAssert pushes == 0 and failures == 1 and releases == 1 and indication == before
''',
    # A new attempt (another SM_CONNECT_IND) admitted during the build: the
    # old builder writes neither indication.
    "request_ie_replacement": r'''
for stage in [1, 3, 4, 5]:
  setup(1)
  hook = stage
  action = 8
  replacementIndication.assocReqIeLen = 42
  replacementIndication.assocIeBuffer[0] = 0xA5
  let before = replacementIndication
  perform(1)
  doAssert hookFired and pushes == 0 and failures == 0 and releases == 1
  doAssert replacementIndication == before and indication.assocReqIeLen == 0
''',
}


def program_source() -> str:
    sm = (FW / "scan_station_ap_me.nim").read_text()
    functions = "".join(procedure(sm, name) for name in ("copyTxMacHeaderAddresses",
        "smReportFrameBuildFailure", "smPrepareMgmtRfChannel", "sm_auth_send", "sm_assoc_req_send"))
    timeout = procedure((FW / "task_handlers.nim").read_text(), "sm_rsp_timeout_ind_handler")
    code = layouts("AuthFixedBodyView", "AuthBodyTraceView", "AssocReqFixedBodyView", "MacIeView", "MacAddrView",
                   "SmConnectIndPayload", "ChanCtxtDefView")
    code += PLATFORM
    code += procedure(sm, "macPtrIsSpecific")
    code += procedure(sm, "macPtrEquals")
    code += layouts("SmAuthResponseExpectation")
    debug = sorted(set(re.findall(r"\bnimFwDbg\w+", functions + timeout)))
    arrays = {"nimFwDbgVifMac": 6, "nimFwDbgAuthTxRaw": 256, "nimFwDbgAssocReqRaw": 256}
    code += "\nvar\n" + "".join(
        f"  {name}: array[{arrays[name]}, uint8]\n" if name in arrays else f"  {name}: uint32\n"
        for name in debug)
    code += station_sm_source("smGo", "smArmResponse", "smResponseExpiry")
    code += (FW / "station_mgmt_tx.nim").read_text()
    code += (FW / "station_tx_build.nim").read_text()
    code += r'''
proc meBuildSaeAuthenticate(buf: pointer; algo, sequence, status: uint16; vif: uint32;
                            frame: pointer; peerOverride, ownOverride: pointer): uint32 =
  doAssert frame == activeFrame
  doAssert peerOverride != nil and ownOverride != nil
  let header = hostTxDataHeader(activeFrame)
  doAssert cast[ptr array[6, uint8]](peerOverride)[] == header.addr1
  doAssert cast[ptr array[6, uint8]](ownOverride)[] == header.addr2
  me_build_sae_authenticate(buf, algo, sequence, status, vif)
proc meBuildAssociateReq(buf, assocInfo, reassoc, cap, cursorOut, lengthOut, info: pointer;
                         frame: pointer): uint32 =
  doAssert frame == activeFrame
  me_build_associate_req_impl(buf, assocInfo, reassoc, cap, cursorOut, lengthOut, info)
'''
    code += functions
    code += r'''
proc sm_auth_send_pre(sequence: uint16; challenge: pointer) = sm_auth_send(sequence, challenge)
proc sm_assoc_req_send_pre() = sm_assoc_req_send()
'''
    return code + timeout + CHECKS


def run_case(tmp_path: Path, case: str, mode: str) -> None:
    nim = shutil.which("nim")
    if nim is None:
        pytest.skip("nim is not installed")
    path = tmp_path / "station_tx.nim"
    path.write_text(program_source() + "\n" + CASES[case])
    flags = {"checked": [], "release": ["-d:release", "--assertions:on"],
             "asan": ["--cc:clang", "--passC:-fsanitize=address", "--passL:-fsanitize=address"],
             "forced_trace": ["-d:bl808WifiForceAuthAssocPush", "-d:bl808WifiConnectTrace"]}[mode]
    result = subprocess.run([nim, "c", "-r", "--skipParentCfg:on", "--skipProjCfg:on",
        "--skipUserCfg:on", "--checks:on", "-d:bl808WifiNimFw", f"--path:{ROOT / 'src'}", *flags,
        f"--nimcache:{tmp_path / 'cache'}", f"-o:{tmp_path / 'check'}", str(path)],
        cwd=ROOT, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=90)
    assert result.returncode == 0, result.stdout


@pytest.mark.parametrize("case", CASES)
@pytest.mark.parametrize("mode", ["checked", "release", "asan", "forced_trace"])
def test_station_tx_build(tmp_path: Path, case: str, mode: str) -> None:
    run_case(tmp_path, case, mode)

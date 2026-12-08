# Keep queue admission, hardware completion and the protocol response separate.
# Commit and Confirm have separate records so a late Commit completion can
# still be recorded after the peer has advanced SM to Confirm.
type
  MgmtAdmission = enum mgmtSubmitting, mgmtQueued, mgmtQueueRejected
  MgmtMacResult = enum mgmtMacPending, mgmtAcked, mgmtNoAck, mgmtMacDiscarded, mgmtMacTimedOut
  MgmtPeerResult = enum mgmtPeerPending, mgmtPeerAccepted, mgmtPeerRejected, mgmtPeerTimedOut, mgmtPeerNotSent
  MgmtTxAttempt = object
    stamp, deadline: uint32
    admission: MgmtAdmission
    mac: MgmtMacResult
    peer: MgmtPeerResult
    retryDeferred: bool

const
  MgmtTxRetryBackoffUs = 40_000'u32
  MgmtTxNoAckGraceUs = 200_000'u32
  SaeConfirmRetryBackoffUs = 10_000'u32
  SaeTemporaryRefusalBackoffUs = 2_000_000'u32
  MgmtTxHardwareDone = 1'u32 shl 31
  MgmtTxSoftwareDone = 1'u32 shl 30
  MgmtTxHardwareAck = 1'u32 shl 23
  MgmtTxRetryLimit = 1'u32 shl 16

var
  saeRefusalDeferred: bool
  saeTxAttempts {.exportc: "nimfw_sae_tx_attempts".}: array[2, MgmtTxAttempt]
  assocTxAttempt {.exportc: "nimfw_assoc_tx_attempt".}: MgmtTxAttempt
  nimFwSaeTxStats {.exportc: "nimfw_sae_tx_stats", volatile.}: tuple[
    commits, confirms, admitted, rejected, acked, noAck, discarded,
    peerAccepted, peerRejected, peerTimeout, fastRecovery, retries, exhausted,
    completionTimeout: uint32]

  nimFwAssocTxStats {.exportc: "nimfw_assoc_tx_stats", volatile.}: tuple[
    submitted, admitted, rejected, acked, noAck, discarded, peerAccepted,
    peerRejected, peerTimeout, fastRecovery, retries, exhausted,
    completionTimeout: uint32]

when defined(bl808WifiPacketSnapshots) and defined(bl808WifiDiagSaeTx):
  proc bl808_mgmt_tx_snapshot(assoc, word: uint32): uint32 {.exportc, cdecl.} =
    if assoc != 0 and word < 13:
      return cast[ptr UncheckedArray[uint32]](addr nimFwAssocTxStats)[word]
    if assoc == 0 and word < 14:
      return cast[ptr UncheckedArray[uint32]](addr nimFwSaeTxStats)[word]

template countMgmtTx(attempt: ptr MgmtTxAttempt; field: untyped) =
  if attempt == addr assocTxAttempt: inc nimFwAssocTxStats.field
  else: inc nimFwSaeTxStats.field

proc mgmtTxAttempt(stamp: uint32): ptr MgmtTxAttempt =
  if stamp != 0:
    if assocTxAttempt.stamp == stamp: return addr assocTxAttempt
    for attempt in saeTxAttempts.mitems:
      if attempt.stamp == stamp: return addr attempt

proc saeTxBegin(stamp: uint32; sequence: uint16; responseDelay: uint32) =
  # A new Commit ends the previous Confirm exchange. A Confirm retry carries
  # forward verification of the peer's Confirm from the same exchange.
  if sequence == 1: saeTxAttempts[1] = default(MgmtTxAttempt)
  let slot = sequence.int - 1
  let peer = if sequence == 2 and saeTxAttempts[1].peer == mgmtPeerAccepted:
    mgmtPeerAccepted else: mgmtPeerPending
  saeTxAttempts[slot] = MgmtTxAttempt(stamp: stamp,
    deadline: macTimeNow() + responseDelay, peer: peer)
  if sequence == 1: inc nimFwSaeTxStats.commits
  else: inc nimFwSaeTxStats.confirms

proc assocTxBegin(stamp, responseDelay: uint32) =
  assocTxAttempt = MgmtTxAttempt(stamp: stamp, deadline: macTimeNow() + responseDelay)
  inc nimFwAssocTxStats.submitted

proc saeVerifiedConfirm(stamp: uint32): ptr MgmtTxAttempt =
  let confirm = addr saeTxAttempts[1]
  if stamp != 0 and confirm.stamp == stamp and confirm.peer == mgmtPeerAccepted:
    return confirm

proc saeScheduleConfirmDelivery(attempt: ptr MgmtTxAttempt) =
  if attempt != saeVerifiedConfirm(attempt.stamp) or
      not opCurrent(smOwn.op, attempt.stamp): return
  # Resume in the SM task. TX completion and peer verification can arrive in
  # either order, and both report through the same stamped response timer.
  if attempt.admission == mgmtQueueRejected or attempt.mac in {mgmtNoAck, mgmtMacDiscarded}:
    discard smArmResponse(attempt.stamp, SaeConfirmRetryBackoffUs)
  elif attempt.admission == mgmtQueued and attempt.mac == mgmtAcked:
    discard smArmResponse(attempt.stamp, 1)

proc mgmtTxShortenWait(attempt: ptr MgmtTxAttempt; waitUs: uint32) =
  if not opCurrent(smOwn.op, attempt.stamp) or attempt.peer != mgmtPeerPending or
      attempt.retryDeferred: return
  let now = macTimeNow()
  # Keep a grace period for a peer reply, which can arrive even if hardware
  # missed its ACK. Never move the existing response deadline later.
  if cast[int32](attempt.deadline - now) > waitUs.int32 and
      smArmResponse(attempt.stamp, waitUs):
    attempt.deadline = now + waitUs
    countMgmtTx(attempt, fastRecovery)

proc saeDeferTemporaryRefusal(stamp: uint32) =
  ## Give the AP time to retire its previous association. Defer at most
  ## once per exchange, and keep accepting a valid Commit while waiting.
  let commit = addr saeTxAttempts[0]
  if not saeRefusalDeferred and commit.stamp == stamp and
      commit.peer == mgmtPeerPending and smArmResponse(stamp, SaeTemporaryRefusalBackoffUs):
    saeRefusalDeferred = true
    commit.retryDeferred = true

proc mgmtTxAdmission(stamp: uint32; accepted: bool) =
  let attempt = mgmtTxAttempt(stamp)
  if attempt == nil or attempt.admission != mgmtSubmitting: return
  if accepted:
    attempt.admission = mgmtQueued
    countMgmtTx(attempt, admitted)
  else:
    attempt.admission = mgmtQueueRejected
    countMgmtTx(attempt, rejected)
  if not accepted or attempt.mac == mgmtMacDiscarded:
    mgmtTxShortenWait(attempt, MgmtTxRetryBackoffUs)
  elif attempt.mac == mgmtNoAck:
    mgmtTxShortenWait(attempt, MgmtTxNoAckGraceUs)
  saeScheduleConfirmDelivery(attempt)

proc mgmtTxComplete(env: pointer; status: uint32) {.cdecl.} =
  let attempt = mgmtTxAttempt(opEnvStamp(env))
  if attempt == nil or attempt.mac != mgmtMacPending or attempt.admission == mgmtQueueRejected:
    return
  if not txlFrameCallbackCurrent() or (status and (MgmtTxHardwareDone or MgmtTxSoftwareDone)) != MgmtTxHardwareDone:
    attempt.mac = mgmtMacDiscarded
    countMgmtTx(attempt, discarded)
  elif (status and (MgmtTxHardwareAck or MgmtTxRetryLimit)) == MgmtTxHardwareAck:
    attempt.mac = mgmtAcked
    countMgmtTx(attempt, acked)
  else:
    attempt.mac = mgmtNoAck
    countMgmtTx(attempt, noAck)
  if attempt.admission == mgmtQueued:
    case attempt.mac
    of mgmtMacDiscarded: mgmtTxShortenWait(attempt, MgmtTxRetryBackoffUs)
    of mgmtNoAck: mgmtTxShortenWait(attempt, MgmtTxNoAckGraceUs)
    else: discard
    saeScheduleConfirmDelivery(attempt)

proc mgmtTxPeerResponse(stamp: uint32; accepted: bool) =
  let attempt = mgmtTxAttempt(stamp)
  if attempt == nil or attempt.peer != mgmtPeerPending: return
  if accepted:
    attempt.peer = mgmtPeerAccepted
    countMgmtTx(attempt, peerAccepted)
    saeScheduleConfirmDelivery(attempt)
  else:
    attempt.peer = mgmtPeerRejected
    countMgmtTx(attempt, peerRejected)

proc mgmtTxResponseTimeout(stamp: uint32; exhausted: bool) =
  let attempt = mgmtTxAttempt(stamp)
  if attempt == nil or attempt.peer != mgmtPeerPending: return
  if attempt.admission == mgmtQueueRejected or attempt.mac == mgmtMacDiscarded:
    attempt.peer = mgmtPeerNotSent
  else:
    attempt.peer = mgmtPeerTimedOut
    countMgmtTx(attempt, peerTimeout)
    if attempt.mac == mgmtMacPending:
      attempt.mac = mgmtMacTimedOut
      countMgmtTx(attempt, completionTimeout)
  if exhausted: countMgmtTx(attempt, exhausted)
  else: countMgmtTx(attempt, retries)

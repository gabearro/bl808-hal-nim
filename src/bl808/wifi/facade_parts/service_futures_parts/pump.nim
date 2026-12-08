proc wifiServiceAwaitingProgress(): bool =
  let hasPending =
    (wifiScanFuture != nil and not wifiScanFuture.finished) or
    (wifiConnectFuture != nil and not wifiConnectFuture.finished) or
    (wifiStaIdleFuture != nil and not wifiStaIdleFuture.finished) or
    (wifiDisconnectFuture != nil and not wifiDisconnectFuture.finished) or
    wifiDisconnectIssuePending
  # The peer indication can clear the host link before SM's cleanup replies
  # or station-delete retry timer arrive. Keep servicing that firmware owner.
  hasPending or sm_state == SmDisconnectingState

proc wifiServiceWanted(): bool =
  wifiServiceAwaitingProgress() or wifiApEnabled or wifiBackendConnected()

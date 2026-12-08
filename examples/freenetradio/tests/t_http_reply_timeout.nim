import ../http_reply_timeout, ../netstate

block idleBudget:
  doAssert idleBudgetMs(0, 500, 0) == 5_000
  doAssert idleBudgetMs(-74, 500, 0) == 5_000
  doAssert idleBudgetMs(-75, 500, 0) == 15_000
  doAssert idleBudgetMs(-55, 3_000, 0) == 9_000
  doAssert idleBudgetMs(-55, 500, 3) == 11_000
  doAssert idleBudgetMs(-85, 7_000, 0) == 21_000
  doAssert idleBudgetMs(-85, high(uint32), high(uint8)) == ReplyLimitMs

block signalFreshness:
  var connection = NetState(linkUp: true, rssiDbm: -86, rssiAtMs: 100)
  doAssert connection.stationRssi(6_099) == -86
  doAssert connection.stationRssi(6_100) == 0
  connection.linkUp = false
  doAssert connection.stationRssi(200) == 0

block acknowledgementsAndRefills:
  var timer: ReplyTimer
  timer.start(0)
  timer.noteQueueStart(0)
  doAssert not timer.expired(4_999, 0, 800, ReplyLimitMs, -55, 500, 0)
  # Refilling the queue to the same level does not hide actual TCP progress.
  doAssert timer.expired(5_000, 0, 800, ReplyLimitMs, -55, 500, 0)
  doAssert not timer.expired(5_000, 4_999, 800, ReplyLimitMs, -55, 500, 0)
  doAssert timer.expired(9_999, 4_999, 900, ReplyLimitMs, -55, 500, 0)
  doAssert not timer.expired(9_999, 4_999, 900, ReplyLimitMs, -80, 500, 0)
  doAssert not timer.expired(9_999, 4_999, 900, ReplyLimitMs, -55, 3_000, 0)

block deferredAndBounded:
  var timer: ReplyTimer
  timer.start(100)
  doAssert not timer.expired(20_000, 0, 0, ReplyLimitMs, -55, 500, 0)
  timer.noteQueueStart(25_000)
  doAssert not timer.expired(29_999, 20_000, 800, ReplyLimitMs, -55, 500, 0)
  doAssert timer.expired(30_000, 20_000, 800, ReplyLimitMs, -55, 500, 0)
  doAssert not timer.expired(30_099, 30_098, 800, ReplyLimitMs, -55, 500, 0)
  doAssert timer.expired(30_100, 30_099, 800, ReplyLimitMs, -85, 12_000, 6)
  doAssert not timer.expired(30_100, 30_099, 800, DiagReplyLimitMs, -85, 12_000, 6)
  doAssert timer.expired(60_100, 60_099, 800, DiagReplyLimitMs, -85, 12_000, 6)

echo "HTTP reply timeout tests passed"

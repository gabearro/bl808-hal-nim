## FreeNetRadio's bounded HTTP connection pool on port 80. Firmware only.
##
## Each connection carries one request. It has a deadline to receive the
## request and a separate deadline for the reply, including the final TCP
## acknowledgements. The reply's idle budget adapts to Wi-Fi and TCP
## conditions. Receive callbacks fill the request buffer directly. The task
## handles routing and replies, starting at a different slot each pass.

import bl808/kernel/cps
import bl808/kernel/log
import bl808/kernel/lwipcore
import ./httpd, ./tcpconn, ./netio, ./netstate, ./timebase, ./diag,
       ./http_reply_timeout
when defined(bl808m0) and defined(radioProfiler):
  import bl808/kernel/profiler

const
  HttpPort = 80'u16
  HttpConns = 6
  # Keep page segments small while leaving room for a typical status
  # response and its headers in a single segment.
  HttpSendMss = if defined(radioWeakLink): 256'u16 else: 512'u16
  HttpQueuedBytes = if defined(radioWeakLink): 2 * HttpSendMss.int else: 0
  RequestMs = (if DiagEnabled: 60_000'u64 else: 5_000'u64)
  FirstByteMs = 5_000'u64
  IdleReuseMs = 1_000'u64
  ResponseMs = (if DiagEnabled or defined(radioWeakLink): DiagReplyLimitMs else: ReplyLimitMs)
  BusyPollMs = 2
  IdlePollMs = 20

type
  HttpPhase = enum
    hpFree, hpRequest, hpReply, hpDrain

  Slot = object
    conn: TcpConn            # reused for each connection assigned to this slot
    exchange: ptr Exchange   # allocated once, at start
    phase: HttpPhase
    acceptedAtMs: uint64
    checkedBytes: int
    replyTimer: ReplyTimer

var
  listener: ptr TcpPcb
  slots: array[HttpConns, Slot]
  firstSlot: int

proc releaseSlot(s: var Slot; graceful: bool) =
  if s.phase != hpDrain: finish(s.exchange[])
  if graceful:
    s.conn.close()
  else:
    s.conn.abort()
  s.phase = hpFree

proc receiveRequest(ctx: pointer; p: ptr Pbuf; size: uint16) {.nimcall.} =
  let x = cast[ptr Exchange](ctx)
  let room = x[].requestSpace()
  let count = min(size, room.size)
  if count > 0:
    x[].received(pbufCopyPartial(p, room.data, count, 0))

proc onAccept(arg: pointer; pcb: ptr TcpPcb; err: ErrT): ErrT {.cdecl.} =
  if err != ErrOk or pcb == nil: return ErrOk
  let now = nowMs()
  var available, idle: ptr Slot
  for s in slots.mitems:
    if s.phase == hpFree or s.conn.state() != csConnected or
        (s.phase == hpDrain and s.conn.txQueued() == 0):
      available = addr s
      break
    # An idle browser preconnect can yield its slot under pressure. Once a
    # request has started, its normal deadlines govern it.
    if s.phase == hpRequest and s.exchange[].requestBytes() == 0 and
        elapsedMs(s.acceptedAtMs, now) >= IdleReuseMs and
        (idle == nil or s.acceptedAtMs < idle.acceptedAtMs):
      idle = addr s
  if available == nil: available = idle
  if available == nil:
    tcpAbort(pcb)
    return ErrAbrt
  if available.phase != hpFree:
    available[].releaseSlot(graceful = available.phase == hpDrain)
  available.exchange[].reset()
  available.acceptedAtMs = now
  available.checkedBytes = 0
  available.phase = hpRequest
  available.conn.adopt(pcb, HttpSendMss, HttpQueuedBytes)
  ErrOk

proc service(s: var Slot) =
  let now = nowMs()
  if s.conn.state() != csConnected:
    s.releaseSlot(graceful = false)
    return
  if s.phase == hpRequest:
    let received = s.exchange[].requestBytes()
    let age = elapsedMs(s.acceptedAtMs, now)
    if age >= RequestMs or (received == 0 and age >= FirstByteMs):
      s.releaseSlot(graceful = false)
      return
    if received != s.checkedBytes:
      s.checkedBytes = received
      if s.exchange[].beginReply():
        s.phase = hpReply
        s.replyTimer.start(now)
    if s.phase == hpRequest:
      if s.conn.receiveClosed(): s.releaseSlot(graceful = true)
      return

  let beforePump = s.conn.txQueued()
  if s.phase != hpDrain:
    let over = pumpReply(s.exchange[], cast[pointer](s.conn), ioQueue)
    if over:
      finish(s.exchange[])
      s.phase = hpDrain

  let queued = s.conn.txQueued()
  if beforePump == 0 and queued > 0:
    s.replyTimer.noteQueueStart(now)
  if queued > beforePump:
    s.conn.flushOutput()
  if s.phase == hpDrain and queued == 0:
    s.releaseSlot(graceful = true)
  else:
    let retry = s.conn.retryState()
    if s.replyTimer.expired(now, s.conn.lastAckMs(), queued, ResponseMs, net.stationRssi(now),
                            retry.timeoutMs, retry.retries):
      s.releaseSlot(graceful = false)

proc httpPoll(): uint64 =
  ## Serve what can be served now; returns when to come back, in ms.
  when defined(bl808m0) and defined(radioProfiler):
    expireProfile()
  if listener == nil:
    # Like upstream, the server starts once the network is configured.
    if not configUp(): return IdlePollMs
    listener = listen(HttpPort, HttpConns.uint8, onAccept)
    if listener == nil: return IdlePollMs
    logInfo "Serving on http://":
      lU32(net.ip[0]); lChar('.'); lU32(net.ip[1]); lChar('.')
      lU32(net.ip[2]); lChar('.'); lU32(net.ip[3]); lChar('/')
  result = IdlePollMs
  for offset in 0 ..< HttpConns:
    let s = addr slots[(firstSlot + offset) mod HttpConns]
    if s.phase != hpFree:
      service(s[])
      if s.phase == hpReply: result = BusyPollMs
  firstSlot = (firstSlot + 1) mod HttpConns

proc httpTask(): CpsVoidFuture {.cps.} =
  while true:
    var waitMs: uint64
    timed(slHttp): waitMs = httpPoll()
    await sleepMs(waitMs)

proc httpStart*() =
  for s in slots.mitems:
    s.exchange = createShared(Exchange)
    s.conn = newRequestConn(s.exchange, receiveRequest)
  discard httpTask()

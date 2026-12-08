## lwIP raw-API TCP as polled, non-blocking byte streams: the stream
## client's connection and the web server's listener and connections.
## Firmware only.
##
## Everything runs in task context (lwIP is NO_SYS and is polled from the
## scheduler), so no locking. The stream client copies into a receive ring.
## The HTTP server takes bytes directly into its one-request buffer.
##
## The stream ring is as long as lwIP's window (`TCP_WND`), and `tcpRecved` hands
## back what the reader takes out, so the two stay in step. Throughput is at
## most window / round-trip time, and upstream gives the stream its whole
## 10 KB buffer as the window for that reason (radio.rs, `NET_LEN`: 4 KB
## carried 128 kbit/s at only about 10 KB/s). The repo's Wi-Fi lwIP profile
## defaults to two segments; `freenetradio.nims` builds the radio with
## `TCP_WND` = 10240.

import bl808/kernel/lwipcore
import ./netio, ./timebase

type
  TcpRequestSink* = proc(ctx: pointer; p: ptr Pbuf; size: uint16) {.nimcall.}
    ## Take request data from the pbuf during the receive callback. TCP owns
    ## the pbuf and frees it after the sink returns.

  TcpConn* = ref object
    pcb: ptr TcpPcb
    state: ConnState
    rx: seq[byte]             ## ring
    rxHead, rxCount: int
    requestSink: TcpRequestSink
    requestCtx: pointer
    requestReceived: uint16   ## bytes whose receive credit is held until close
    lastAckAtMs: uint64
    maxQueuedBytes: int
    peerClosed: bool          ## FIN received
    failed: bool              ## reset, aborted or timed out
    held: bool                ## lwIP's callbacks hold a reference

proc hold(c: TcpConn) =
  ## Keep `c` alive while lwIP has its address as the callback argument.
  if not c.held:
    c.held = true
    GC_ref(c)

proc release(c: TcpConn) =
  if c.held:
    c.held = false
    GC_unref(c)

proc onRecv(arg: pointer; pcb: ptr TcpPcb; p: ptr Pbuf; err: ErrT): ErrT {.cdecl.} =
  let c = cast[TcpConn](arg)
  if p == nil:
    c.peerClosed = true
    return ErrOk
  let size = pbufTotLen(p)
  if c.requestSink != nil:
    c.requestSink(c.requestCtx, p, size)
    # HTTP handles one bounded request. Hold the receive credit to limit
    # how much trailing data the peer can send during a slow reply.
    c.requestReceived += size
    discard pbufFree(p)
    return ErrOk
  let n = size.int
  let cap = c.rx.len
  if n > cap - c.rxCount:
    # No room (the window should have prevented it): lwIP keeps the segment
    # and offers it again later.
    return ErrMem
  let tail = (c.rxHead + c.rxCount) mod cap
  let first = min(n, cap - tail)
  discard pbufCopyPartial(p, addr c.rx[tail], first.uint16, 0)
  if n > first:
    discard pbufCopyPartial(p, addr c.rx[0], (n - first).uint16, first.uint16)
  c.rxCount += n
  discard pbufFree(p)
  ErrOk

proc onErr(arg: pointer; err: ErrT) {.cdecl.} =
  # lwIP has already freed the pcb.
  let c = cast[TcpConn](arg)
  c.pcb = nil
  c.failed = true
  c.state = csFailed
  c.release()

proc onConnected(arg: pointer; pcb: ptr TcpPcb; err: ErrT): ErrT {.cdecl.} =
  let c = cast[TcpConn](arg)
  c.state = csConnected
  ErrOk

proc onSent(arg: pointer; pcb: ptr TcpPcb; acknowledged: uint16): ErrT {.cdecl.} =
  if acknowledged > 0:
    cast[TcpConn](arg).lastAckAtMs = nowMs()
  ErrOk

proc attach(c: TcpConn; pcb: ptr TcpPcb) =
  c.pcb = pcb
  c.lastAckAtMs = 0
  c.peerClosed = false
  c.failed = false
  c.hold()
  tcpArg(pcb, cast[pointer](c))
  tcpRecv(pcb, onRecv)
  tcpSent(pcb, onSent)
  tcpErr(pcb, onErr)

proc detach(c: TcpConn): ptr TcpPcb =
  ## Take the pcb back from the connection, with no callbacks left on it.
  result = c.pcb
  c.pcb = nil
  if result != nil:
    tcpArg(result, nil)
    tcpRecv(result, nil)
    tcpSent(result, nil)
    tcpErr(result, nil)
  c.release()

proc finished(c: TcpConn) =
  ## Common end of `close` and `abort`.
  c.state = csIdle
  c.rxHead = 0
  c.rxCount = 0
  c.requestReceived = 0

proc newTcpConn*(): TcpConn =
  ## An unconnected connection. Its receive buffer is lwIP's window, so what
  ## lwIP accepts always fits.
  TcpConn(rx: newSeq[byte](TcpWnd.int))

proc newRequestConn*(ctx: pointer; sink: TcpRequestSink): TcpConn =
  ## A reusable HTTP connection with storage owned by the request parser.
  TcpConn(requestCtx: ctx, requestSink: sink)

proc adopt*(c: TcpConn; pcb: ptr TcpPcb; maxSendMss: uint16; maxQueuedBytes: int) =
  ## Attach an accepted PCB to an idle connection.
  if maxSendMss != 0: tcpLimitSendMss(pcb, maxSendMss)
  c.maxQueuedBytes = maxQueuedBytes
  c.state = csConnected
  c.attach(pcb)

proc abort*(c: TcpConn) =
  ## Drop the connection at once (RST).
  let pcb = c.detach()
  if pcb != nil: tcpAbort(pcb)
  c.finished()

proc close*(c: TcpConn) =
  ## Send what is queued, then FIN; the connection is finished with.
  let unread = c.rxCount + c.requestReceived.int
  let pcb = c.detach()
  if pcb != nil:
    # lwIP takes a window short of `TCP_WND` to mean unread data and answers
    # the close with a reset, which could also cut off what was just sent:
    # return any remaining receive credit before closing.
    if unread > 0: tcpRecved(pcb, unread.uint16)
    if tcpClose(pcb) != ErrOk: tcpAbort(pcb)
  c.finished()

proc connect*(c: TcpConn; ip: uint32; port: uint16) =
  ## Start connecting (`ip` in network byte order); watch `state`.
  c.abort()
  c.maxQueuedBytes = 0
  let pcb = tcpNew()
  if pcb == nil:
    c.state = csFailed
    return
  c.attach(pcb)
  var address = IpAddr(address: ip)
  if tcpConnect(pcb, addr address, port, onConnected) == ErrOk:
    c.state = csPending
  else:
    c.abort()
    c.state = csFailed

proc state*(c: TcpConn): ConnState = c.state

proc receiveClosed*(c: TcpConn): bool = c.peerClosed

proc queueSend(c: TcpConn; data: ptr UncheckedArray[byte]; len: int;
               flags: uint8): int =
  ## Queue up to `len` bytes: the count taken, 0 if the send buffer is
  ## full, or `IoClosed` / `IoError`.
  if c.pcb == nil or c.state != csConnected: return IoError
  var room = tcpSndbuf(c.pcb).int
  if c.maxQueuedBytes > 0:
    room = min(room, room + c.maxQueuedBytes - TcpSndBuf.int)
  var n = min(min(len, room), 0xFFFF)
  if n <= 0: return 0
  var err = tcpWrite(c.pcb, data, n.uint16, flags)
  if err == ErrMem:
    # The byte window can have room while the shared segment pool is full for
    # this write. lwIP leaves the queue untouched when allocation fails.
    let segment = tcpSendMss(c.pcb).int
    if segment > 0 and segment < n:
      n = segment
      err = tcpWrite(c.pcb, data, n.uint16, flags)
    if err == ErrMem: return 0
  if err != ErrOk: return IoError
  n

proc flushOutput*(c: TcpConn) =
  if c.pcb != nil: discard tcpOutput(c.pcb)

proc send*(c: TcpConn; data: ptr UncheckedArray[byte]; len: int): int =
  result = c.queueSend(data, len, TcpWriteFlagCopy)
  if result > 0: c.flushOutput()

proc recv*(c: TcpConn; buf: ptr UncheckedArray[byte]; cap: int): int =
  ## Read up to `cap` bytes: the count, 0 if nothing has arrived, `IoClosed`
  ## once the peer has closed and everything was read, or `IoError`.
  if c.rxCount > 0:
    let n = min(cap, c.rxCount)
    let first = min(n, c.rx.len - c.rxHead)
    if first > 0: copyMem(buf, addr c.rx[c.rxHead], first)
    if n > first: copyMem(addr buf[first], addr c.rx[0], n - first)
    c.rxHead = (c.rxHead + n) mod c.rx.len
    c.rxCount -= n
    if c.pcb != nil: tcpRecved(c.pcb, n.uint16)   # reopen the window by that much
    return n
  if c.failed: IoError
  elif c.peerClosed: IoClosed
  elif c.state != csConnected: IoError
  else: 0

proc rxQueued*(c: TcpConn): int = c.rxCount
  ## Received, not yet read.

proc txQueued*(c: TcpConn): int =
  ## Bytes queued for TCP, including those waiting for acknowledgement.
  if c.pcb == nil: 0 else: TcpSndBuf.int - tcpSndbuf(c.pcb).int

proc lastAckMs*(c: TcpConn): uint64 {.inline.} = c.lastAckAtMs

proc retryState*(c: TcpConn): tuple[timeoutMs: uint32, retries: uint8] =
  if c.pcb != nil:
    tcpRetryState(c.pcb, addr result.timeoutMs, addr result.retries)

proc ioQueue*(ctx: pointer; data: ptr UncheckedArray[byte]; len: int): int {.nimcall.} =
  ## Reserve room for the next HTTP chunk in the same TCP segment.
  cast[TcpConn](ctx).queueSend(data, len, TcpWriteFlagCopy or TcpWriteFlagMore)

proc listen*(port: uint16; backlog: uint8; accept: TcpAcceptFn): ptr TcpPcb =
  ## Listen on `port` with a bounded TCP handshake backlog. nil on failure.
  let pcb = tcpNew()
  if pcb == nil: return nil
  var any = ipAddrAny()
  if tcpBind(pcb, addr any, port) != ErrOk:
    tcpAbort(pcb)
    return nil
  let listening = tcpListenWithBacklog(pcb, backlog)  # replaces the PCB
  if listening == nil:
    tcpAbort(pcb)
    return nil
  tcpAccept(listening, accept)
  listening

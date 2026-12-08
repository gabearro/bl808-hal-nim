"""Exercise FreeNetRadio writes when the TCP segment pool limits admission."""

from pathlib import Path

from test_wifi_disconnect_tx import ROOT, procedure
from test_wifi_message_allocation import run_program


def test_radio_tcp_write_retries_with_one_segment(tmp_path: Path) -> None:
    source = (ROOT / "examples/freenetradio/tcpconn.nim").read_text()
    platform = r'''
type
  TcpPcb = object
  TcpConn = ref object
    pcb: ptr TcpPcb
    state: int
    maxQueuedBytes: int

const csConnected = 1
const ErrOk = 0
const ErrMem = -1
const IoError = -2
const TcpSndBuf = 2920
var
  pcb: TcpPcb
  room = 2920'u16
  segments: int
  calls: seq[uint16]
  fatal: bool

proc tcpSndbuf(pcb: ptr TcpPcb): uint16 = room
proc tcpSendMss(pcb: ptr TcpPcb): uint16 = 256
proc tcpWrite(pcb: ptr TcpPcb; data: pointer; size: uint16; flags: uint8): int =
  doAssert flags == 3
  calls.add size
  if fatal: return IoError
  let needed = (size.int + 255) div 256
  if needed > segments: return ErrMem
  segments -= needed
  room -= size
  ErrOk
'''
    checks = r'''
let conn = TcpConn(pcb: addr pcb, state: csConnected)
var data: array[4096, byte]
let payload = cast[ptr UncheckedArray[byte]](addr data[0])

segments = 8
doAssert conn.queueSend(payload, data.len, 3) == 256
doAssert calls == @[2920'u16, 256]
doAssert room == 2664 and segments == 7

calls.setLen(0)
doAssert conn.queueSend(payload, 512, 3) == 512
doAssert calls == @[512'u16]

calls.setLen(0)
segments = 0
doAssert conn.queueSend(payload, 512, 3) == 0
doAssert calls == @[512'u16, 256]

calls.setLen(0)
doAssert conn.queueSend(payload, 128, 3) == 0
doAssert calls == @[128'u16]

calls.setLen(0)
fatal = true
doAssert conn.queueSend(payload, 512, 3) == IoError
doAssert calls == @[512'u16]

fatal = false
calls.setLen(0)
conn.maxQueuedBytes = 512
segments = 8
room = TcpSndBuf - 256
doAssert conn.queueSend(payload, data.len, 3) == 256
doAssert conn.queueSend(payload, data.len, 3) == 0
doAssert calls == @[256'u16]
'''
    run_program(tmp_path, "firmware", platform + procedure(source, "queueSend") + checks)

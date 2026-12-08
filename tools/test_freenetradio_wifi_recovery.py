"""Run the radio's link supervisor with deterministic Wi-Fi and DHCP results."""

from pathlib import Path

import pytest

from test_wifi_disconnect_tx import ROOT, procedure
from test_wifi_message_allocation import run_program


RADIO = ROOT / "examples/freenetradio"
PLATFORM = r'''
type
  WifiError = enum wifiOk, wifiFail
  CpsFuture[T] = ref object
    finished, hasError: bool
    value: T
  Address = object
    address: uint32
  Netif = object
    ip, gateway: Address
  Statistics = object
    wifiReconnects: int

const ErrOk = 0
var
  iface: Netif
  stats: Statistics
  link, lease: bool
  channel: uint8
  connectResult, disconnectResult: CpsFuture[WifiError]
  joinChannels: seq[uint8]
  starts, stops, dhcpResult: int

proc read[T](f: CpsFuture[T]): T = f.value
proc wifiConnectAsync(ssid, password: string; channel: uint8;
    timeout: uint32): CpsFuture[WifiError] =
  joinChannels.add channel
  connectResult = CpsFuture[WifiError]()
  connectResult
proc wifiDisconnectAsync(timeout: uint32): CpsFuture[WifiError] =
  disconnectResult = CpsFuture[WifiError](finished: true, value: wifiOk)
  disconnectResult
proc associated(): bool = link
proc bl808_wifi_backend_connected(): cint = link.cint
proc wifiStationChannel(): uint8 = channel
proc wifiGetNetif(): pointer = addr iface
proc dhcpStart(netif: ptr Netif): int =
  doAssert netif == addr iface
  inc starts
  dhcpResult
proc dhcpStop(netif: ptr Netif) =
  doAssert netif == addr iface
  inc stops
proc dhcpSuppliedAddress(netif: ptr Netif): uint8 = lease.uint8
proc netifIp4Addr(netif: ptr Netif): ptr Address = addr netif.ip
proc netifIp4Gw(netif: ptr Netif): ptr Address = addr netif.gateway
proc etharpGratuitous(netif: ptr Netif): int = 0
proc logDhcp() = discard
template logWarn(message: string) = discard
template logWarn(message: string; body: untyped) = discard
template logInfo(message: string; body: untyped) = discard
'''

CHECKS = r'''
setFakeTimeUs(1000)
ctl = NetCtl(stage: nsJoin, joinHint: 6)
netStep()
doAssert joinChannels == @[6'u8]
connectResult.finished = true
connectResult.value = wifiFail
netStep() # nsJoining -> nsLeaving
netStep() # nsLeaving -> nsBackoff
netStep() # immediate first retry
netStep()
doAssert joinChannels == @[6'u8, 0]

link = true
channel = 11
connectResult.finished = true
netStep() # nsJoining -> nsWpa
netStep() # start DHCP
doAssert ctl.stage == nsUp and net.linkUp and starts == 1
doAssert ctl.joinHint == 0 # Association alone does not save a channel hint.
advanceFakeTimeMs(DhcpTimeoutMs - 1)
netStep()
doAssert starts == 1
dhcpResult = -1
advanceFakeTimeMs(1)
netStep()
doAssert starts == 2 and stops == 0 and net.linkUp and ctl.stage == nsUp
advanceFakeTimeMs(PollMs)
netStep()
doAssert starts == 2 # A local DHCP restart failure does not busy-loop.
dhcpResult = ErrOk
advanceFakeTimeMs(DhcpTimeoutMs)
netStep()
doAssert starts == 3 and net.linkUp and stops == 0

lease = true
iface.ip.address = 0x2a00a8c0'u32
netStep()
doAssert net.hasIp and ctl.joinHint == 11
link = false
lease = false
netStep()
advanceFakeTimeMs(LinkLostConfirmMs - 1)
netStep()
doAssert stops == 0 and ctl.stage == nsUp
advanceFakeTimeMs(1)
netStep()
doAssert not net.linkUp and not net.hasIp and stops == 1 and stats.wifiReconnects == 1
netStep()
netStep()
netStep()
doAssert joinChannels == @[6'u8, 0, 11]
'''


@pytest.mark.parametrize("mode", ["checked", "firmware", "asan"])
def test_radio_link_recovery_without_ap(tmp_path: Path, mode: str) -> None:
    net_task = (RADIO / "net_task.nim").read_text()
    declarations = net_task[net_task.index("const\n"):net_task.index("var ctl: NetCtl")]
    steps = "".join(procedure(net_task, name) for name in
                    ("octets", "finished", "leave", "updateLease", "netStep"))
    imports = "".join(f'import "{RADIO / name}"\n' for name in ("timebase.nim", "netstate.nim"))
    run_program(tmp_path, mode, imports + PLATFORM + declarations + "var ctl: NetCtl\n" + steps + CHECKS)

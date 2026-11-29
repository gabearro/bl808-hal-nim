## Shared link probe for the native and historical vendor builds.
## Enable WifiFootprintRuntime to measure heap and stack on the target.

import bl808/[startup, core, wifi]
import bl808/kernel/alloc
when defined(bl808WifiNimFw):
  import bl808/kernel/lwipcore

when defined(WifiFootprintRuntime):
  import std/volatile
  import bl808/[glb, gpio, uart]

  const
    WifiFootprintSsid {.strdefine.} = ""
    WifiFootprintPassword {.strdefine.} = ""
    StackPattern = 0x5C84A69E'u32
    StackGuardBytes = 128
    StackPaintMargin = 64
    CompleteMagic = 0x574D454D'u32

  type
    Phase = enum
      boot, initialize, scan, connect, disconnect, apStart, apStop
    MemorySample = object
      status, heapUsed, heapPeak, stackPeak: uint32
    MemoryProbe = object
      magic, sampleCount, scanResults: uint32
      connectStatus, connectReason: int32
      samples: array[Phase, MemorySample]

  var
    stackStart {.importc: "_sstack".}: uint32
    stackTop {.importc: "_estack".}: uint32
    wifiFootprintRuntime {.exportc.}: MemoryProbe

  static:
    doAssert WifiFootprintSsid.len > 0
    doAssert WifiFootprintPassword.len >= 8

  template stackFloor(): uint =
    cast[uint](addr stackStart) + StackGuardBytes.uint

  proc paintStack() {.noinline.} =
    var sp: uint
    {.emit: ["asm volatile(\"mv %0, sp\" : \"=r\"(", sp, "));"].}
    var address = stackFloor()
    while address + StackPaintMargin.uint < sp:
      volatileStore(cast[ptr uint32](address), StackPattern)
      address += sizeof(uint32).uint

  proc sample(phase: Phase; passed: bool) =
    let top = cast[uint](addr stackTop)
    var address = stackFloor()
    while address < top and volatileLoad(cast[ptr uint32](address)) == StackPattern:
      address += sizeof(uint32).uint
    wifiFootprintRuntime.samples[phase] = MemorySample(
      status: uint32(not passed),
      heapUsed: tlsfGetUsed().uint32,
      heapPeak: tlsfGetHighWater().uint32,
      stackPeak: uint32(top - address))
    wifiFootprintRuntime.sampleCount = phase.ord.uint32 + 1

  when defined(bl808WifiNimFw):
    template poll() = bl808_wifi_backend_poll(8)
    template scanDone(): bool = bl808_wifi_backend_scan_done_count() != 0
    template scanCount(): uint32 = bl808_wifi_backend_scan_count()
    template connectDone(): bool = bl808_wifi_backend_connect_done() != 0
    template connected(): bool = bl808_wifi_backend_connected() != 0
    template connectStatus(): int32 = bl808_wifi_backend_last_status().int32
    template connectReason(): int32 = bl808_wifi_backend_last_reason().int32
  else:
    template poll() = bl808_wifi_vendor_poll(8)
    template scanDone(): bool = bl808_wifi_vendor_scan_done_count() != 0
    template scanCount(): uint32 = bl808_wifi_vendor_scan_count()
    template connectDone(): bool = bl808_wifi_vendor_connect_done() != 0
    template connected(): bool = bl808_wifi_vendor_connected() != 0
    template connectStatus(): int32 = bl808_wifi_vendor_last_status().int32
    template connectReason(): int32 = bl808_wifi_vendor_last_reason().int32

  proc runMemoryProbe() =
    enableAllPeriphClocks()
    enablePeriphClock(periphUart0)
    setMcuXclkSource(mcuXclkXtal)
    setUartClock(true, uartClkXclk, 0)
    gpioSetupUart(14, 15)
    discard initUart(uart0, UartConfig(baudRate: 230_400, dataBits: data8,
      stopBits: stop1, parity: parityNone), 40_000_000)

    sample(boot, true)
    let initialized = wifiInit() == wifiOk
    sample(initialize, initialized)
    if not initialized:
      return

    var iface = wifi_mgmr_sta_enable()
    let scanStarted = iface != nil and wifi_mgmr_scan(addr iface, nil) == 0
    if scanStarted:
      for _ in 0 ..< 30_000:
        poll()
        if scanDone(): break
        delayUs(1000)
    wifiFootprintRuntime.scanResults = scanCount()
    sample(scan, scanStarted and scanDone() and scanCount() > 0)

    let connectStarted = iface != nil and wifi_mgmr_sta_connect(addr iface,
      WifiFootprintSsid.cstring, WifiFootprintPassword.cstring, nil, nil, 0, 0) == 0
    if connectStarted:
      for _ in 0 ..< 30_000:
        poll()
        when defined(bl808WifiNimFw):
          wifi_nimfw_service_tx(8)
        if connectDone(): break
        delayUs(1000)
    wifiFootprintRuntime.connectStatus = connectStatus()
    wifiFootprintRuntime.connectReason = connectReason()
    sample(connect, connectStarted and connected())
    sample(disconnect, wifiDisconnect() == wifiOk)
    sample(apStart, wifiStartAp("bl808-memory-probe", "memory-measurement", 1) == wifiOk)
    sample(apStop, wifiStopAp() == wifiOk)

proc main() {.exportc, cdecl.} =
  when defined(WifiFootprintRuntime):
    paintStack()
  systemInit()
  heapInit()
  when defined(bl808WifiNimFw):
    lwipInit()
  when defined(WifiFootprintRuntime):
    runMemoryProbe()
    volatileStore(addr wifiFootprintRuntime.magic, CompleteMagic)
  else:
    if wifiInit() == wifiOk:
      var iface = wifi_mgmr_sta_enable()
      discard wifi_mgmr_scan(addr iface, nil)
      discard wifi_mgmr_sta_connect(addr iface, "footprint-sta", "measurement-only",
                                     nil, nil, 0, 6)
      discard wifi_mgmr_sta_netif_get()
      discard wifi_mgmr_sta_disconnect()
      discard wifi_mgmr_ap_start(addr iface, "footprint-ap", 0, "measurement-only", 6)
      discard wifi_mgmr_ap_stop(addr iface)
  while true:
    {.emit: """asm volatile("wfi");""".}

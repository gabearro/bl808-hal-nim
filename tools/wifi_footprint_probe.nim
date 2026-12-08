## Link and runtime memory probe for the native CPS Wi-Fi build.
## Enable WifiFootprintRuntime to measure heap and stack on the target.

import bl808/[startup, core, wifi]
import bl808/kernel/cps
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

  proc runMemoryProbe(): CpsVoidFuture {.cps.} =
    enableAllPeriphClocks()
    enablePeriphClock(periphUart0)
    setMcuXclkSource(mcuXclkXtal)
    setUartClock(true, uartClkXclk, 0)
    gpioSetupUart(14, 15)
    discard initUart(uart0, UartConfig(baudRate: 230_400, dataBits: data8,
      stopBits: stop1, parity: parityNone), 40_000_000)

    sample(boot, true)
    let initStatus = await wifiInitAsync()
    sample(initialize, initStatus == wifiOk)
    if initStatus == wifiOk:
      let results = await wifiScanAsync()
      wifiFootprintRuntime.scanResults = results
      sample(scan, results > 0)

      let connectResult = await wifiConnectAsync(WifiFootprintSsid, WifiFootprintPassword)
      wifiFootprintRuntime.connectStatus = bl808_wifi_backend_last_status().int32
      wifiFootprintRuntime.connectReason = bl808_wifi_backend_last_reason().int32
      sample(connect, connectResult == wifiOk)
      let disconnectResult = await wifiDisconnectAsync()
      sample(disconnect, disconnectResult == wifiOk)
      let startResult = await wifiStartApAsync("bl808-memory-probe", "memory-measurement", 1)
      sample(apStart, startResult == wifiOk)
      let stopResult = await wifiStopApAsync()
      sample(apStop, stopResult == wifiOk)
    volatileStore(addr wifiFootprintRuntime.magic, CompleteMagic)
else:
  proc linkWifiApis(): CpsVoidFuture {.cps.} =
    let status = await wifiInitAsync()
    if status == wifiOk:
      discard await wifiScanAsync()
      discard await wifiConnectAsync("footprint-sta", "measurement-only", 6)
      discard wifiGetNetif()
      discard await wifiDisconnectAsync()
      discard await wifiStartApAsync("footprint-ap", "measurement-only", 6)
      discard await wifiStopApAsync()

proc main() {.exportc, cdecl.} =
  when defined(WifiFootprintRuntime):
    paintStack()
  systemInit()
  heapInit()
  schedulerInit()
  lwipInit()
  when defined(WifiFootprintRuntime):
    discard runMemoryProbe()
  else:
    discard linkWifiApis()
  runScheduler()

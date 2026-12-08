var wifiInitializing: bool

proc wifiInitialize(): CpsFuture[WifiError] {.cps.} =
  await yieldNow()
  if not wifiInitialized:
    var conf: WifiConf
    let status = await wifiBackendBeginInit(addr conf)
    if status != 0: return wifiFail
    await sleepMs(200)
    if not wifiBackendFinishInit(): return wifiFail
    wifiInitialized = true
  staIface = await wifiBackendEnableSta()
  return if staIface != nil: wifiOk else: wifiFail

proc wifiInitAsync*(): CpsFuture[WifiError] =
  ## Initialize Wi-Fi after schedulerInit.
  if not wifiServiceHookInstalled:
    wifiInstallServiceHook()
  if not wifiServiceHookInstalled or wifiInitializing:
    return completedLocalFuture(wifiFail)
  wifiInitializing = true
  let operation = wifiInitialize()
  let future = newLocalCpsFuture[WifiError]()
  operation.addCallback(proc() =
    wifiInitializing = false
    # An abandoned waiter must not interrupt RF/interface initialization.
    if future.finished: return
    if operation.hasError:
      fail(future, operation.getError)
    else:
      complete(future, operation.read()))
  future

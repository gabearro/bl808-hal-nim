proc submitCommand(cmdMgr, cmd: pointer; wait: ptr CmdWait): cint =
  # The private queue consumes both allocations on every return path.
  let error = if cmdMgr == nil: Einval else: cmdMessageError(cmd)
  if error != 0:
    releaseOwnedCommand(cmd)
    return -error
  when defined(bl808WifiCmdTrace):
    c_printf("[WIFI-CMD] queue cmd=%p id=0x%x req=0x%x flags=0x%x\r\n",
             cmd, loadU16(cmd, CmdIdOff).cuint,
             loadU16(cmd, CmdReqidOff).cuint, loadU16(cmd, CmdFlagsOff).cuint)
  cmdMgrLock(cmdMgr)
  defer: cmdMgrUnlock(cmdMgr)
  if not cmdMgrAccepting(cmdMgr):
    releaseOwnedCommand(cmd)
    return -Epipe
  if loadU32(cmdMgr, MgrQueueSzOff) >= RwnxCmdMaxQueued or
      loadU32(cmdMgr, MgrQueueSzOff) >= loadU32(cmdMgr, MgrMaxQueueSzOff):
    releaseOwnedCommand(cmd)
    return -Enomem

  let head = ptrAt(cmdMgr, MgrCmdsOff)
  var deferred = false
  if not listEmpty(head):
    deferred = (loadU16(listPrev(head), CmdFlagsOff) and
      (RwnxCmdFlagWaitAck or RwnxCmdFlagWaitPush)) != 0
  var flags = loadU16(cmd, CmdFlagsOff) or RwnxCmdFlagWaitAck
  if deferred: flags = flags or RwnxCmdFlagWaitPush
  if (flags and RwnxCmdFlagReqCfm) != 0: flags = flags or RwnxCmdFlagWaitCfm
  storeU16(cmd, CmdFlagsOff, flags)
  storePtr(cmd, CmdCompleteOff, wait)
  storeI32(cmd, CmdResultOff, if wait == nil: 0'i32 else: Eintr)
  storeU32(cmd, CmdTknOff, loadU32(cmdMgr, MgrNextTknOff))
  storeU32(cmdMgr, MgrNextTknOff, loadU32(cmdMgr, MgrNextTknOff) + 1)
  listAddTail(cmd, head)
  storeU32(cmdMgr, MgrQueueSzOff, loadU32(cmdMgr, MgrQueueSzOff) + 1)
  if deferred: 0.cint else: pushCmdToFirmware(cmdMgr, cmd)

var cmdWaits: array[RwnxCmdMaxQueued, CmdWait]

proc cmdMgrQueue(cmdMgr, cmd: pointer): cint {.cdecl.} =
  # ABI submissions that need confirmation storage must use the CPS entry.
  if cmd != nil and ((loadU16(cmd, CmdFlagsOff) and RwnxCmdFlagNonblock) == 0 or
      loadPtr(cmd, CmdE2aMsgOff) != nil):
    releaseOwnedCommand(cmd)
    return -Einval
  submitCommand(cmdMgr, cmd, nil)

proc cmdMgrQueueAsync*(cmdMgr, cmd: pointer): CpsFuture[cint] =
  if cmdMgr == nil or cmd == nil:
    releaseOwnedCommand(cmd)
    return completedLocalFuture(-Einval)
  var wait: ptr CmdWait
  for slot in cmdWaits.mitems:
    if slot.future == nil:
      wait = addr slot
      break
  if wait == nil:
    releaseOwnedCommand(cmd)
    return completedLocalFuture(-Enomem)
  let future = newLocalCpsFuture[cint]()
  wait.future = future
  let waitMs =
    when defined(bl808MbedTlsProtectedDma):
      if loadU16(cmd, CmdIdOff) == APM_START_REQ: ProtectedApStartWaitTicks
      else: WifiCmdWaitTicks
    else: WifiCmdWaitTicks
  wait.timeout = addTimerMs(waitMs, proc() =
    cmdMgrLock(cmdMgr)
    defer: cmdMgrUnlock(cmdMgr)
    if wait.future == future:
      cmdMgrAbort(cmdMgr, cmd, Etimedout))
  let status = submitCommand(cmdMgr, cmd, wait)
  if status != 0 and wait.future == future:
    cancelTimer(wait.timeout)
    wait.future = nil
    complete(future, status)
  future.addCallback(proc() =
    if future.isCancelled:
      cmdMgrLock(cmdMgr)
      defer: cmdMgrUnlock(cmdMgr)
      if wait.future == future:
        cmdMgrAbort(cmdMgr, cmd, Eintr))
  future

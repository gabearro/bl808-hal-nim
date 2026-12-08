proc osMutexCreate(): pointer {.inline.} =
  let mutexCreate = cast[MutexCreateProc](opPtr(OpMutexCreateOff))
  if mutexCreate == nil: nil else: mutexCreate()

proc osMutexLock(mutex: pointer) {.inline.} =
  let mutexLock = cast[MutexLockProc](opPtr(OpMutexLockOff))
  if mutexLock != nil:
    discard mutexLock(mutex)

proc osMutexUnlock(mutex: pointer) {.inline.} =
  let mutexUnlock = cast[MutexUnlockProc](opPtr(OpMutexUnlockOff))
  if mutexUnlock != nil:
    discard mutexUnlock(mutex)

proc osFree(p: pointer) {.inline.} =
  let freeFn = cast[FreeProc](opPtr(OpFreeOff))
  if freeFn != nil:
    freeFn(p)

proc waitComplete(flags: uint16): bool {.inline.} =
  (flags and (RwnxCmdFlagWaitAck or RwnxCmdFlagWaitCfm)) == 0'u16

proc cmdMgrLock(cmdMgr: pointer) {.inline.} =
  osMutexLock(loadPtr(cmdMgr, MgrLockOff))

proc cmdMgrUnlock(cmdMgr: pointer) {.inline.} =
  osMutexUnlock(loadPtr(cmdMgr, MgrLockOff))

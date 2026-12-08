type
  # Private host callback: consumes the command and source, even on rejection.
  CmdQueueProc = proc(cmdMgr, cmd: pointer): cint {.cdecl.}
  CmdLlindProc = proc(cmdMgr, cmd: pointer): cint {.cdecl.}
  MsgCbProc = proc(blHw, cmd, msg: pointer): cint {.cdecl.}
  CmdMsgindProc = proc(cmdMgr, msg, cb: pointer): cint {.cdecl.}
  CmdVoidProc = proc(cmdMgr: pointer) {.cdecl.}

  CmdWait = object
    future: CpsFuture[cint]
    timeout: TimerId

  MutexCreateProc = proc(): pointer {.cdecl.}
  MutexLockProc = proc(mutex: pointer): int32 {.cdecl.}
  MutexUnlockProc = proc(mutex: pointer): int32 {.cdecl.}
  FreeProc = proc(p: pointer) {.cdecl.}

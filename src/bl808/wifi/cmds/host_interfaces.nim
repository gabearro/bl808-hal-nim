type BlOpsFuncs {.importc: "bl_ops_funcs_t", header: "bl_os_adapter.h".} = object
var g_bl_ops_funcs {.importc, header: "bl_os_adapter.h".}: BlOpsFuncs

proc c_memcpy(dest, src: pointer; n: csize_t): pointer
  {.importc: "memcpy", header: "<string.h>", cdecl.}
proc ipc_host_msg_push(env, msgBuf: pointer; len: uint16): cint {.importc, cdecl.}

when defined(bl808WifiCmdTrace):
  proc c_printf(fmt: cstring): cint
    {.importc: "printf", header: "<stdio.h>", cdecl, varargs, discardable.}

proc bl808_wifi_backend_signal_work() {.importc, cdecl, raises: [].}

proc c_memset(s: pointer; c: cint; n: csize_t): pointer
  {.importc: "memset", header: "<string.h>", cdecl.}
proc c_memcpy(dest, src: pointer; n: csize_t): pointer
  {.importc: "memcpy", header: "<string.h>", cdecl.}

proc bl_send_me_rate_config_req(blHw: ptr BlHw; staIdx: uint8; fixedRateCfg: uint16): cint
  {.importc, cdecl, header: "bl_msg_tx.h".}
proc bl_send_sm_disconnect_req(blHw: ptr BlHw): cint
  {.importc, cdecl, header: "bl_msg_tx.h".}
proc bl_msg_update_channel_cfg(code: cstring) {.importc, cdecl, header: "bl_msg_tx.h".}
proc bl_msg_get_channel_nums(): cint {.importc, cdecl, header: "bl_msg_tx.h".}
proc bl_get_fixed_channels_is_valid(channels: ptr uint16; channelNum: uint16): cint
  {.importc, cdecl, header: "bl_msg_tx.h".}

proc bl_platform_on(blHw: ptr BlHw): cint {.importc, cdecl, header: "bl_platform.h".}
proc bl_handle_dynparams(blHw: ptr BlHw): cint {.importc, cdecl, header: "bl_mod_params.h".}
proc bl_irqs_init(blHw: ptr BlHw): cint {.importc, cdecl, header: "bl_irqs.h".}
proc bl_irq_bottomhalf(blHw: ptr BlHw) {.importc, cdecl, header: "bl_irqs.h".}
proc bl_tx_try_flush(param: cint; txFcField: ptr KeTxFc) {.importc, cdecl, header: "bl_tx.h".}
proc ipc_host_enable_irq(env: pointer; value: uint32)
  {.importc, cdecl, header: "ipc_host.h".}
proc ipc_host_txdesc_left(env: pointer; queueIdx, userPos: cint): cint
  {.importc, cdecl, header: "ipc_host.h".}
proc bl_wifi_enable_irq(): cint {.importc, cdecl.}
proc bl_os_msleep(ms: uint32) {.importc, cdecl, header: "bl_os_private.h".}

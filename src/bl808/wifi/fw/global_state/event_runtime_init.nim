# The event index is the leading-zero count of the posted event word.
# The first thirteen events share the no-argument ABI. The other events
# derive their queue or event argument directly from the index.
type KeEventCallback = proc() {.cdecl.}

const kePlainEventHandlers: array[13, KeEventCallback] = [
  bl_reset_evt, mm_timer_schedule, ke_timer_schedule, ipc_emb_msg_evt,
  ke_task_schedule, mm_hw_idle_evt, mm_tbtt_evt, mm_tbtt_evt,
  rxu_swdesc_upload_evt, rxl_dma_evt, rxu_cntrl_evt, rxl_cntrl_evt, txl_frame_evt
]

proc keInvokeEvent(index: uint32): bool {.inline.} =
  case index
  of 0'u32 .. 12'u32: kePlainEventHandlers[index]()
  of 13'u32 .. 17'u32: txl_cfm_evt(uint8(17'u32 - index))
  of 18'u32 .. 22'u32: ipc_emb_tx_evt(22'u32 - index)
  of 23'u32 .. 24'u32: bl_event_handle(24'u32 - index)
  of 25'u32: bl_fw_statistic_dump()
  else: return false
  true

static: doAssert KE_EVT_MAX == 26

var wifiFwRuntimeInited* {.wifiCtrl.}: uint8

proc wifi_fw_runtime_init*() {.exportc, cdecl.} =
  ## Initialize wifi_fw runtime state once.
  ##
  ## CRITICAL: do NOT call NimMain() here. `_start` jumps directly to
  ## user `main()`, so NimMain has never been called. NimMain itself
  ## ends with `jal main`, so calling it here would recursively re-enter
  ## main → infinite recursion. Instead, call PreMain — it runs all the
  ## Nim global var initializers (which is what populates dispatch
  ## firmware configuration) and returns.
  if wifiFwRuntimeInited != 0:
    return
  {.emit: """
  extern void PreMain(void);
  PreMain();
  """.}
  wifiFwRuntimeInited = 1

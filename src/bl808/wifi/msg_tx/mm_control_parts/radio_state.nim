proc bl_send_mm_powersaving_req*(blHw: ptr BlHw; mode: cint): cint
    {.exportc, cdecl.} =
  sendByteRequest(blHw, MM_SET_PS_MODE_REQ, TASK_MM, SizeMmSetPsModeReq,
                  0, mode.uint8, MM_SET_PS_MODE_CFM)

proc bl_send_mm_denoise_req*(blHw: ptr BlHw; mode: cint): cint {.exportc, cdecl.} =
  sendByteRequest(blHw, MM_DENOISE_REQ, TASK_MM, SizeMmSetDenoiseReq,
                  0, mode.uint8, MM_SET_PS_MODE_CFM)

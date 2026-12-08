proc bl_send_scanu_raw_send*(blHw: pointer; pkt: ptr uint8; len: cint): CpsFuture[cint] {.cps.} =
  var cfm: uint32  # SCANU_RAW_SEND_CFM carries one 32-bit result
  let req = blMsgZalloc(SCANU_RAW_SEND_REQ, TASK_SCANU, DRV_TASK_ID, SizeScanuRawSendReq)
  if req == nil: return -Enomem
  storePtr(req, ScanuRawPktOff, pkt)
  storeU32(req, ScanuRawLenOff, len.uint32)
  let status = await blSendMsgAsync(blHw, req, 1, SCANU_RAW_SEND_CFM, addr cfm)
  # The firmware confirms with a nonzero result when it refuses the frame.
  return if status == 0 and cfm != 0: -Ebusy else: status

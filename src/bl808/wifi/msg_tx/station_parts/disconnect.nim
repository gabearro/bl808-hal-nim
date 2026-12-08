proc bl_send_sm_disconnect_req*(blHw: ptr BlHw): cint {.exportc, cdecl.} =
  let req = blMsgZalloc(SM_DISCONNECT_REQ, TASK_SM, DRV_TASK_ID, SizeSmDisconnectReq)
  if req == nil: return -Enomem
  storeU8(req, 0, staVifIdx(blHw))
  blSendMsg(blHw, req, 1, SM_DISCONNECT_CFM, nil)

proc bl_send_sm_connect_abort_req*(blHw: pointer; cfm: pointer): CpsFuture[cint] =
  let req = blMsgZalloc(SM_CONNECT_ABORT_REQ, TASK_SM, DRV_TASK_ID, SizeSmConnectAbortReq)
  if req == nil: return completedLocalFuture(-Enomem.cint)
  storeU8(req, 0, staVifIdx(blHw))
  blSendMsgAsync(blHw, req, 1, SM_CONNECT_ABORT_CFM, cfm)

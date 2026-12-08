proc blMsgZalloc(id: uint16; dest, src: uint8; paramLen: uint16): pointer =
  let msg = osMalloc(LmacMsgHeaderLen + paramLen.uint)
  if msg == nil:
    bl_os_printf("%s: msg allocation failed\n", "bl_msg_zalloc")
    return nil
  zero(msg, LmacMsgHeaderLen + paramLen.uint)
  storeU16(msg, LmacMsgIdOff, id)
  storeU8(msg, LmacMsgDestIdOff, dest)
  storeU8(msg, LmacMsgSrcIdOff, src)
  storeU16(msg, LmacMsgParamLenOff, paramLen)
  ptrAt(msg, LmacMsgParamOff)

proc makeCommand(hw, msgParams: pointer; reqcfm: cint; reqid: uint16;
                 cfm: pointer; nonblock: bool; cmd: var pointer): cint =
  let msg = ptrAt(msgParams, 0'u - LmacMsgHeaderLen)
  if loadPtr(hw, BlHwIpcEnvOff) == nil or loadPtr(hw, BlHwCmdMgrQueueOff) == nil:
    osFree(msg)
    return -Ebusy
  cmd = osMalloc(BlCmdSize)
  if cmd == nil:
    osFree(msg)
    return -Enomem
  zero(cmd, BlCmdSize)
  storeU16(cmd, BlCmdIdOff, loadU16(msg, LmacMsgIdOff))
  storeU16(cmd, BlCmdReqidOff, reqid)
  storePtr(cmd, BlCmdA2eMsgOff, msg)
  storePtr(cmd, BlCmdE2aMsgOff, cfm)
  var flags = if nonblock: RwnxCmdFlagNonblock else: 0'u16
  if reqcfm != 0: flags = flags or RwnxCmdFlagReqCfm
  storeU16(cmd, BlCmdFlagsOff, flags)

proc blSendMsg(blHw: ptr BlHw; msgParams: pointer; reqcfm: cint;
               reqid: uint16; cfm: pointer): cint =
  var cmd: pointer
  let status = makeCommand(blHw, msgParams, reqcfm, reqid, cfm, true, cmd)
  if status != 0: return status
  let hw = cast[pointer](blHw)
  cast[CmdQueueProc](loadPtr(hw, BlHwCmdMgrQueueOff))(hw, cmd)

proc blSendMsgAsync(blHw, msgParams: pointer; reqcfm: cint;
                    reqid: uint16; cfm: pointer): CpsFuture[cint] =
  var cmd: pointer
  let status = makeCommand(blHw, msgParams, reqcfm, reqid, cfm, false, cmd)
  if status != 0: return completedLocalFuture(status)
  cmdMgrQueueAsync(blHw, cmd)

proc sendEmpty(blHw: pointer; id: uint16; dest: uint8; reqcfm: cint;
               reqid: uint16; cfm: pointer): CpsFuture[cint] =
  let req = blMsgZalloc(id, dest, DRV_TASK_ID, 0)
  if req == nil: completedLocalFuture(-Enomem)
  else: blSendMsgAsync(blHw, req, reqcfm, reqid, cfm)

proc staVifIdx(blHw: pointer): uint8 {.inline.} =
  loadU8(ptrAt(cast[pointer](blHw), BlHwVifTableOff), BlVifVifIdxOff)

proc sendByteRequest(blHw: pointer; id: uint16; dest: uint8; length: uint16;
                     offset: uint; value: uint8; reply: uint16): CpsFuture[cint] {.noinline.} =
  let req = blMsgZalloc(id, dest, DRV_TASK_ID, length)
  if req == nil: return completedLocalFuture(-Enomem)
  storeU8(req, offset, value)
  blSendMsgAsync(blHw, req, 1, reply, nil)

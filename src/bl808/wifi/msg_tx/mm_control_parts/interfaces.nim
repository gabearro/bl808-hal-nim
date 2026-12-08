proc bl_send_add_if*(blHw: pointer; mac: ptr uint8; iftype: cint; p2p: bool;
                     cfm: pointer): CpsFuture[cint] =
  if iftype == NL80211_IFTYPE_AP_VLAN:
    return completedLocalFuture(-1.cint)
  let req = blMsgZalloc(MM_ADD_IF_REQ, TASK_MM, DRV_TASK_ID, SizeMmAddIfReq)
  if req == nil: return completedLocalFuture(-Enomem.cint)
  copyMem(ptrAt(req, MmAddIfAddrOff), mac, 6)
  case iftype
  of NL80211_IFTYPE_STATION:
    storeU8(req, MmAddIfTypeOff, MM_STA)
  of NL80211_IFTYPE_ADHOC:
    storeU8(req, MmAddIfTypeOff, MM_IBSS)
  of NL80211_IFTYPE_AP:
    storeU8(req, MmAddIfTypeOff, MM_AP)
  of NL80211_IFTYPE_MESH_POINT:
    storeU8(req, MmAddIfTypeOff, MM_MESH_POINT)
  else:
    storeU8(req, MmAddIfTypeOff, MM_STA)
  if p2p:
    storeU8(req, MmAddIfP2pOff, 1)
  blSendMsgAsync(blHw, req, 1, MM_ADD_IF_CFM, cfm)

proc bl_send_remove_if*(blHw: pointer; instNbr: uint8): CpsFuture[cint] =
  sendByteRequest(blHw, MM_REMOVE_IF_REQ, TASK_MM, SizeMmRemoveIfReq,
                  MmRemoveIfInstOff, instNbr, MM_REMOVE_IF_CFM)

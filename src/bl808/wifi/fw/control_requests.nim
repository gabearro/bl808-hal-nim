# Shared allocation and release for MAC management requests.

func macRequestSpec(id: uint16; task: uint8; length: uint32): uint32 =
  doAssert task.uint16 == id shr 10
  doAssert length <= high(uint16).uint32
  id.uint32 or (length shl 16)

proc macAllocRequest(spec: uint32; source: uint8; recover: bool): pointer {.noinline.} =
  let id = (spec and 0xFFFF'u32).uint16
  let task = (id shr 10).uint8
  let size = spec shr 16
  if recover: ke_msg_alloc(id, task, source, size)
  else: ke_msg_try_alloc(id, task, source, size)

proc macFreePayloads(requests: var openArray[pointer]) {.noinline.} =
  for slot in requests.mitems:
    if slot != nil:
      ke_msg_free(keMsgHdrFromPayload(slot))
      slot = nil

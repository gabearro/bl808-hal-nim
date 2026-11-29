## Kernel message owners keep their identity after the wire payload.
## Lists remain under the owning subsystem's existing IRQ policy.

type KeMsgIdentity = object
  ## Embed this first in each owner's metadata object.
  next: ptr KeMsgIdentity
  header: pointer

proc keMsgLookupIdentity(head: var ptr KeMsgIdentity; header: pointer;
                         remove: bool): ptr KeMsgIdentity {.noinline, raises: [].} =
  var link = addr head
  while link[] != nil:
    let identity = link[]
    if identity.header == header:
      if remove: link[] = identity.next
      return identity
    link = addr identity.next
  nil

proc keMsgFindIdentity(head: var ptr KeMsgIdentity;
                        header: pointer): ptr KeMsgIdentity {.inline, raises: [].} =
  keMsgLookupIdentity(head, header, false)

proc keMsgRemoveIdentity(head: var ptr KeMsgIdentity;
                          header: pointer): ptr KeMsgIdentity {.inline, raises: [].} =
  keMsgLookupIdentity(head, header, true)

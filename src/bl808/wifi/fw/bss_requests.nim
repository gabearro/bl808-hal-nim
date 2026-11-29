# The first four BSS requests are common to station and AP setup.

const BssSettings = [
  macRequestSpec(ME_SET_PS_DISABLE_REQ, TASK_ME, MeSetPsDisableReqPayloadSize),
  macRequestSpec(MM_SET_BSSID_REQ, TASK_MM, MmSetBssidReqPayloadSize),
  macRequestSpec(MM_SET_BASIC_RATES_REQ, TASK_MM, MmSetBasicRatesReqPayloadSize),
  macRequestSpec(MM_SET_BEACON_INT_REQ, TASK_MM, MmSetBeaconIntReqPayloadSize),
  macRequestSpec(MM_SET_EDCA_REQ, TASK_MM, MmSetEdcaReqPayloadSize),
  macRequestSpec(ME_SET_ACTIVE_REQ, TASK_ME, MeSetActiveReqPayloadSize),
]

proc bssAllocateRequests(requests: var openArray[pointer]; source: uint8): bool {.noinline.} =
  # AP uses the recovery-reporting allocator and attempts all five allocations.
  # A station uses the fallible allocator and stops at the first failure.
  let ap = source == TASK_APM
  let active = requests.high
  var complete = true
  for index in 0 .. active:
    let specification = BssSettings[if index == active: 5 else: min(index, 4)]
    let request = macAllocRequest(specification, source, ap)
    requests[index] = request
    if request == nil:
      complete = false
      if not ap: break
  if not complete: macFreePayloads(requests)
  complete

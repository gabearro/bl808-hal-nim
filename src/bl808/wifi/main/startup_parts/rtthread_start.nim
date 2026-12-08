proc bl_main_rtthread_start*(blHwOut: ptr pointer): CpsFuture[cint] {.cps.} =
  if blHwOut == nil:
    return -1
  bl_main_lowlevel_init()
  blHwOut[] = hwPtr()
  let status = await cfg80211_init(hwPtr())
  if status != 0: return status
  return bl_open(hwPtr())

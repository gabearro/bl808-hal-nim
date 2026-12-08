## Drive CPS futures from standalone validation programs that own their loop.
import bl808/kernel/cps

proc waitForWifi*[T](future: CpsFuture[T]): T =
  while not future.finished:
    pollScheduler()
  future.read()

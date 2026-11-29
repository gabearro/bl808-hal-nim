## The normal split-pool M0 build adapts its 4 ms starting limit. Explicit
## fixed limits, including zero for disabled, keep their configured behavior.

const WifiTxAirtimeBudgetUs* {.intdefine.} = 4_000
const WifiTxAdaptiveAirtime* = defined(bl808m0) and defined(bl808WifiSplitTxSlots) and
  not defined(bl808WifiFixedTxAirtime) and WifiTxAirtimeBudgetUs == 4_000

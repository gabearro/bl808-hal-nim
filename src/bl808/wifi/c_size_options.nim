## Apply the native M0 Wi-Fi size settings to selected C libraries.

const WifiSizeOptions* = "-Oz -fcrossjumping -msave-restore"
const WifiLtoOptions* = WifiSizeOptions & " -flto -fno-fat-lto-objects"
# Limit inlining that enlarges the Wi-Fi startup and service stack frames.
const WifiNimLtoOptions* = "-flto -fno-fat-lto-objects -fconserve-stack " &
  "-fbuiltin -fno-builtin-printf -fno-builtin-puts -fno-builtin-sprintf -fno-builtin-snprintf"

template compileWifiSizeC*(path: static[string]; flags: static[string] = "") =
  when defined(bl808m0) and defined(bl808WifiNimFw) and
      not defined(bl808WifiPreserveCallSites):
    {.compile(path, WifiSizeOptions & " " & flags).}
  else:
    {.compile(path, "" & flags).}

template compileWifiLtoC*(path: static[string]; flags: static[string] = "") =
  when defined(bl808WifiLto):
    {.compile(path, WifiLtoOptions & " " & flags).}
  else:
    compileWifiSizeC(path, flags)

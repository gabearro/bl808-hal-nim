from bl808/wifi/c_size_options import WifiSizeOptions, WifiNimLtoOptions

when defined(bl808m0) and defined(bl808WifiNimFw) and
    not defined(bl808WifiPreserveCallSites):
  when defined(bl808WifiLto):
    {.localPassC: WifiSizeOptions & " " & WifiNimLtoOptions.}
  else:
    {.localPassC: WifiSizeOptions.}

proc phy_init*(cfg: pointer)
  {.importc, cdecl.}
  ## Initialize PHY. Called internally by Wi-Fi startup.

proc rf_init*(xtalfreqHz: uint32)
  {.importc, cdecl.}
  ## Initialize RF. Called internally by Wi-Fi startup.

proc bl_init*(): cint
  {.importc, cdecl.}
  ## Low-level WiFi firmware init.

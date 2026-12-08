## Nim replacement for the remaining bare-metal WiFi support glue.
##
## This replaces src/bl808/wifi_vendor_support.c for NimFW builds. It owns the
## OS-adapter function table, minimal lwIP/pbuf shims, WiFi manager facade, and
## host service step driven by the CPS scheduler.

include size_options

when defined(bl808m0) and defined(bl808WifiNimFw):
  import sdk_headers
  import ../kernel/cps
  from driver import bl606a0_wifi_init
  from main import bl_main_if_add, bl_main_if_remove, bl_main_scan, bl_main_connect,
    bl_main_request_connect_abort, bl_main_powersaving, bl_main_phy_up,
    bl_main_apm_start, bl_main_apm_stop
  from msg_tx import bl_send_add_if
  from ../sec import secOk, trngReadAll
  from ../kernel/jtaglog import hwValidationLogByte
  import ../wifi_fw

  include support/defs
  include support/state
  include support/host_interfaces
  include support/accessors
  include support/forwards

  include support/delay

  include support/vendor_console

  include support/os_adapter
  include support/scan_diag
  include support/wireless_domain
  include support/backend_irq

  include support/backend_startup

  include support/backend_runtime

  include support/platform_exports

  include support/lwip_facade

  include support/runtime_facade
  include support/utils_facade

  include support/mgmr_facade

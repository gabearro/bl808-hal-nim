proc c_memset(s: pointer; c: cint; n: csize_t): pointer
  {.importc: "memset", header: "<string.h>", cdecl.}
proc c_memcpy(dest, src: pointer; n: csize_t): pointer
  {.importc: "memcpy", header: "<string.h>", cdecl.}
proc bl_os_printf(fmt: cstring)
  {.importc, header: "bl_os_private.h", cdecl, varargs.}
proc bl_os_log_info(fmt: cstring)
  {.importc, header: "bl_os_private.h", cdecl, varargs.}
# Native builds provide these in the Wi-Fi lwIP facade, with LWIP_NETIF_API off.
proc netifapi_netif_set_link_up(netif: ptr Netif) {.importc, cdecl.}
proc netifapi_netif_set_link_down(netif: ptr Netif) {.importc, cdecl.}
proc netifapi_netif_set_addr(netif: ptr Netif; ipaddr, netmask, gw: ptr Ip4Addr): int8
  {.importc, cdecl.}
when defined(bl808WifiRealLwip):
  proc wifi_netif_dhcp_stop(netif: ptr Netif): cint
    {.importc, header: "wifi_netif.h", cdecl.}
proc aos_post_event(`type`, code, value: cint): cint
  {.importc, header: "<aos/yloop.h>", cdecl.}
proc bl_tx_cntrl_link_up(sta: ptr BlSta) {.importc, cdecl, header: "bl_tx.h".}
proc bl_tx_cntrl_link_down(sta: ptr BlSta) {.importc, cdecl, header: "bl_tx.h".}
proc wpa_parse_wpa_ie_wrapper(wpaIe: pointer; wpaIeLen: csize_t; data: ptr WifiWpaIe): cint
  {.importc, cdecl.}
proc bl808_wifi_backend_record_scan_confirmation(status: uint32) {.importc, cdecl.}

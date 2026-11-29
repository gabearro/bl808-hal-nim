## Diagnostics and helpers for the experimental RX pbuf input path.

include tcpip_pbuf_diag_parts/counters
include tcpip_pbuf_diag_parts/byte_loads
include tcpip_pbuf_diag_parts/dhcp
when defined(bl808WifiPacketSnapshots) or not defined(bl808m0):
  include tcpip_pbuf_diag_parts/ethernet_note
  include tcpip_pbuf_diag_parts/upload_scan
include tcpip_pbuf_diag_parts/vif_lookup

include tcpip_pbuf_alloc

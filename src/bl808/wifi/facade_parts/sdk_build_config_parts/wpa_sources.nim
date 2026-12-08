when defined(bl808WifiConnectTrace):
  {.compile: "src/bl808/wifi_connect_trace.c".}

from ../../c_size_options import compileWifiLtoC

const WpaSourceDir = "build/bl_iot_sdk_b773b3f/components/security/wpa_supplicant/src/"
const SaeBounds = "-include src/bl808/wifi_supplicant_sae_bounds.h"

template compileWpaSource(path: static[string]) =
  compileWifiLtoC(WpaSourceDir & path)

compileWpaSource("ap/ap_config.c")
compileWpaSource("ap/wpa_auth_ie.c")
compileWpaSource("ap/wpa_auth_rsn_ccmp_only.c")
compileWpaSource("bl_supplicant/bl_hostap.c")
when defined(bl808WifiNimFw):
  compileWifiLtoC("src/bl808/wifi_sae_station.c", SaeBounds)
else:
  compileWifiLtoC(WpaSourceDir & "bl_supplicant/bl_wpa3.c", SaeBounds)
  compileWifiLtoC(WpaSourceDir & "common/sae.c", SaeBounds)
when defined(bl808WifiStationOnly):
  compileWifiLtoC("src/bl808/wifi_station_supplicant.c")
else:
  compileWpaSource("bl_supplicant/bl_wpa_main.c")
compileWpaSource("bl_supplicant/bl_wpas_glue.c")
compileWpaSource("common/wpa_common.c")
compileWpaSource("eap_peer/eap_common.c")
compileWifiLtoC("src/bl808/wifi_supplicant_wpa_overlay.c")
compileWifiLtoC("src/bl808/wifi_supplicant_abi.c")
compileWpaSource("rsn_supp/wpa_ie.c")
compileWpaSource("utils/common.c")
compileWpaSource("utils/wpa_debug.c")
compileWpaSource("utils/wpabuf.c")

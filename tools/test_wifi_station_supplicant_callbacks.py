"""Keep the station-only WPA callback ABI in step with the pinned SDK."""

from pathlib import Path
import re

import pytest


ROOT = Path(__file__).resolve().parents[1]
SDK_MAIN = ROOT / (
    "build/bl_iot_sdk_b773b3f/components/security/wpa_supplicant/src/"
    "bl_supplicant/bl_wpa_main.c"
)
STATION_MAIN = ROOT / "src/bl808/wifi_station_supplicant.c"


def callback_fields(source: str, name: str) -> dict[str, str]:
    match = re.search(
        rf"static const struct wpa_funcs {name} = \{{(.*?)^\}};",
        source,
        re.M | re.S,
    )
    assert match, name
    fields: dict[str, str] = {}
    for field, callback in re.findall(r"\.(\w+)\s*=\s*(\w+)\s*,", match.group(1)):
        fields.setdefault(field, callback)  # The SDK's #else supplies NULL for SAE.
    return fields


def test_station_callbacks_match_sdk_and_omit_ap() -> None:
    if not SDK_MAIN.exists():
        pytest.skip("pinned SDK checkout is not present")

    sdk = SDK_MAIN.read_text()
    station = STATION_MAIN.read_text()
    general = callback_fields(sdk, "wpa_cb")
    selected = callback_fields(station, "station_wpa_cb")
    station_fields = {
        "wpa_sta_init", "wpa_sta_deinit", "wpa_sta_rx_eapol",
        "wpa_sta_config", "wpa_sta_connect", "wpa_sta_disconnected_cb",
        "wpa_parse_wpa_ie", "wpa_reg_diag_tlv_cb",
        "wpa3_build_sae_msg", "wpa3_parse_sae_msg", "wpa3_clear_sae",
    }
    ap_fields = {name for name in general if name.startswith("wpa_ap_")}
    assert selected.keys() == station_fields
    assert all(selected[name] == general[name] for name in station_fields)
    assert ap_fields and not ap_fields.intersection(selected)
    assert "bl_wifi_register_wpa_cb_internal(&station_wpa_cb)" in station
    assert "#include <bl_supplicant/bl_wpa_main.c>" in station
    assert "#if CONFIG_WPA_WAPI_PSK" in station
    assert "return esp_wifi_internal_wapi_init();" in station

{.passL: "-Lsrc/bl808".}
when defined(bl808WifiLto) and
    (defined(bl808WifiPacketSnapshots) or defined(bl808WifiJtagDiag)):
  from std/strutils import join

  # Diagnostic JTAG builds read these counters by name without a firmware reference.
  const wifiJtagSymbols = [
    "nimfw_dbg_cmd_failed", "nimfw_dbg_cmd_last_error",
    "nim_wifi_dbg_delay_last_us", "nim_wifi_dbg_delay_last_stale",
    "nim_wifi_dbg_delay_last_start_lo", "nim_wifi_dbg_delay_last_now_lo",
    "nim_wifi_dbg_delay_caller_ra",
    "nimfw_dbg_dhcp_udp_csum_before", "nimfw_dbg_dhcp_udp_csum_after",
    "nimfw_dbg_dhcp_udp_csum_vafter", "nimfw_dbg_dhcp_req_udp_csum_before",
    "nimfw_dbg_dhcp_req_udp_csum_calc", "nimfw_dbg_dhcp_req_udp_csum_after",
    "nimfw_dbg_dhcp_req_udp_csum_vafter", "nimfw_dbg_dhcp_req_udp_csum_at_copy",
    "nimfw_dbg_eapol_cfm_status_log", "nimfw_dbg_eapol_cfm_meta_log",
    "nimfw_dbg_eapol_cfm_key_log", "nimfw_dbg_eapol_cfm_replay_log",
    "nimfw_dbg_eapol_cfm_cb_log",
    "nimfw_dbg_rx_sm_sta_add_meta", "nimfw_dbg_rx_sm_sta_add_vif",
    "nimfw_dbg_rx_sm_sta_add_sta", "nimfw_dbg_rx_sm_sta_add_seq",
    "nimfw_dbg_rx_sm_disc_meta", "nimfw_dbg_rx_sm_disc_vif",
    "nimfw_dbg_rx_sm_disc_sta", "nimfw_dbg_rx_sm_disc_seq",
    "nimfw_dbg_tx_sta_lookup_mode", "nimfw_dbg_tx_sta_lookup_vif",
    "nimfw_dbg_tx_sta_lookup_sta", "nimfw_dbg_tx_sta_lookup_result",
    "nimfw_dbg_tx_sta_lookup_eth", "nimfw_dbg_tx_sta_lookup_dst0",
    "nimfw_dbg_tx_sta_lookup_dst1",
  ]
  {.passL: "-Wl,--undefined=" & wifiJtagSymbols.join(",--undefined=").}

when defined(bl808WifiWrapWaitUs):
  {.passL: "-Wl,--wrap=wait_us".}
when defined(bl808WifiConnectTrace):
  {.passL: "-Wl,--wrap=mm_active -Wl,--wrap=mm_hw_info_set -Wl,--wrap=mm_sec_machwaddr_wr -Wl,--wrap=sm_handle_eapol_input -Wl,--wrap=wpa_sm_rx_eapol -Wl,--wrap=txu_cntrl_push -Wl,--wrap=txl_cntrl_push -Wl,--wrap=txl_frame_push -Wl,--wrap=txl_frame_push_force -Wl,--wrap=txl_frame_cfm -Wl,--wrap=txl_cfm_push -Wl,--wrap=rxu_cntrl_frame_handle".}
when defined(bl808WifiConnectTraceRawRx):
  {.passL: "-Wl,--wrap=rxl_cntrl_evt".}
{.passL: "-Wl,--wrap=phy_assert_err".}

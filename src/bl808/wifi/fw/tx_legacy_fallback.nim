proc txlCanPromoteLegacyFallback(desc: ptr HostTxDescView;
    rate: ptr HostTxRateTemplateView; ackControl: uint32; primary = false): bool =
  # Use an existing negotiated 1 Mbps entry. Keep the normal ACK path,
  # fixed-rate overrides and rate-control trials intact.
  const
    valid = 0x80000000'u32
    legacy1M = valid or 0x0400'u32
    rateMask = valid or TxFeedbackRateMask
  let second = rate.retryRateControl0
  if ackControl != 0x2200 or (rate.policyWord and 0xFFFF) != 0x0704 or
      (rate.rateWord and valid) == 0 or (second and valid) == 0 or
      (rate.rateWord and rateMask) == legacy1M or
      (not primary and (second and rateMask) == legacy1M) or
      (rate.retryRateControl2 and rateMask) != legacy1M or
      desc.vifIdx >= MAX_VIFS.uint8 or
      vifChannelForIdx(desc.vifIdx).vifType != VIF_TYPE_STA or
      desc.staInfoIdx >= rcTrialSerial.len.uint8:
    return false
  let sta = staInfoForIdx(desc.staInfoIdx)
  let stats = sta.rcStats
  stats != nil and sta.txPolicy == desc.policy and
    (sta.txPolicyUpdateFlags[0] and StaTxPolicyUpdateRateControl) == 0 and
    (rcRateCapabilities(stats).legacyRateMap and 1) != 0 and
    rcRateCapabilities(stats).fixedRate == 0xFFFF'u16 and rcTrialControl(stats).status == 0

proc txlPromoteLegacyFallback(rate: ptr HostTxRateTemplateView) =
  # The eight-attempt policy only reaches the first fallback slot.
  rate.retryRateControl0 = rate.retryRateControl2
  rate.retryTxPowerControl0 = rate.retryTxPowerControl2

proc txlUseLegacyPrimary(rate: ptr HostTxRateTemplateView) =
  # Keep the ordinary primary as the alternate and use the calibrated
  # transmit power for each rate.
  rate.retryRateControl0 = rate.rateWord
  rate.retryTxPowerControl0 = cast[uint32](rate.txPower)
  rate.rateWord = rate.retryRateControl2
  rate.txPower = cast[int32](rate.retryTxPowerControl2)

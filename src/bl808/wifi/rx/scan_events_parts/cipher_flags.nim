proc beaconCipherBits(cipher: cint): uint8 {.inline.} =
  case cipher
  of WifiCipherCcmp: 1
  of WifiCipherTkip: 2
  of WifiCipherTkipCcmp: 3
  else: 0

proc setCipherFlags(scanIndication: pointer; parsedWpaIes: ptr WifiWpaIe;
                    parsedIeCount: int) =
  var cipherBits, groupBits: uint8
  for parsedIeIndex in 0 ..< parsedIeCount:
    let parsedIe = ptrAt(cast[pointer](parsedWpaIes), uint(parsedIeIndex) * sizeof(WifiWpaIe).uint)
    let proto = cast[ptr cint](ptrAt(parsedIe, 0))[]
    let pairwise = cast[ptr cint](ptrAt(parsedIe, 4))[]
    let group = cast[ptr cint](ptrAt(parsedIe, 8))[]
    let keyMgmt = cast[ptr cint](ptrAt(parsedIe, 12))[]
    if proto == WpaProtoWpa:
      storeU8(scanIndication, WifiBeaconAuthOff, AuthWpaPsk)
    elif proto == WpaProtoRsn:
      if (keyMgmt and (WpaKeyMgmtPsk or WpaKeyMgmtPskSha256)) != 0:
        storeU8(scanIndication, WifiBeaconAuthOff, AuthWpa2Psk)
        if (keyMgmt and WpaKeyMgmtSae) != 0:
          storeU8(scanIndication, WifiBeaconAuthOff, AuthWpa2PskWpa3Sae)
      elif (keyMgmt and WpaKeyMgmtSae) != 0:
        storeU8(scanIndication, WifiBeaconAuthOff, AuthWpa3Sae)
    let groupCipher = beaconCipherBits(group)
    groupBits = groupBits or groupCipher
    # The event's cipher field summarizes pairwise and group support.
    cipherBits = cipherBits or beaconCipherBits(pairwise) or groupCipher
  if parsedIeCount == 2:
    storeU8(scanIndication, WifiBeaconAuthOff, AuthWpaWpa2Psk)
  elif parsedIeCount == 0:
    storeU8(scanIndication, WifiBeaconAuthOff, AuthWep)
    storeU8(scanIndication, WifiBeaconCipherOff, CipherWep)
  const cipherCodes = [0'u8, CipherAes, CipherTkip, CipherTkipAes]
  if cipherBits != 0:
    storeU8(scanIndication, WifiBeaconCipherOff, cipherCodes[cipherBits])
  if groupBits != 0:
    storeU8(scanIndication, WifiBeaconGroupCipherOff, cipherCodes[groupBits])

## What the rest of the radio needs to know about the network (upstream:
## `stack.is_link_up()` / `is_config_up()` and `display::set_ip` /
## `set_link`). The network task writes it; everyone else reads.
## "Link" is the Wi-Fi association (upstream: the Ethernet link).

import ./timebase

type
  NetState* = object
    linkUp*: bool               ## associated with the access point
    hasIp*: bool                ## DHCP has given us an address
    ip*: array[4, uint8]
    gateway*: array[4, uint8]
    rssiDbm*: int8              ## AP beacon strength, 0 until sampled
    rssiAtMs*: uint64

var net*: NetState

proc configUp*(): bool {.inline.} = net.linkUp and net.hasIp

func stationRssi*(s: NetState; now: uint64): int8 =
  ## The firmware usually reports RSSI every 2 s. Let a missed sample pass,
  ## then fall back to TCP observations if beacons stop arriving.
  if s.linkUp and elapsedMs(s.rssiAtMs, now) < 6_000:
    s.rssiDbm
  else:
    0

"""Compare the compact RX key lookup with enumeration of every valid key."""

from pathlib import Path

import pytest

from test_wifi_disconnect_tx import FW, procedure
from test_wifi_message_allocation import run_program


SOURCE = r'''
const
  STA_INFO_TAB_ENTRIES = 7
  STA_ENTRY_SIZE = 368
  MAX_VIFS = 2
  VIF_ENTRY_SIZE = 1504

type
  StaInfoView = object
    prefix: array[80, uint8]
    keyArea: array[128, uint8]
    suffix: array[160, uint8]
  VifKeySlotView = object
    bytes: array[160, uint8]
  VifKeySlotTableOverlay = object
    prefix: array[528, uint8]
    slots: array[6, VifKeySlotView]

var
  sta_info_tab: array[STA_INFO_TAB_ENTRIES * STA_ENTRY_SIZE, uint8]
  vif_info_tab: array[MAX_VIFS * VIF_ENTRY_SIZE, uint8]
  unrelated: uint8

proc staInfoForIdx(index: uint8): ptr StaInfoView =
  cast[ptr StaInfoView](cast[uint](addr sta_info_tab[0]) +
    index.uint * STA_ENTRY_SIZE.uint)

proc vifChannelForIdx(index: uint8): pointer =
  cast[pointer](cast[uint](addr vif_info_tab[0]) +
    index.uint * VIF_ENTRY_SIZE.uint)

proc vifKeySlot(vif: pointer; slot: uint): ptr VifKeySlotView =
  cast[ptr VifKeySlotView](cast[uint](vif) + 528'u +
    slot * sizeof(VifKeySlotView).uint)

proc oldKeyIndex(key: pointer): int =
  if key == nil: return -1
  for index in 0 ..< STA_INFO_TAB_ENTRIES:
    if key == cast[pointer](addr staInfoForIdx(index.uint8).keyArea[0]):
      return index
  for vifIndex in 0 ..< MAX_VIFS:
    for slot in 0'u .. 5'u:
      if key == cast[pointer](vifKeySlot(vifChannelForIdx(vifIndex.uint8), slot)):
        return STA_INFO_TAB_ENTRIES + vifIndex * 6 + slot.int
  -1
'''

CHECKS = r'''
doAssert sizeof(StaInfoView) == STA_ENTRY_SIZE
doAssert offsetof(StaInfoView, keyArea) == 80
doAssert sizeof(VifKeySlotView) == 160
doAssert offsetof(VifKeySlotTableOverlay, slots) == 528
doAssert rxMgtKeyIndex(nil) == -1
doAssert rxMgtKeyIndex(addr unrelated) == -1

for baseAndSize in [
    (cast[uint](addr sta_info_tab[0]), sizeof(sta_info_tab)),
    (cast[uint](addr vif_info_tab[0]), sizeof(vif_info_tab))]:
  let (base, size) = baseAndSize
  doAssert rxMgtKeyIndex(cast[pointer](base - 1)) ==
    oldKeyIndex(cast[pointer](base - 1))
  for offset in 0 .. size:
    let key = cast[pointer](base + offset.uint)
    doAssert rxMgtKeyIndex(key) == oldKeyIndex(key),
      "key at offset " & $offset

for index in 0 ..< STA_INFO_TAB_ENTRIES:
  let key = cast[pointer](addr staInfoForIdx(index.uint8).keyArea[0])
  doAssert rxMgtKeyIndex(key) == index
for vifIndex in 0 ..< MAX_VIFS:
  for slot in 0'u .. 5'u:
    let key = cast[pointer](vifKeySlot(vifChannelForIdx(vifIndex.uint8), slot))
    doAssert rxMgtKeyIndex(key) == STA_INFO_TAB_ENTRIES + vifIndex * 6 + slot.int
'''


@pytest.mark.parametrize("mode", ["checked", "release", "asan"])
def test_rx_key_lookup_matches_enumeration(tmp_path: Path, mode: str) -> None:
    code = SOURCE + procedure((FW / "rx_upper.nim").read_text(), "rxMgtKeyIndex") + CHECKS
    run_program(tmp_path, mode, code)

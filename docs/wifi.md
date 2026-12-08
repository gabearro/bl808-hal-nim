# Native Wi-Fi on BL808

The M0 host API lives in [wifi.nim](../src/bl808/wifi.nim). The native MAC
and PHY firmware is assembled by [wifi_fw.nim](../src/bl808/wifi_fw.nim).
The station and AP examples select `bl808WifiNimFw` and the native BL808
calibration profile. No SDK Wi-Fi firmware image or MAC/PHY archive is linked
into the native build. WPA and lwIP are still compiled from selected C sources
in the [pinned SDK checkout](bl808_vendor_blobs.md), while Mbed TLS uses
vendored C sources. The vendor MAC and RF archives serve as comparison inputs.

## Service and DMA

Call `schedulerInit()` and await `wifiInitAsync()` to start Wi-Fi.
Scan, connect, disconnect, and AP control return CPS futures. The scheduler
dispatches firmware events and host completions. Deferred station TX wakes
on work publication or a channel becoming eligible. Periodic reconciliation
checks for work that still needs service. CPS uses the active poll interval while an operation is pending.
Established links use posted work, timer deadlines, and the periodic
backstop. Keep the scheduler, channel gate, and DMA completion stages
separate when tracing a delayed reply. Mailbox callers await a CPS
future. The scheduler resumes the caller after the ACK and any requested
confirmation, or after a timeout. A timed-out command still owned by the
mailbox stays allocated until its ACK arrives.

The station records SAE queue admission, MAC completion, and the peer's
response separately for Commit and Confirm. Each transmission carries the
station operation's stamp, so a late MAC completion can update its own record
without rescheduling a newer exchange. Queue rejection or a software TX
discard allows recovery after 40 ms. A MAC no-ACK leaves up to 200 ms for a
matching peer response. Both paths keep the original response deadline as an
upper bound and use the existing four-retry budget. The host connect future
still resolves from the station's connection result. After verifying the AP's
SAE Confirm, the station waits for a MAC ACK for its own Confirm before
starting association. A failed Confirm delivery retries after 10 ms within the
same retry budget. JTAG can read the
cumulative counters at `nimfw_sae_tx_stats`.
[Wi-Fi service](../src/bl808/wifi/facade_parts/service_futures_parts/scheduler_hook.nim) ·
[Deferred TX work](../src/bl808/wifi/fw/postponed_tx_work.nim).

The native RX DMA ring defaults to 41 slots and accepts
`WifiRxRingSlots` values from 8 through 41. The scan/AP smoke profile
uses 16 slots. FreeNetRadio defaults to eight to leave Wi-Fi RAM for the
TX pools. When comparing ring sizes under the
same workload, track ring exhaustion, packet receipt, and audio underruns
together.
[RX configuration](../src/bl808/wifi/rx_ring_config.nim) ·
[FreeNetRadio build defaults](../examples/freenetradio/freenetradio.nims).

FreeNetRadio requires separate pools for host slots and MAC DMA records.
The default software capacities are 16 host slots, 16 DMA records, and
24 packet buffers. The build overrides are `WifiTxHostSlotCount`,
`WifiTxDmaRecordCount`, and `WifiTxPacketBufferCount`. When a descriptor
pool is overridden, the packet pool defaults to the sum of the two
descriptor capacities unless explicitly sized.
With both TX pools at 16, a 16-slot RX build fits the 115 KiB Wi-Fi RAM
region with `--nim-define WifiRxRingSlots=16` and
`--nim-define WifiTxPacketBufferCount=28`.

- A host slot is a submission credit. The driver can return it when that
  frame's own DONE is observed.
- The MAC-visible descriptor, next pointer, and reachable packet memory
  live until the safe successor-DONE or end-of-chain reclaim point.
- Packet storage has its own capacity. Treat host-slot, MAC-record, and
  packet-buffer stalls as separate counters.
  [Pool layout](../src/bl808/wifi/ipc_host/layout.nim) ·
  [DMA ownership](../src/bl808/wifi/ipc_host/tx_dma_pool.nim).

## Memory footprint

The M0 scan/AP and FreeNetRadio profiles each have 64 KiB of cached OCRAM
and 115 KiB of uncached Wi-Fi WRAM. The table records the initial memory
pass from revision `ca784697`, using the default packet capacities in those
builds. OCRAM counts `.data + .bss`. Wi-Fi WRAM counts `.wifibss`,
including alignment. [Scan linker layout](../src/linker/bl808_m0_wifi.ld) ·
[Application linker layout](../src/linker/bl808_m0_wifi_app.ld).

| Manifest build | Cached OCRAM before → after | Wi-Fi WRAM before → after | Wi-Fi WRAM free after |
| --- | ---: | ---: | ---: |
| `m0_wifi_nimfw_scan_hal_test` | 50,192 → 37,984 | 114,512 → 111,456 | 6,304 |
| `freenetradio` | 39,468 → 36,012 | 106,544 → 103,728 | 14,032 |

In the paired builds, the scan/AP flash binary grew by 2,304 bytes and
its available OCRAM heap grew from 7,152 to 19,360 bytes. The radio binary
shrank by 128 bytes. Its 20 KiB stack reservation is in OCRAM and its
1 MiB heap reservation is in PSRAM.

- Moving software AES tables to flash in that pass recovered 8,752 OCRAM
  bytes in the scan/AP build. Removing the optional scan candidate cache
  and its failure records recovered 3,456 OCRAM bytes in both builds. The
  64-entry scan history uses separate storage.
  [AES configuration](../src/bl808/wifi/facade_parts/sdk_build_config_parts/crypto_sources.nim) ·
  [Scan storage](../src/bl808/wifi/support/state.nim).
- Each of the five unicast peers has a 200-byte rate-control record. The
  native and vendor symbols now point to the same table. The linker drops
  two unused software pools, and each RX slot's private session record
  takes 32 bytes, down from 40.
  [Firmware storage](../src/bl808/wifi/fw/global_state/storage.nim) ·
  [RX layout](../src/bl808/wifi/fw/layout_types.nim).

### Firmware size pass

The following sizes compare the same manifest targets and queue capacities
before and after the size pass. Flash is the raw firmware image in bytes.
OCRAM is linked `.data + .bss` and Wi-Fi WRAM is linked `.wifibss`.

| Manifest build | Flash before → after | OCRAM before → after | Wi-Fi WRAM before → after |
| --- | ---: | ---: | ---: |
| `m0_wifi_nimfw_scan_hal_test` | 484,916 → 468,404 | 37,984 → 35,936 | 111,456 → 111,456 |
| `freenetradio` | 819,756 → 800,916 | 36,284 → 32,828 | 103,728 → 99,312 |

Split-pool builds reuse up to four fixed IPC wrapper slots for MAC records
and keep all host credits in a separate pointer array. This keeps the
host-credit and DMA-record lifetimes independent. The Wi-Fi AGC image is
read from flash during startup. AGC probe examples select writable storage
with `bl808WifiMutableAgc`. [TX pool layout](../src/bl808/wifi/ipc_host/tx_dma_pool.nim) ·
[AGC image](../src/bl808/wifi/fw/global_state/rf_bl808_core.nim).

Software hash providers use compact compression. The native MAC/PHY,
Wi-Fi host modules, and supplicant share RISC-V register saves and restores
and merge identical code tails. Use
`bl808WifiPreserveCallSites` for blob comparisons that need distinct call
sites. `bl808WifiRfTraceHistory` enables the detailed RF/PHY, RF stage and TX
calibration sample histories. The scan/AP and lwIP diagnostic examples
enable those histories. The normal, low-power, and native WLAN PHY
initializers share a packed register interpreter with RF startup and
calibration setup. The sequences preserve the order of volatile reads,
writes, and readbacks. The two modem init paths share their initial
synthesizer and DFE sequence. The RF clock fields and legacy CCK
RSSI use integer arithmetic that reproduces the vendor rounding. The
signal generator retains the original single-precision input conversion.
Standard M0 flash builds use one DMA driver for Mbed TLS's MD5, SHA-1,
and SHA-2 block operations. The driver serializes access using one descriptor
and input buffer, and checks each mode against a known digest on first use.
Unexpected hardware ownership or a fault returns an error to Mbed TLS.
Software profiles use the compact MD5 and SHA-1 blocks with Mbed TLS's
streaming API. The reflected CRC-32 uses a 16-entry flash table and
consumes two nibbles per byte. [Shared SHA driver](../src/bl808/mbedtls/shared_sha.nim).
Standard M0 flash builds use the AES DMA engine for Mbed TLS block
encryption and decryption with 128-, 192-, and 256-bit keys. Mbed TLS keeps
the raw key in a 40-byte context. The driver checks both directions on
first use and reports an unavailable engine or DMA fault. WPA key wrap,
unwrap and EAPOL CMAC use the same driver and propagate errors to the
handshake. EAPOL and management-frame protection share a streaming CMAC
implementation. RX advances the replay counter only after CMAC succeeds,
and TX drops the frame if CMAC fails. Standard M0 flash builds use
SEC_ENG AES and GHASH for both streaming and one-shot AES-GCM. The driver
processes full blocks in a single private DMA workspace and preserves counter
and hash state between chunks. AES-CTR uses that workspace for both input and
output. The engine's ownership and DMA errors propagate to Mbed TLS.
SHA, AES, and GHASH acquire the SEC_ENG hardware blocks through a shared
driver. Foreground calls wait up to 1 ms for another owner with interrupts
enabled between attempts. Interrupt callers make one acquisition attempt.
Each DMA operation keeps its buffers through completion. On a DMA timeout,
the driver reserves that engine and its buffers until reset and rejects later
requests for the engine before starting another wait. Once temporary
contention clears, new calls use the same hardware path. The plain M0 flash
layout reserves and clears an uncached SEC_ENG workspace at boot. The
protected all-core M0 Wi-Fi service uses
the same symmetric drivers by default. Its descriptors and buffers fit in
the 1 KiB group-0-only WRAM aperture. The driver checks the aperture and
each requested engine's group assignment before starting DMA. Protected
builds with AES-GCM use 256-byte DMA chunks. Dedicated AP timing builds
retain their SHA lease. AP startup checks WPA2 key derivation before it
publishes the AP. The protected profile gives AP startup up to 400 ms for
the command, including key derivation. The ordinary command deadline is
200 ms.
These builds keep a 160-byte GCM context with a single hash subkey. The
software build option keeps Mbed TLS's software GHASH.
[AES block driver](../src/bl808/mbedtls/aes_engine.nim) ·
[WPA AES modes](../src/bl808/wifi/wpa_aes.c).

TLS shares one PKA lease for P-256 peer-point multiplication and supported
RSA public-key operations. A foreground request can wait briefly for another
CPU group or an active HAL client to release the accelerator, with M0
interrupts enabled between attempts. The driver
checks fixed known-answer vectors on first use. Persistent contention,
timeouts, and failed checks return a hardware error to Mbed TLS. The
software implementation serves other curves, P-256 base-point products
with the faster precomputed table, and RSA parameters outside the
accelerator's limits. [PKA lease](../src/bl808/mbedtls/pka_lease.nim).
The linked native Wi-Fi probe also retains software P-256 multiplication for
WPA3 SAE. Its adapter routes secret SAE scalars through the software path
because the current PKA ladder is unblinded. The linked
`crypto_ec_point_mul` function alone is 1,536 flash bytes; removing the
software curve code requires a blinded hardware path that preserves SAE's
security properties. [SAE adapter](../src/bl808/wifi_mbedtls_sae.c) ·
[P-256 hook](../src/bl808/mbedtls/ecp_p256_hook.c).

`bl808WifiDiagDhcpTxFinalSnapshot`
enables the Ethernet and MAC packet snapshots collected by the lwIP
diagnostic build. Native Wi-Fi enables the allocator's recent-free
message history with `bl808HeapFreeHistory` or the all-core HTTP diagnostic
build. Allocation and double-free counters are always available.
The M0 accesses word-aligned DMA and station tables directly while keeping
their hardware field offsets. Immutable message-handler tables live in
flash. The allocator uses exact size classes for small blocks and stores
free-list links in released payloads. Builds with freed-memory poisoning
keep those links in the block header.
TX airtime profiling storage is linked by the `radioProfiler` build.
Use `bl808WifiPacketSnapshots` to capture RX protocol details, TX frame and
descriptor snapshots, and DHCP TX confirmation history. The optional SDK
diagnostic patch also uses this flag for WPA and EAPOL captures. The lwIP
smoke test, all-core HTTP test, and diagnostic Wi-Fi HAL test enable packet
snapshots. DHCP attempt tracing also enables the DHCP TX confirmation
history. Release builds keep MAC RX statistics and DHCP TX confirmation
counters; per-frame RX classification and drop counters require packet
snapshots or `bl808WifiRxCounters`.
Ordinary M0 TX does not parse every outgoing IPv4 packet for protocol and
DHCP JTAG counters. `bl808WifiTxProtocolDiagnostics` enables that inspection;
packet snapshots, DHCP attempt tracing, TCP path diagnostics, and connection
tracing also enable it. TX admission and packet submission use the same path.
[SDK setup](bl808_vendor_blobs.md).
`bl808WifiVerboseScan` enables per-result UART logging. The scan history
stores all 64 entries and reconstructs the zero-padded SSID on read. The
FreeNetRadio build omits that history because it does not query it, while
still counting valid scan items.
`bl808WifiNimFwDiag` and `bl808WifiConnectTrace` enable full startup traces,
association detail, and queue dumps. The default build reports startup and
association failures and answers the statistics event with RX, TX confirmation,
and assertion counters.
[Firmware build](../src/bl808/wifi_fw.nim) ·
[RF trace storage](../src/bl808/wifi/fw/global_state/debug_exports.nim).

### Vendor footprint comparison

A small M0 link probe retains initialization, scanning, station connect and
disconnect, and AP start and stop. Both builds use 41 RX DMA slots and four
combined TX slots. The vendor reference uses the historical host integration
at revision `6b0fe0b0`, the vendor MAC, and the pinned SDK's BL606P-compatible
RF archive.
Both builds use Nim 2.2.6 and RISC-V GCC 14.2.0. The host integrations have
different implementations, and the table therefore compares linked images
for the same entry points. [M0 link probe](../tools/wifi_footprint_probe.nim).

| Linked footprint in bytes | Vendor | Native | Native minus vendor |
| --- | ---: | ---: | ---: |
| Raw flash image | 271,604 | 286,744 | +15,140 |
| Cached OCRAM (`.data + .bss`) | 27,508 | 25,976 | −1,532 |
| Wi-Fi WRAM (`.wifibss`) | 93,184 | 93,040 | −144 |
| Total static on-chip RAM | 120,692 | 119,016 | −1,676 |

For a station-only variant of the same Wi-Fi probe, a build with
`-d:bl808WifiStationOnly` links at 258,036 flash bytes and 117,356 static
on-chip RAM bytes. This is 29,084 flash bytes and 1,660 RAM bytes below a
287,120-byte AP-capable native rebuild from the same source. It is also 13,568 flash
bytes and 3,336 RAM bytes below the archived vendor image, but that vendor
image includes AP support, so the latter figures are not a feature-matched
parity claim. [Station-only measurement](../build/goal-station-probe/footprint.json).

A build-only repeat from the 2026-11-29 worktree, using the native probe flags
listed below, links at 286,744 raw flash bytes, 25,976 cached OCRAM bytes,
and 93,040 Wi-Fi WRAM bytes. Against the archived 271,604-byte vendor probe,
the flash difference is 15,140 bytes. This repeat does not update the runtime
heap and stack peaks below.

The archived vendor ELF is unavailable, so compare its verified binary and
matching linker map directly with the current native ELF:

```sh
python3 tools/compare_wifi_footprints.py \
  build/wifi-vendor-parity/vendor-probe.bin \
  build/goal-builtin-final/probe.elf \
  --vendor-map build/wifi-vendor-parity/vendor-probe.map
```

The comparison checks the map's flash load extent against the binary length
before using its RAM sections. The current result is 15,140 extra flash bytes
and 1,676 fewer static on-chip RAM bytes for the native link.

The largest linked MAC functions guide the next flash pass. `mm_hw_config_handler`
is 4,444 bytes in the native probe versus 1,276 in the vendor archive;
`txu_cntrl_push` is 2,640 versus 480; and the native `rxuDispatchMpdu` is
3,918 versus 2,178 for the vendor `rxu_cntrl_frame_handle`. These are
function-size observations, not additive image deltas: the native functions
include ownership, malformed-frame, and recovery checks, and LTO moves helper
code across function boundaries. Forcing VIF registration and removal out of
the configuration handler reduced that function's size but grew the whole
probe by four bytes, so the change was reverted. Further savings need to
remove repeated work inside the handlers while retaining those checks.
The TX session checks at helper boundaries are required for synchronous
retirement and reset: removing three of them shortened the linked TX function,
but the host reentrancy suite caught preparation continuing after retirement.
The checks remain in the release image.

An otherwise matched diagnostic probe without the native WLAN calibration
links at 279,912 flash bytes, 7,272 fewer than the current dual-profile
build. That variant does not preserve the BL808 WLAN calibration behavior;
the number is an attribution measurement, not a replacement image.

The next shared-image size pass should start with RF/PHY profile overlap and
the MAC RX/TX handlers. The linked probe contains about 15 KiB of functions
with RF/PHY prefixes, 19 KiB with RX-layer prefixes, and 15 KiB with TX-layer
prefixes; these are function-size groupings, not recoverable byte counts.
The RF profile switches at runtime between BL808 WLAN calibration and the
legacy full-calibration format according to the managed bank, radio mode, and
crystal. Removing either profile would change supported configurations; shared
register programming and search stages are the useful deduplication targets.
Separately forcing both modem late-init branches out of line grew the matched
image by 60 bytes, so that trial was reverted.
The probe also contains about 12 KiB of named SAE/ECC/math functions. WPA3
group 19 uses those functions, and the current PKA ladder lacks blinding for
SAE secrets, so replacing that path requires a protected hardware algorithm
and connection tests before it can count as a size saving.

An otherwise matched diagnostic link without native WLAN calibration was
280,812 flash bytes before the fixed-array PHY change, 7,224 bytes below the
native-calibration link of 288,036 bytes. This is a code-attribution experiment,
not a functional replacement: the legacy RF path does not implement the
BL808-specific calibration. Even that reduced image exceeded the archived
vendor probe by 9,208 bytes. Retain native calibration while consolidating
common RF stages and reducing MAC/host code.

The three PHY register images also share a 24-bit prefix dictionary. Compile-time
checks compare every decoded word with the original tables. This removed 64
raw flash bytes from the matched probe and reduced the FreeNetRadio image from
570,148 to 570,020 bytes, with no static RAM change. This radio build
links 27,956 cached OCRAM bytes, 70,848 Wi-Fi WRAM bytes, and 5,568 PSRAM
global bytes. It reserves 20 KiB of OCRAM stack and a 1 MiB PSRAM heap. The
PHY table tests passed; this encoding has not yet had a new board run.

The packed PHY byte streams and their decode dictionaries now have fixed array
types in the runtime image; compile-time sequence construction stays in the
encoder. This removed another 76 flash bytes from the matched AP/STA probe
(288,036 to 287,960) and 64 bytes from the station-only FreeNetRadio image
(546,168 to 546,104), with no linked RAM change. All ten PHY table write
tests pass. These measurements are build-only; the radio candidate uses dummy
credentials and has not been flashed.

Further matched-link experiments did not justify a code change. Enabling GCC
identical-code folding saved only four flash bytes (287,960 to 287,956), and
enabling sibling-call optimization did not change the image. Replacing the RX
fragment's `pbuf_take` with a guarded direct copy increased flash by 64 bytes;
the 54 focused RX-copy tests passed, but the change was reverted because the
flash image grew and no target-cycle measurement established a speed benefit.
These results redirect the next size pass toward duplicated RF and MAC logic.

The RF register-program encoder already stores 597 ordered operations in 56
named bytecode arrays totaling 1,602 halfwords (3,204 bytes before linker
merging). A compile-time opcode count found 323 compact RMWs, 165 extended
RMWs, 68 full-mask RMWs, 40 stores, and one read. A new dictionary could
compress only part of the 68 full-mask entries and would add decoder code,
so this is a lower-priority flash target than the MAC
handlers. Reusing an already validated station pointer in `txu_cntrl_push`
reduced that function by eight bytes but left the whole matched image at
287,960 bytes; the trial was reverted. All 163 focused TX tests passed.
A specialized decoder for the one-bank register programs grew the current
AP-capable probe from 287,120 to 287,248 flash bytes because it duplicated
the decoder body. It was reverted; the shared decoder remains smaller.
An inspection of the 56 generated register-program arrays found 1,602 encoded
halfwords. In the matched linked image, the normal and native AGC programs
have a longest shared run of 40 complete-operation halfwords (80 raw bytes);
the low-power AGC program is not linked. Splitting those programs would also
add a decoder call, so their overlap cannot explain the 15.5 KiB flash gap.
The release linker also removes the unreferenced RX key and PN diagnostic
fields and their writes: explicitly guarding those writes left the image and
the linked protected-RX/PN functions unchanged. That trial was reverted.

The TX upper drop path now represents its three mutually exclusive reasons
with one status value instead of a separate Boolean and status. The matched
AP/STA probe shrank four bytes to 287,956 with unchanged linked RAM; the
FreeNetRadio image stayed at 546,104 bytes. The 12 sequence/session tests and
166 policy, submission, key-binding, and reset-admission tests passed. This
source change has not had a board run.

The ordinary M0 TX path no longer classifies internal null frames or updates
PAY counters solely for JTAG snapshots. Post-doorbell register snapshots are
guarded too, although the linker had already removed them from these builds.
Packet snapshots, JTAG diagnostic, connection trace, verbose trace, and TCP
DMA diagnostic builds retain the source instrumentation;
non-M0 host fixtures retain them too. The matched probe fell from 287,956 to
287,508 flash bytes and from 26,120 to 26,044 cached OCRAM bytes.
FreeNetRadio fell from 546,104 to 545,656 flash bytes and from 27,636 to
27,564 cached OCRAM bytes. Wi-Fi WRAM and PSRAM globals are unchanged.
The TX completion and lifetime tests pass; this change has not had a board
playback or burst-traffic run.

The internal-frame completion event and null/QoS-null builders also skip
caller, callback, and frame snapshots in ordinary M0 builds. These snapshots
remain in the same diagnostic configurations. The matched probe fell another
64 flash bytes to 287,444 and 16 cached OCRAM bytes to 26,028; FreeNetRadio
fell to 545,592 flash bytes and 27,548 cached OCRAM bytes. The keepalive
completion counter also drives in-flight accounting and remains active.

The internal TX admission path no longer calls `chan_is_on_channel` and reads
the channel context solely for a JTAG snapshot in ordinary M0 builds. The
functional TX readiness and ownership checks still run. TX trigger routing
and internal-frame completion counters also require a diagnostic build. The
matched probe fell from 287,444 to 287,252 flash bytes and from 26,028 to
25,976 cached OCRAM bytes. FreeNetRadio fell from 545,592 to 545,400 flash
bytes and from 27,548 to 27,484 cached OCRAM bytes. Wi-Fi WRAM and PSRAM
globals did not change. These images have not had a board traffic run.

FreeNetRadio's station-only RX dispatcher now omits AP destination lookup
and AP EAPOL delivery. The existing station-only VIF admission gate makes AP
VIFs unavailable; the RX path still rejects an unexpected non-station VIF.
The radio image fell another 256 bytes to 545,144 flash bytes, with no linked
RAM change. The AP/STA probe remains at 287,252 bytes and retains both AP
paths. The station-only EAPOL route test passes with checks on and off, and
52 general RX/AP dispatch tests pass. A board traffic run is still needed.

The station-only hostapd-context getter now returns nil directly, since AP
creation is rejected before a VIF or security context can be installed. The
AP/STA getter still reads the AP environment. This reduced the radio from
545,144 to 544,504 flash bytes with unchanged linked RAM; the AP/STA probe
remained at 287,252 flash bytes. The station-only AP gate and getter tests
pass in checked and firmware-style builds. Board playback remains untested.

Station-only message retirement skips AP rollback-reserve lookup, and the ME
station-add handler rejects an AP-task source before its AP ownership work.
Together these reduced the radio from 544,504 to 544,184 flash bytes. A
station-only WPA callback table then retained the same station and SAE
callbacks as the pinned supplicant but left AP callbacks empty. The linker
removed the AP WPA and hostapd routines, reducing the radio to 537,912 flash
bytes. Linked OCRAM increased eight bytes through alignment; Wi-Fi WRAM and
PSRAM globals did not change. The AP/STA probe still retains AP support and
links at 287,264 bytes after these edits. The callback table is checked
against the pinned SDK, 170 focused AP and message tests pass, and both
images build. Association and playback need a board run.

Two branch cleanup trials produced no linked saving and were reverted:
removing overwritten DHCP header diagnostics in an unlinked TX builder, and
reordering the VIF state/EDCA branch in the MM configuration handler. A shared
AGC-prefix helper increased a separate matched link by about 132 bytes while
passing 51 register-trace tests, so it was also reverted.

Associated RX now reuses the validated frame control, header length, and
LLC/SNAP classification when preparing a host upload. The matched probe fell
from 291,176 to 291,112 bytes and FreeNetRadio from 570,020 to 569,956 bytes,
with static RAM unchanged. All 86 focused RX tests passed. This change has
not yet had a new board run.

Native M0 builds map the checkout prefix out of generated C `__FILE__`
diagnostics. The filename remains available for assertions, while the matched
probe fell from 291,112 to 291,072 bytes and FreeNetRadio from 569,956 to
569,892 bytes. Static RAM is unchanged. The shorter diagnostics also make
flash-size comparisons less dependent on the checkout path.

The MM hardware configuration handler now computes basic confirmation IDs
from their request IDs. Compile-time checks cover each affected message pair;
the branches still decide whether a confirmation is due. This removes 64
bytes from the matched probe without changing static RAM. FreeNetRadio remained
at 569,892 bytes before the compiler change below. MM configuration, EDCA,
channel-lifetime, and beacon-interval host tests passed. A separate VIF-state
helper did not reduce the total link
and was not retained.

Native Wi-Fi release builds now allow GCC to merge identical control-flow
tails, while `bl808WifiPreserveCallSites` keeps separate sites for blob
comparison. In the same probe cache this reduced the raw flash image from
291,008 to 290,944 bytes. The build-only FreeNetRadio image fell from
569,892 to 566,692 bytes. Static RAM was unchanged in both links. All 81
focused TX tests passed, including the rate-policy oracle; the new images
have not yet had a board run.

The VIF shutdown path now clears its three timers directly, avoiding a
temporary array of timer pointers. The matched probe fell from 290,944 to
290,880 bytes and FreeNetRadio from 566,692 to 566,628 bytes, with static RAM
unchanged. All 235 focused MM, VIF, timer, and EDCA tests passed. This change
has not yet had a board run.

GCC's discretionary inlining enlarges the native MAC/PHY translation unit.
Disabling it for that unit reduced the matched probe from 290,880 to 290,740
flash bytes and static OCRAM by eight bytes. The build-only FreeNetRadio image
fell from 566,628 to 566,420 flash bytes and static OCRAM by eight bytes;
its Wi-Fi WRAM and PSRAM globals did not change. An equivalent flag on all
Nim Wi-Fi modules produced no probe saving, and disabling interprocedural
constant propagation grew the probe by 2,468 bytes, so neither was retained.
In a later matched probe, disabling small-function inlining grew the image by
72 bytes; disabling partial inlining saved only 56 bytes. Neither trial was
retained because it did not justify a broader change to MAC call sites.
Disabling inlining of once-called helpers grew the probe by about 1.9 KiB,
so that trial was also reverted.
The new images have not yet had a board run.

The ordinary host TX path no longer classifies every outgoing packet and
parses DHCP solely to update JTAG protocol counters. The matched probe fell
from 290,740 to 289,396 flash bytes and static OCRAM fell by 80 bytes.
FreeNetRadio fell from 566,420 to 565,140 flash bytes and also saved 80
static OCRAM bytes. The M0 diagnostic flag restores those counters; both M0
configurations build, and 104 focused TX/diagnostic tests pass. Network TX
behavior has not yet been rechecked on the board.

The ordinary M0 build also skips the four-word PHY snapshots taken at the
start and end of every scan channel. `bl808WifiPacketSnapshots` retains them
for scan diagnostics and the host fixtures still exercise the original path.
The matched probe fell from 289,396 to 289,332 flash bytes and saved 32 cached
OCRAM bytes. FreeNetRadio fell from 565,140 to 565,012 flash bytes and saved
32 cached OCRAM bytes. The scan-focused tests passed; these images have not
yet had a board run.

FreeNetRadio does not call the backend's optional 64-entry scan-history getter.
Its build now keeps the validated scan-item count but skips copying each scan
item into that history. The generic Wi-Fi and scan-diagnostic builds retain
the history API. The build-only radio image fell from 565,012 to 564,948 raw
flash bytes; PSRAM globals fell from 5,568 to 2,816 bytes. Cached OCRAM and
Wi-Fi WRAM are unchanged at 27,836 and 70,848 bytes. Four scan-history tests,
including the count-only radio branch, passed. The new radio image has not
been tested on the board.

Ordinary M0 RX dispatch no longer updates classification and drop counters
on every frame solely for JTAG diagnostics. `bl808WifiPacketSnapshots` or
`bl808WifiRxCounters` retains them, and non-M0 test fixtures still execute
the original counter path. The matched probe fell from 289,332 to 289,076
flash bytes and from 26,288 to 26,232 cached OCRAM bytes. FreeNetRadio fell
from 564,948 to 564,692 flash bytes and from 27,836 to 27,764 cached OCRAM
bytes. Ninety-seven RX/EAPOL tests passed and an M0 counter-enabled build
retained the expected symbols. The new images have not had a board run.

The ordinary LTO link no longer forces legacy JTAG-only debug symbols into
the image. `bl808WifiJtagDiag` or `bl808WifiPacketSnapshots` retains the
named counters for diagnostic builds. This removed 704 flash bytes and 112
cached OCRAM bytes from the matched probe, and 704 flash bytes and 112
cached OCRAM bytes from FreeNetRadio. The resulting radio image is 563,988
flash bytes, 27,652 cached OCRAM bytes, 70,848 Wi-Fi WRAM bytes, and 2,816
PSRAM global bytes. The diagnostic probe compiled and kept all 35 requested
symbols. This is a build-only comparison; the radio image has not had a
board run.

FreeNetRadio now selects `bl808WifiStationOnly`. It never creates an AP
interface, so its AP task callbacks no longer retain the AP management path.
The station-only manager and request APIs reject AP operations immediately,
and VIF registration rejects an AP type before changing firmware state. The
general native Wi-Fi build still includes the AP handlers; at this stage its
matched probe remained at 288,372 flash bytes. The station-only radio image fell from
563,988 to 553,600 flash bytes, cached OCRAM from 27,652 to 27,628 bytes,
and Wi-Fi WRAM from 70,848 to 70,704 bytes. PSRAM globals remain 2,816 bytes.
Six AP-host tests and two station-only VIF tests passed; the radio image built
through the hardware harness with dummy network credentials. Playback and
association on the board remain to be checked with real credentials.

FreeNetRadio now reserves 512 KiB rather than 1 MiB of PSRAM for its heap.
The app linker profile retains a 1 MiB default for other images. The earlier
Ox64 playback memory probe peaked at 243,568 heap bytes, leaving 280,720
bytes of headroom in the smaller reservation. At this stage the build-only radio
still linked at 553,600 flash bytes with unchanged static RAM and a 524,288-byte
`.heap` section. This heap change needs a matched playback and TLS run on the
board before treating the smaller capacity as validated.

Routine scan and connection progress prints now require an existing verbose,
trace, or diagnostic build define. The host manager still returns the same
statuses and updates the same connection state; a diagnostic probe retains
the progress messages. This cut the full AP-capable probe from 288,372 to
288,024 flash bytes with unchanged static RAM. The radio fell from 553,600 to
553,344 flash bytes; cached OCRAM rose from 27,628 to 27,644 bytes because of
section alignment, while Wi-Fi WRAM and PSRAM globals stayed at 70,704 and
2,816 bytes. Host scan and connection tests passed, and both M0 images built.
The radio still needs a matched board playback run.

The station-only radio also discards AP-only beacon and TIM messages, AP
rollback on reset and VIF removal, the AP power-save gate on internal TX, the
AP MLME fallback on nonassociated RX, and beacon TX and completion paths.
The station RX path no longer runs AP power-save service, management RX treats
embedded AP mode as disabled, and TBTT skips AP VIF traversal and beacon-queue
clearing while retaining station aging. The station-only VIF gate also rejects
all non-station types before allocating a VIF, so station deletion omits AP
power-save cleanup. Station-only RX dispatch now omits AP add/delete handlers,
postponed station TX skips AP power-save selection, and ME startup skips AP
manager reset and AP reply handling. At this stage the build-only FreeNetRadio image
was 534,584 flash bytes, 27,172 cached OCRAM bytes,
69,520 Wi-Fi WRAM bytes, and 2,816 PSRAM global bytes.
It reserves 524,288 PSRAM heap bytes and a 20,480-byte M0 stack at the top
of OCRAM. This is 18,760 fewer flash bytes and 1,184 fewer Wi-Fi WRAM bytes
than the earlier 553,344-byte radio build. The full AP-capable probe is
287,124 flash bytes and retains its AP paths. Focused AP, VIF, TX, and RX
tests pass, including station-only postponed TX and ME startup. Association,
playback, and burst traffic still need a board run
with the bench credentials.

Enabling GCC's standard memory/string builtins for native Wi-Fi builds reduced
the AP-capable probe from 287,128 to 286,744 flash bytes and FreeNetRadio
from 534,584 to 531,832 flash bytes. Linked static RAM did not change.
The custom bare-metal libc entry points remain available. The formatter,
diagnostic-print, and RX-copy host tests passed (121 cases), and both images
built. The radio reduction includes a smaller linked MP3 decoder; PCM and
playback behavior still need a matched hardware run.

The RX key lifetime check now reuses its validated descriptor index instead
of mapping the same pointer twice under one IRQ guard. In the matched probe,
this removed eight raw flash bytes; FreeNetRadio's linked footprint was
unchanged. All 89 focused key epoch, cipher, decapsulation, and MIC tests
passed. The removed lookup is visible in disassembly, but receive-cycle
impact has not been measured on the board.

The RX key-index lookup now walks table addresses directly rather than
calling station and VIF entry helpers for every comparison. An exhaustive
host test compares every byte address in both tables, adjacent addresses,
all valid keys, nil, and an unrelated pointer with the previous enumeration.
The same-command AP/STA probe fell from 287,248 to 287,192 flash bytes with
unchanged static RAM. FreeNetRadio fell from 534,776 to 534,712 bytes.
The generated lookup no longer calls either entry helper, but target cycle
counts and board traffic behavior have not yet been measured.

TX upper control now keeps the station entry captured before admission and
reuses it for sequence assignment and rate-policy preparation. The session
checks after reentrant calls still validate that the same station owns the
descriptor. A session check between the security result and rate-control call
remains only in connect-trace builds, where trace output can reenter the driver.
The matched AP/STA probe fell from 287,192 to 287,184 flash bytes, with no
static RAM change; FreeNetRadio stayed at 534,712 bytes. The linked TX routine
shrank by 28 bytes in the radio build. Target TX cycles remain unmeasured.

Strict RX replay admission now forms the next packet number once and compares
it as one 64-bit value instead of repeating a high/low comparison ladder.
The matched probe fell from 287,184 to 287,180 flash bytes and the build-only
FreeNetRadio image fell from 534,712 to 534,648 bytes; linked RAM did not
change. The linked replay routine shrank by six bytes. All 107 focused RX,
management, and key-lifetime tests passed. Link-time partition trials using
`none`, `one`, and `balanced`, and a no-small-inline trial, all increased
probe flash size, so the existing build settings remain in use.

The normal RX replay-commit path now checks the frame and key once while its
IRQ guard owns both identities. The replay helper only updates the counter;
it cannot recycle the descriptor or replace the key. Snapshot builds retain
the second check after their diagnostic callback. The matched probe fell from
287,180 to 287,124 flash bytes and FreeNetRadio from 534,648 to 534,584,
with no linked RAM change. The focused RX suite passed, including an M0
release-mode CCMP replay dispatch test. Board RX cycles and burst behavior
remain unmeasured for this change.

The scan probe-request builder retains its 200-byte IE snapshot before TX
frame allocation. A direct-read trial cut its local stack allocation from
272 to 80 bytes and its linked function from 462 to 442 bytes, without
changing either complete image size. It was reverted: allocation recovery
can flush confirmations and invoke firmware callbacks before the frame is
built, so the snapshot preserves the request's original IE bytes. The scan
and station TX fixture's host layout pragma was repaired; all 200 focused
checks then passed. The dedicated probe lifetime fixture was repaired too:
its 24 checks pass, including a recovery callback that rewrites the shared
IE buffer and a mutation that removes the snapshot.

The Wi-Fi console formatter now reserves 22 digit bytes for 64-bit octal,
decimal, and hexadecimal values, rather than 64. Generated M0 code reduced
the formatter's local stack allocation from 80 to 48 bytes. The linked probe
and FreeNetRadio flash and static RAM sizes did not change. All 67 console
format tests passed, including a maximum 64-bit octal boundary case.

Management RX resolves the station-to-VIF fallback once and reuses the
captured index for peer admission after `rxBindVif`, which only updates the
frame identity. In the matched probe this removed 64 flash bytes with no
static RAM change; 295 RX/management tests passed. The full FreeNetRadio
build retained its 570,148-byte image size. A scan-only JTAG RAM build did
not fit its RAM linker region, so this change has not had a new board run.

The BIP-CMAC path reuses its 64-byte RX chunk for the 802.11 header snapshot
and 20-byte AAD. The 2026-11-29 build-only FreeNetRadio image fell from
570,212 to 570,148 bytes; its static RAM and the standalone Wi-Fi probe size
did not change. The linked MIC function's local stack frame fell from 176 to
160 bytes. All 202 BIP RX/TX oracle and key-lifetime tests passed. This change
has not had a new board-level BIP exchange test.

The native probe now derives the AP PMK directly into retained WPA storage,
shares the station PMK derivation, and unwraps EAPOL key data in place. Against
the previous native build, this saves 320 flash bytes with no change to static
RAM. In matched Ox64 runs the AP retained 1,088 rather than 1,240 heap bytes
after start, and the cumulative heap peak was 2,640 rather than 2,784 bytes.
The EAPOL unwrap wrapper's reported stack frame fell from 272 to 16 bytes;
the wrapper now writes into the existing key-data buffer. A matched D0
FreeNetRadio link fell from 619,356 to 618,972 raw kernel bytes, with static
RAM unchanged.
Both runs connected as a station and started and stopped the AP; neither run
attached an AP client. [WPA storage patch](../tools/bl808_wifi_wpa_storage.patch).

A second vendor build uses the legacy BL616-derived `librf_bl808.a` archive
and links at 288,164 flash bytes and 130,020 static on-chip RAM bytes. On
the Ox64, JTAG identified the stop at `phy_init` line 586. The archive
expects modem version 32, and the board's `HDMVERSION` of `0x00010001`
decodes to 21. The demo-compatible RF build completed discovery on the
same bench network. Its station connection returned firmware status 5 and
reason 12 with and without a host-provided BSSID and channel. The two linked
comparisons cover flash and static RAM. Runtime peaks can be compared only
for workloads that complete on both images.

In a separate Ox64 measurement, the vendor probe registered an AP interface
and verified successful AP startup in the firmware confirmation. Both probes
started a WPA2 AP on channel 6 and serviced it without an attached test client.
Heap and stack peaks are cumulative since boot.

| Runtime peak in bytes | Vendor | Native | Native minus vendor |
| --- | ---: | ---: | ---: |
| Heap after Wi-Fi initialization | 560 | 504 | −56 |
| Stack after Wi-Fi initialization | 712 | 1,380 | +668 |
| Heap after AP service | 2,288 | 2,960 | +672 |
| Stack after AP service | 1,436 | 1,792 | +356 |

The native probe started at 482,900 flash bytes and 145,192 static RAM bytes.
Each native station and AP handle owns its lwIP netif, and the driver owns
its hostname storage. The native build drops the SDK manager's duplicate
profile, scan, and connection-statistics storage.
M0 native Wi-Fi builds select the E907's XuanTie address calculation,
bit manipulation, multiply-accumulate, and indexed load and store instructions
with GCC. The BL808 M0 accepts the emitted `th.mula` and `th.muls`
instructions. A paired-memory trial trapped on `th.swd` on the same board.
Call-site comparison and QEMU builds target the base instruction set.
Standard M0 native Wi-Fi builds use `-msave-restore` to share register-save
and register-restore code through libgcc, and use `-flto-partition=1to1` for
link-time optimization.
In a matched 2026-11-29 probe build, `-flto-partition=none` increased the raw
image from 290,880 to 291,584 bytes; the default partition remains smaller.
The standard M0 native build shares the station and VIF address calculations
and restores the saved machine interrupt-enable bit with a masked CSR set.
The standard native Wi-Fi flash layouts group small zero-initialized globals
in cached OCRAM. Startup sets `gp` before RAM initialization so the linker
can shorten accesses to those globals.
The native image needs strict alignment for CPU accesses to Wi-Fi WRAM.
The M0 uses aligned accesses for TX and RX descriptors, station and VIF
records, rate-control tables, channel and power-save state, firmware-owned
RF and PHY records, and IPC and kernel messages. Build-time checks preserve
the firmware ABI and DMA offsets. Over-the-air frame views retain their
packed layouts.
The AP configuration, HT capability, BSS status, and security overlays use
aligned loads and stores. Station registration uses the MAC management
handler's aligned request snapshot and returns the selected station's
generation after checking it against the snapshot taken before logging.
The PHY channel definition, scan entries, and off-channel requests use
halfword-aligned channel fields. The scan handler aligns its local copy
before passing it to the channel scheduler.
Deferred kernel messages share one identity lookup across their private
metadata lists. Message release detaches the metadata under one IRQ guard
before calling the allocator and notifying the scheduler.
Station and interface removal, association, and beacon submission reuse
their post-callback ownership checks. Channel callbacks compare the live
state against the captured generations and channel context before resuming.
Channel updates and SA Query transmission each reuse their ownership check.
Periodic and threshold RSSI notifications share allocation and delivery, with
an interface ownership check after each callback.
TX triggering reuses its reset check. VIF registration and removal use the
same ownership check while the VIF is detached. VIF activation and MAC
refresh share the four-queue EDCA writer.
AP and station setup share batch allocation. They use the same request
specifications as station teardown. AP setup requests recovery on allocation
failure. Station setup reports a failed attempt, and station teardown retries
the step on its timer.
AP startup replies share one backing allocation. A separate allocation holds
the commands and replies reserved for rollback or an allocation-free stop.
Each backing allocation is released when the kernel retires its last message.
AP startup rollback and normal shutdown share security-field clearing and the
stop callback. Each path keeps its existing order of state changes.
AP startup and ME control share queued-message cancellation. Cancellation
stops at the first removal, so a free callback can reuse the address safely.
AP deauthentication and disassociation share receive validation and station
removal. Disassociation sends its response before removing the station.
VIF initialization and removal share the free-list reset routine. Broadcast
station setup uses one loop for both interfaces. Station registration shares
stack storage between its mutually exclusive WPA and WEP key plans.
RX admission, split-beacon reads, and host upload check descriptor links,
pool addresses, and buffer ownership in one pass through each DMA chain.
Lower RX carries the admitted descriptor and payload span through dequeue
and passes its checked generation and header to upper RX. Both layers use
the same descriptor lookup when a callback can retire a frame or its peer.
Raw and decapsulated RX share descriptor preparation after DMA transfer.
Control, management, and unassociated raw uploads use the same transfer
ownership check.
Beacon processing and WMM updates use the RX admission record. They check the
captured peer and frame generation before parsing the beacon.
Data RX shares one SNAP classifier for control-port admission, A-MSDU
validation, Ethernet conversion, and diagnostics. The host allocates ordinary
RX pbufs before masking IRQs for the DMA copy. It rechecks the upload lease
before each protected read. A-MSDU delivery validates the whole aggregate and
copies each subframe from DMA into its final pbuf with link-layer headroom.
Lower RX uses one handoff to upper RX. Peer processing and beacon handling
use separate call frames, and the receive loop rechecks ownership before
handoff. RX buffer retirement still follows upper RX ownership.
Upper RX selects both MAC addresses from the ToDS and FromDS bits before
copying each address once.
MAC address and key writes share their station ownership check. The check
reads the captured MAC address by reference and compares its two words.
The key writer reads the wire length and control-register fields from one
cipher table.
The management and null-frame builders share their MAC address writer.
Station authentication and association share frame release and failure reporting.
The station association builder bounds the SSID, rate and security IE prefix
with one capacity check and derives the encoded size from the write cursor.
Scan result publication compares the live entry with its captured snapshot.
The RV32 path compares the fixed layout directly, and the scan handler
prepares WPS callback data only when a callback is registered.
The scan handler validates each beacon or probe response once and reuses
the validated SSID, DS channel, WPA, and RSN elements for later processing.
Directed scans also keep the admitted legacy rates for association setup.
Callers reset the scan cache by slot index while holding the IRQ guard.
Result preparation and directed joins use separate call frames and share one
ownership record. In two matched BL808 runs, the discovery stack watermark
fell from 1,392 to 1,216 bytes. The connection watermark was 2,080 bytes in
both control runs and 2,120 and 2,080 bytes with the refactor.
Internal TX preparation rechecks ownership around logging callouts. It passes
the locally captured session by reference. AP power save and the station
beacon timer also pass their captured ownership records by reference.
The Wi-Fi, HTTP, and application flash layouts link the native MAC/PHY,
Wi-Fi host services, lwIP, the WPA supplicant, and the SDK's big-integer
and elliptic-curve library with LTO. The linker retains named counters
used by the JTAG harness. GCC optimizes standard memory operations,
including copies emitted by Nim, and limits inlining that enlarges Wi-Fi
startup and service stack frames. Vendor console calls use their original
entry points. The console formatter uses native-width output counts with
the C `int` return limit and full-width integer arguments.
Normal, forced, and unqueued host TX completions share publication while
keeping their accounting and buffer-release rules. Station and interface
retirement share queue selection, detachment, and completion draining.
TX submission, sleep scheduling, authentication RX, and SSID lookup keep
separate call frames so their local storage stays scoped to those calls.
The supplicant adapter uses the SDK's C types for key installation and IE
callbacks. The build treats LTO type mismatches as link errors. Mbed TLS
library sources use the M0 Wi-Fi size flags. The patched SDK header
lets the linker discard unused globals. [SDK setup](bl808_vendor_blobs.md).
The native supplicant's PBKDF2 entry point consumes prepared WPA2 keys and
shares the synchronous SHA-1 derivation for other valid inputs. Long keys
and salts use SHA-1 streaming for the portions that span multiple blocks.
The optional SHA lease profile retains the SDK's PBKDF2 call.
Management RX shares a frame-ownership check across its callbacks. Management
frame routing and directed scan filtering use the common six-byte address
comparison.
Beacon reporting uses the MAC's bounded IE lookup for SSID and channel,
parses WPA and RSN data into the event's local scratch array, and combines
the cipher flags before publishing the result. Host queue send and receive
share one transfer loop. One-byte MAC requests share allocation and submission.
For ECC-only WPA3 SAE, the supplicant sizes its temporary stack arrays using
the SDK's 66-byte ECC scalar bound. The commit buffer has 200 bytes of
capacity plus space for any anti-clogging token. Native Wi-Fi uses Mbed TLS
for SAE with blinded software scalar multiplication. Standalone Wi-Fi builds
use group 19 with a three-bit comb window and the specialized P-256 reducer.
TLS builds share the arithmetic and keep the full curve set.
[Supplicant math adapter](../src/bl808/wifi_mbedtls_sae.c).
The legacy WLAN and Bluetooth power-gain defaults occupy 108 bytes of flash
as 27 packed rows. Compile-time checks compare every decoded field with its
original value. RF register programs store their instruction words in fixed
arrays. The native PHY shares a flash dictionary across the two AGC tables and
the LDPC table. Build-time checks compare each decoded word with its original
value. The loader writes directly to PHY memory in address order. Native and
legacy RF calibration share the ROSCAL and RCCAL search and result loops.
Each profile supplies its register lanes, masks, and calibration stages. Fixed modem
and RF startup sequences use the shared register-program interpreter, including
BL808 TXCAL and ROSCAL setup and legacy RF initialization. The BL808
TX gain defaults are packed at compile time and read directly from flash. Full
RCCAL, FCAL, and ROSCAL search histories are available with
`bl808WifiRfTraceHistory`.
The kernel task descriptors and dispatch records live in flash. The task
state words live in RAM. The event scheduler keeps the argument-free
callbacks in flash and derives the TX queue arguments from the event index.
The allocator reserves bin
heads for reachable aligned sizes. The scan, HTTP, and all-core layouts
size the bin table for an arena of up to 64 KiB. On RV32, these layouts use
16-bit allocation sizes in the heap header, cutting the default header from
24 to 16 bytes. The matched standalone run measured 2,784 bytes peak heap,
down from 2,960 bytes. FreeNetRadio reserves a 512 KiB arena.
MAC initialization uses packed sequences for its fixed register accesses.
One loop scales the three equal-width fields in the same register in hardware
order and reports overflow at the original field. Station, interface, and
scan ownership checks and firmware forward declarations expose non-throwing
contracts so the compiler can omit exception checks at those call sites.
CPU-only MAC control state and RF configuration scratch use cached OCRAM.
DMA descriptors and buffers have
explicit Wi-Fi WRAM sections in the LTO layouts. The all-core enclave layout
also keeps its RX software queue nodes in WRAM to preserve the stack guard.
Legacy RF power compensation captures the selected rows and adjustment, then
merges each field into the live register in hardware order. In the release
link probe, the largest compiler-reported stack frame for this replay fell
from 272 to 80 bytes. Native WLAN, legacy WLAN, and Bluetooth use the same
TX calibration search with their own measurement timing. The native and
legacy RF calibration profiles share the save and restore loops, with ordered
register lists for the words each profile owns. LO calibration saves into its
caller's snapshot. RF measurements share a READY polling loop with a separate
stall counter for each calibration path.
WLAN and Bluetooth share the TX calibration field packing routine. The
linked gain rows take 108 bytes across both tables, down from 756.
The divider and counter tables store a base and fixed step per crystal,
with a bitmask marking extra increments between channels. Tests compare
every decoded entry with the vendor table. The gain and bandwidth routines
share register-update sequences while preserving the order of accesses.
Scan discovery and association prefer RSN over WPA and share an aligned
36-byte parser result buffer on RV32. The SDK parser writes a 32-byte
result and the SDK-less parser clears all 36 bytes. Scan admission matches
the WPA and WMM vendor prefix once per element. Scan results and their
SSID and channel caches share one slot lookup. Scan and management RX share
the configured channel lookup. TKIP reads a received MIC through the same
bounded DMA-chain copy used by other RX consumers.
Scan callbacks use a common request and result ownership
check before updating state. The scan and AP diagnostic build can capture
the UART mirror over JTAG. Beacon, probe response, and association response
builders share the HT and WMM element writer. Normal and forced TX submit
paths share descriptor preparation and keep their own ACK and queue policies.
For ordinary FreeNetRadio builds, the mirror can be requested through the hardware
harness's `--jtag-memory-log` or a positive `HwValidationLogCapacity`.
The linked footprint table covers static allocations. Heap peaks and stack high-water
marks use the `WifiFootprintRuntime` build with `WifiFootprintSsid` and
`WifiFootprintPassword` set for the bench network. The probe records
cumulative TLSF heap peaks and stack high-water marks in `wifiFootprintRuntime`.
Compare phases that complete successfully under equivalent workloads.

For the native probe, use `-d:bl808m0 -d:bl808kernel -d:bl808WifiNimFw`
with `bl808WifiUseBl808Rf`, `bl808WifiNativeWlanCalibration`,
`bl808WifiRealLwip`, `bl808WifiRealLwipTcp`, and
`bl808WifiRxPbufInput`. Build that revision’s probe in the historical checkout
with that revision's configuration, `-d:bl808m0 -d:bl808kernel
-d:bl808WifiVendor`, and a clean SDK checkout. Inspect the ELF sections
with `riscv64-unknown-elf-size -A` and the raw image with
`riscv64-unknown-elf-objcopy -O binary`.
The comparator reports those metrics from the two ELF files. Its `--check`
mode enforces the vendor limits. [Comparison tool](../tools/compare_wifi_footprints.py).

### Smaller packet pools

The 41-slot scan/AP ring uses 78,392 bytes for payloads and descriptors.
Each slot uses 1,736 payload bytes and 176 descriptor bytes, plus 29 bytes
for private session, upload generation, and channel validity tracking before
section alignment. FreeNetRadio's 24 TX packet buffers
use 38,496 bytes (1,604 each) and its 16 MAC records use 9,920 bytes
(620 each). Four packet buffers are included in the 9,436-byte
`ipc_shared_env`. [RX storage](../src/bl808/wifi/fw/global_state/storage.nim) ·
[TX pool layout](../src/bl808/wifi/ipc_host/layout.nim).

| Build-only comparison before the size pass | Wi-Fi WRAM bytes | Additional bytes freed vs. its paired default |
| --- | ---: | ---: |
| Scan/AP with 8 RX slots instead of 41 | 47,120 | 64,336 |
| FreeNetRadio with 16 TX packets, 16 host slots and 16 MAC records | 78,064 | 25,664 |
| FreeNetRadio with 4 TX packets, 1 host slot and 2 MAC records | 51,712 | 52,016 |

The 16-packet radio build reached all 16 packet buffers during playback
at 80 probes/s with bursty traffic. A matched D0-decoder replay with 24
and 32 packet buffers reached 16 live buffers with either capacity. Both
recorded zero packet-pool stalls and zero additional playback underruns.
The 24-packet default frees 12,832 bytes of Wi-Fi WRAM in the matched radio build.
Allocation uses a free bitmap.
Profiler builds report packet occupancy and retry-held peaks alongside
DMA-record pressure and pool stalls. The last row gives the minimum
supported split-pool configuration and allows just one outstanding host
credit. [TX counters and ownership](../src/bl808/wifi/ipc_host/tx_dma_pool.nim).

To reproduce the measurements with dummy credentials, run the harness
with Nim 2.2.6 and RISC-V GCC 14.2.0. Append
`--nim-define WifiTxPacketBufferCount=16` for the first FreeNetRadio
comparison, or `--nim-define WifiTxPacketBufferCount=32` for the matched
playback control. The ELF reports reserved heap and stack regions separately.
Runtime peaks require measurements during association, TLS handshakes and
sustained traffic.

```sh
BL808_WIFI_SSID=memory-audit BL808_WIFI_PASSWORD=audit-only-123 \
  .venv/bin/python tools/hw_validate.py --build-only \
  --test m0_wifi_nimfw_scan_hal_test --test freenetradio \
  --work-dir "$PWD/build/wifi-footprint"
riscv64-unknown-elf-size -A build/wifi-footprint/bin/*/kernel.elf
wc -c build/wifi-footprint/bin/*/kernel.bin
```

## Rate feedback

For the normal eight-attempt singleton policy, the initial transmission and
up to four retries use the primary rate. The sixth attempt can first use
fallback. Confirmation accounts against the submitted DMA policy and
advances a fallback rate trial only once the hardware reached that rate.
A stale station or sample-table generation cannot credit a replacement
trial. The compatibility ABI still handles reports without a submitted
singleton policy.
[TX confirmation](../src/bl808/wifi/fw/tx_layer.nim) ·
[Rate counters](../src/bl808/wifi/fw/rate_control.nim).

## TX airtime admission

Adaptive DQL is enabled by default on split-pool M0 builds, including
FreeNetRadio. It starts at 4 ms of estimated outstanding bulk IP airtime.
Use `--nim-define bl808WifiFixedTxAirtime=1` for a fixed 4 ms comparison.
Set `--nim-define WifiTxAirtimeBudgetUs=0` to disable the limit or set it to a
different fixed limit in microseconds.
Frame size and the station's primary rate policy determine the estimate.
The gate checks the head of each queue and admits a single oversize frame
when the pending airtime is zero.
The first observed MAC DONE returns the charge. Flush and reset also
return charges for canceled frames. The MAC record and packet still follow
their usual DMA lifetime.

The completion-driven controller uses 1 ms steps from 2 to 8 ms. It raises
after two consecutive 32-completion windows with confirmed budget starvation after refill. It
lowers after four consecutive windows with a fed MAC and at least 1 ms
pending immediately after each eligible completion. Sparse traffic,
channel pauses, and resource shortages hold the current limit.

With `--nim-define radioProfiler=1`, the capture includes budget deferrals,
pending airtime and MAC doorbell-to-DONE latency. Adaptive captures also
record the budget transitions and their triggers. Percentiles are histogram
upper bounds. Only flights observed entering the MAC and reaching DONE in
the capture window contribute to those percentiles.

## Validation

The [hardware manifest](../tools/hardware_validation.json) defines the
expected markers, credentials, and build flags for these bench cases.

| Case | What to check |
| --- | --- |
| `m0_wifi_nimfw_scan_hal_test` | Native init, scanning, and AP start/stop |
| `m0_wifi_hal_test` | Association with the configured bench network, status, and disconnect |
| `m0_wifi_ap_channel_sweep` | AP channel coverage on a bench with matching clients and credentials |
| `m0_wifi_connected_scan_ab` | Scanning while associated, with host and firmware observations |
| `freenetradio` | Playback, application replies, and optional profiling under load |

Begin with `--build-only` or `--dry-run`; use the
[hardware guide](hardware_validation_harness.md) for the live transport.
The [model fuzzer](wifi_model_fuzzer.md) checks scheduling and protocol
ownership cases on the host.

```sh
.venv/bin/python -m pytest -q \
  tools/test_wifi_frame_rate_feedback.py \
  tools/test_wifi_ipc_host_lifetime.py tools/test_wifi_rx_dma_ring.py
```

For the AP sweep, use a provisioned bench client and set
`BL808_WIFI_AP_BENCH_PASSWORD` in the harness environment. The test uses
the US channel plan, channels 1–11. Host tests for other frequency
encodings establish that the request can be constructed. On-air evidence
requires a permitted setup and a matching peer.

For the connected-scan test, supply `BL808_WIFI_SSID` and
`BL808_WIFI_PASSWORD`. Keep a fixed-rate HTTP or UDP echo workload running
across the control, scan, scan, control windows. Check scan confirmations,
traffic counts, and whether the run ended on a disconnect or error. The
`event=finished` marker also appears after early termination.
See the [original connected-scan protocol](https://github.com/gabearro/bl808-hal-nim/blob/eb932dddbb56ac5131b3d398e5463f18008fc639/docs/wifi_connected_scan_ab.md).

## Check link margin first

Missed MAC ACKs during authentication, association or the four-way handshake
are the symptom of a link without margin as well as of a firmware fault.
Establish the link budget before reading firmware traces:

- Build with `bl808WifiVerboseScan` and compare the Ox64's scan RSSI for the
  target BSS with a nearby host's reading of the same BSS and channel.
- Start the Ox64 AP on the target channel and read its beacon RSSI at the
  host. On macOS run a CoreWLAN `scanForNetworks(withSSID:)` script through
  `/usr/bin/swift`; a separately compiled binary has no Location permission
  and only reports networks the Mac already knows.
- Confirm that the last run that worked used the same AP. The scan log
  prints a channel and an RSSI, which do not identify the AP. Check the SSID
  compiled into the old image, and the BSSID when the log has one.
- Reflash a cached `fw_boot2_image.bin` from a run that worked with
  `--uart-anchor-flash-image ... --uart-anchor-flash-image-address 0x10000
  --uart-anchor-flash-image-end 0x100000` and read its scan RSSI. An old
  image that reports the same level as the current build rules out a receive
  regression between the two builds.
- Start the Ox64 AP with `bl808WifiApDiscoveryDiag` and send it directed
  probe requests from the host. `nimfw_ap_probe_trace` counts the probe
  responses that were ACKed, which measures the transmit and ACK path on a
  link with margin.

On the bench Ox64 on 2026-11-30 every AP on channels 1, 6 and 11 read 40 to
42 dB lower at the Ox64 than at the Mac beside it. The target AP read
-47 dBm at the Mac and -88 dBm at the Ox64. The Mac read the Ox64's beacons
at -66 dBm and the Ox64 read the Mac's probe requests at -58 dBm. The Mac
ACKed 15 of 21 probe responses. Other stations ACKed none of 94, and the
Ox64 heard them at -89 dBm or lower where their level was recorded. The
carrier offset between the Ox64 and the Mac was 1 to 2 ppm.

Join results followed the level at which the Ox64 heard the AP. The joins
that passed on 2026-11-26 used a different AP at about -63 dBm. On
2026-11-29 the target AP read -72 to -79 dBm and 19 of 70 runs joined. On
2026-11-30 it read -88 dBm and none joined, including three replays of an
image that had joined the night before. The vendor blob showed the same
loss on 2026-11-29: the AP ACKed 2 of 14 authentication frames at the
20 dBm setting.

The loss was not specific to that AP. On 2026-11-30 a bench build sent
unicast probe requests to all 16 BSSes in range. At the 20 dBm setting the
two BSSes heard at -77 dBm ACKed 17 of 60 frames with up to eight attempts
each, the three at -82 dBm ACKed 12 of 84, and the target's three BSSIDs at
-86 to -87 dBm ACKed none of 144. `bl808WifiDsssHighPower` raised those
counts to 29, 22 and 1. A peer that the Ox64 hears at -77 dBm should ACK
nearly every frame, so the board's uplink is much weaker than its downlink.

`bl808WifiDsssHighPower` is an opt-in for the native RF path. It requests
28 dBm for the DSSS/CCK rates, above the 20 dBm top row of the gain table,
and raised the beacon level at the Mac to about -60 dBm. It exceeds the
vendor's rated power and leaves the OFDM rates unchanged.
[Startup profile](../src/bl808/wifi/support/backend_startup.nim).

## Measure packet loss

Compare the same board and AP, channel, workload, firmware options, and
receive deadline across runs. Retain the number of offered probes, host
replies, and underruns for each run. A MAC ACK is link-layer feedback.
The host can still miss the corresponding reply if forwarding or delivery
occurs past its receive window.

On the Ox64 bench on 2026-12-05, FreeNetRadio completed 2 of 4 status
requests, none of 3 full page requests, and 5 of 16 pings on the original
access point. With the same firmware logic and board position, a nearby
2.4 GHz access point on channel 11 measured -62 dBm at the Ox64. DHCP
completed during the first discovery window, all 7 HTTP responses arrived
in under 230 ms each, and all 16 pings returned. The comparison changed
both the access point and channel. Back on the original access point, the
Ox64 associated at -84 dBm and received MAC ACKs for 1 of its first 24
DHCP transmissions. It still had no lease at the end of that check.

For TX, correlate software queue admission, MAC submission and DONE,
retry count, and host reception. For RX, record the ring depth together with
overflow and delivery counters. Use an on-channel monitor and match uplink
sequence number, QoS TID, and timing when distinguishing missing AP
responses from local ACK handling. A monitor can miss frames, so use fully
captured chains when making claims about individual retry sequences. Use
[Profiling](profiling.md) for CPU and playback measurements.

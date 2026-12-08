# Build settings of the radio firmware that are not Nim defines. Nim reads
# this file when it compiles freenetradio.nim (the host tests are other
# projects and do not see it).

# The receive window allows the sender to keep moving across an RTT. On weak
# Wi-Fi, advertise shorter segments and report out-of-order data with SACK.
if defined(radioWeakLink):
  switch("passC", "-DTCP_WND=24576 -DTCP_MSS=512 -DTCP_SND_BUF=2920")
  switch("passC", "-DLWIP_TCP_SACK_OUT=1 -DTCP_OOSEQ_MAX_BYTES=12288")
else:
  switch("passC", "-DTCP_WND=10240")
switch("passC", "-DTCP_LISTEN_BACKLOG=1")

# Hardware validation supplies an explicit capacity when it captures over JTAG.
if not defined(HwValidationLogCapacity) and not defined(bl808WifiHwValidationLog) and
    not defined(bl808WifiConnectTrace):
  switch("define", "HwValidationLogCapacity=0")

# The radio does not query the optional 64-entry scan history. Keep the scan
# count for connection/status handling without copying every beacon into it.
switch("define", "radioNoScanHistory")

# FreeNetRadio only creates a station interface. Omit AP task handlers from
# this image while retaining AP support in the general native Wi-Fi build.
switch("define", "bl808WifiStationOnly")

# Leave Wi-Fi SRAM headroom for the TX pools.
if not defined(WifiRxRingSlots):
  switch("define", "WifiRxRingSlots=8")

# Keep host submission slots separate from the live MAC DMA chain.
if defined(bl808WifiCombinedTxSlots):
  quit("FreeNetRadio requires separate host TX slots and MAC DMA records")
switch("define", "bl808WifiSplitTxSlots")
let useDefaultTxPools =
  not defined(WifiTxHostSlotCount) and not defined(WifiTxDmaRecordCount)
if not defined(WifiTxHostSlotCount):
  switch("define", "WifiTxHostSlotCount=16")
if not defined(WifiTxDmaRecordCount):
  switch("define", "WifiTxDmaRecordCount=16")
if useDefaultTxPools and not defined(WifiTxPacketBufferCount):
  # Bursty playback replays peaked at 16 live packets with the 16/16 TX pools.
  switch("define", "WifiTxPacketBufferCount=24")

# The DAC queue: 12288 frames (279 ms at 44.1 kHz) instead of upstream's 4096.
# On this chip the Wi-Fi stack is polled from the same scheduler as the audio
# task, and stretches of 50 to 100 ms in which the decoder does not get its
# turn are normal; with 93 ms queued those were audible drop-outs. The cost
# is that volume and equaliser changes are heard a quarter of a second later.
switch("define", "radioRingFrames=12288")

# The stream buffer: 64 KB instead of upstream's 10 KB. Playback still starts
# at upstream's level; the rest fills from the server's start-up burst and
# carries the radio through a few seconds without reception, which Wi-Fi has
# and upstream's wired Ethernet did not.
if defined(radioWeakLink):
  switch("define", "radioPipeBytes=196608")
else:
  switch("define", "radioPipeBytes=65536")

# Playback, TLS, and Wi-Fi peaked at 243,568 heap bytes in the Ox64 memory
# probe. Reserve over twice that amount in PSRAM for the radio; other app
# images retain the linker's 1 MiB default.
switch("passL", "-Wl,--defsym=__bl808_app_heap_bytes=524288")

# The stack. The linker profile guards 8 KB at the top of on-chip RAM, which
# a TLS handshake comes close to. Reserve 20 KB for the default TLS build
# and 12 KB for the software AES profile. Both use flash-resident AES tables.
# Without TLS the profile uses 8 KB. The linker checks the stack guard.
if not defined(radioNoTls):
  switch("passL", "-Wl,--defsym=__bl808_app_stack_bytes=" &
    (if defined(bl808MbedTlsSoftware) or defined(bl808MbedTlsAesSoftware): "12288"
     else: "20480"))

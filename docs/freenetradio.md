# FreeNetRadio on the Ox64

FreeNetRadio plays MP3, AAC-LC, HE-AAC, and AAC-ELD internet radio through an I2S DAC
and drives an SSD1322 OLED. M0 owns the radio application, Wi-Fi, audio output,
and display. An optional D0 worker decodes audio while M0 runs the radio tasks.

Use the [example guide](../examples/freenetradio/README.md) for the wiring
table, player controls, HTTP API, and preset storage. This page covers the
current harness workflow.

## Build and start playback

Install the [toolchain](getting_started.md) and the
[pinned Wi-Fi SDK inputs](bl808_vendor_blobs.md). Set `BL808_WIFI_SSID` and
`BL808_WIFI_PASSWORD` in your environment. The credentials are compiled into
the firmware. Keep the image and its build tree local.

```sh
.venv/bin/python tools/hw_validate.py --test freenetradio --build-only
```

The [manifest entry](../tools/hardware_validation.json) supplies the Wi-Fi
and linker defines. [freenetradio.nims](../examples/freenetradio/freenetradio.nims)
sets an eight-slot RX DMA ring and requires separate TX pools. The
defaults are 16 host slots, 16 MAC DMA records, and 32 packet buffers.

Set `UART_PORT` to the runtime serial device found by the
[hardware harness](hardware_validation_harness.md). On a JTAG-equipped
bench, flash and reboot through the temporary UART anchor:

```sh
.venv/bin/python tools/hw_validate.py --test freenetradio \
  --uart-anchor-flash --uart-anchor-reset-after-flash --no-jtag-reset \
  --uart "$UART_PORT"
```

With UART alone, use `--rom-flash` in place of the three anchor/reset switches
and follow the BOOT prompt. Watch for `Serving on http://` in the UART log, then
open the printed address or query `GET /radio`. That endpoint reports the
player state, buffer level, sample rate, bitrate, and underrun counter.
Wait for steady playback before starting a profiling or load window.

## Enable the D0 decoder

Use this option on a board where FreeNetRadio can dedicate D0 to decoding
MP3, AAC-LC, HE-AAC v1/v2, and AAC-ELD. Set up the toolchain, Wi-Fi SDK,
and Wi-Fi environment described in [Build and start playback](#build-and-start-playback).
From the repository root, build the worker and extract its raw D0 image.

```sh
mkdir -p build
nim c -d:bl808kernel -d:bl808d0 -d:radioD0AudioWorker \
  --out:build/freenetradio-d0.elf examples/freenetradio/d0_mp3_worker.nim
riscv64-unknown-elf-objcopy -O binary \
  build/freenetradio-d0.elf build/freenetradio-d0.bin
D0_AUDIO_IMAGE="$PWD/build/freenetradio-d0.bin"
```

Use the absolute worker path to build the combined M0 image.

```sh
make venv
.venv/bin/python tools/hw_validate.py --test freenetradio --build-only \
  --nim-define "radioD0AudioImage=$D0_AUDIO_IMAGE"
```

Run `.venv/bin/python tools/hw_validate.py --list` and set `UART_PORT` to
the runtime serial device. The harness uses the BL808 boot2 image from
`build/bl808-sdk-a05` or the headered image specified by `BL808_BOOT2`.
See the [hardware harness guide](hardware_validation_harness.md#flash-using-the-rom-and-uart)
for boot image overrides.

On a JTAG-equipped bench, flash and reboot the combined image with the same
define. Add `--dry-run` to check the selected transport and build inputs
before flashing.

```sh
.venv/bin/python tools/hw_validate.py --test freenetradio \
  --uart-anchor-flash --uart-anchor-reset-after-flash --no-jtag-reset \
  --uart "$UART_PORT" --nim-define "radioD0AudioImage=$D0_AUDIO_IMAGE"
```

With UART alone, use the ROM loader. At the prompt, remove board power,
hold BOOT while restoring power, release BOOT, and continue at the terminal.

```sh
.venv/bin/python tools/hw_validate.py --test freenetradio \
  --rom-flash --uart "$UART_PORT" --nim-define "radioD0AudioImage=$D0_AUDIO_IMAGE"
```

The harness flashes the combined image. On each boot, M0 copies the worker
into D0 RAM and starts D0. Watch the UART log for `Serving on http://`, then
use the web interface to start a station and check steady playback.

For the MP3-only worker, omit `-d:radioD0AudioWorker` when compiling it and
use `radioD0Mp3Image` in the M0 build and flash commands. M0 resumes local
decoding if the worker stops responding. D0 can use fused
floating-point operations and round differently from M0. Compare builds with
the same stream and volume. The radio profiler's decode region measures
M0 work, including the cost of interacting with the worker. Use the [D0 profiling
path](profiling.md#d0-retire-monitor) for D0-side measurements when the target
build supports that observer.

## Diagnose playback and display

- Add `--nim-define radioDiag=1` for `/stats`, display diagnostics, and
  board self-tests. Use a release build with just
  `--nim-define radioProfiler=1` for comparable CPU and audio captures.
- For underruns, record the counter delta, buffer minimum, and stream bitrate
  during the same capture window.
- For a dark OLED, check the panel's SPI wiring and the pin functions before
  trying the alternate pad documented in the
  [wiring table](../examples/freenetradio/README.md#wiring).

Use [Profiling](profiling.md#freenetradio-counters-and-timeline) for the
capture command and interpretation, and [Wi-Fi](wifi.md#measure-packet-loss)
for reply and MAC retry comparisons.

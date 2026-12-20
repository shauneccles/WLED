# Adalight serial loss tests (wled/WLED#6089)

This branch is for testing only and is not meant to be merged. It holds the proposed change (block reads in `handleSerial()`, plus the opt-in `WLED_SERIAL_RX_BUFFER_SIZE`) and three ways to test it, together with the old byte-by-byte parser for comparison (`-D WLED_T6089_STOCK`).

| Env | What it is |
|---|---|
| `esp32dev_6089` / `esp32dev_6089_stock` | Classic ESP32 with the on-device loopback test (test 1), new or old parser |
| `esp32s3dev_8MB_opi_6089` / `_stock` | ESP32-S3 with USB CDC on boot, new or old parser, for the host test (test 2) |
| `esp32s3_6089_wokwi` / `_stock` | The same for the Wokwi simulator: 256 LEDs, joins Wokwi's open Wi-Fi (test 3) |

Add `-D WLED_SERIAL_RX_BUFFER_SIZE=2048` (for example) to any of them to try a larger RX buffer.

## 1. On-device loopback (any board whose `Serial` is a hardware UART)

This test needs no USB-serial adapter and no PC timing. The harness turns on UART0's internal loopback, so TX feeds RX inside the chip. A task on core 0 then writes Adalight frames at full line rate with `uart_write_bytes()`, while the normal `handleSerial()` parses them on the loop task. Each frame's data byte k is `((k + salt) % 255) + 1`. After every frame the harness reads `strip.getPixelColor()` back and reports any lost bytes and where they were lost.

Use Wi-Fi for control, because the serial port is taken over while a run is in progress.

```
curl 'http://WLED-IP/t6089?run=1&baud=921600&rxbuf=256&ns=128,192,256&reps=4&label=a'
sleep 20; curl 'http://WLED-IP/t6089'          # results as JSON; "running":false when done
curl 'http://WLED-IP/t6089?restore=1'          # back to 115200, loopback off (or reboot)
```

Parameters:

- `baud` and `rxbuf`: the line rate and the RX buffer size (via `Serial.end()/setRxBufferSize()/begin()`).
- `ns`: the frame sizes in LEDs, up to the configured LED count.
- `reps`: the number of frames per size.
- `piece` and `pace`: write the frame in pieces of `piece` bytes, `pace` µs apart.
- `stream=K&fps=F&n=N`: K frames of N LEDs at F fps.
- `raw=<hex>&pre=&post=`: arbitrary bytes, e.g. a frame followed by a serial JSON command, to check frame boundaries.

Each trial in the results reports:

- `complete` and `lost`/`first`: whether the frame arrived whole, otherwise how many bytes were lost and the first wrong byte.
- `fifoOvf` and `bufFull`: UART error counts.
- `maxCallUs`: the longest single `handleSerial()` call.
- `maxGapOutUs`: the longest time the loop spent outside `handleSerial()`.
- `gapHist`: those gaps bucketed at 0.5/1/2/5/10/20 ms.

## 2. Host test over a real serial link (USB CDC boards such as the ESP32-S3)

```
pip install pyserial
python adalight_host_test.py /dev/ttyACM0 --leds 256 --cdc          # USB CDC: no baud switching
python adalight_host_test.py COM5 --leds 256 --baud 921600          # USB-serial chip: switches WLED to 921600
```

Set the LED count in WLED first; the script reads every LED back with `l`. It runs single frames, two frames back to back, and a 30-frame stream (`--fps`, default 60), each frame sent in one write at full speed. `--tests` picks which of them run. `--pace 64:2` sends the frames in 64-byte pieces 2 ms apart, to separate parser errors from overruns. `--time-scale 5` stretches every wait for slow links or a simulator.

The output reads like this:

- `4/4 intact`: every frame arrived exactly.
- `lost 17@194`: that frame was 17 bytes short, starting at data byte 194.
- `corrupt@0`: the parser lost sync, and a later frame's bytes were taken in.

## 3. Wokwi simulation of an ESP32-S3 with USB CDC

Wokwi emulates the S3's USB Serial/JTAG port, which is WLED's `HWCDC` `Serial` on the S3 envs. You need [wokwi-cli](https://github.com/wokwi/wokwi-cli) and a token from https://wokwi.com/dashboard/ci. On the free plan a simulation stops after 5 minutes.

```
pio run -e esp32s3_6089_wokwi
cd docs/testing/adalight-6089/wokwi && ./make_flash.sh esp32s3_6089_wokwi     # needs esptool
WOKWI_CLI_TOKEN=... wokwi-cli . --timeout 300000 &                             # serial on rfc2217://localhost:4000
sleep 30; python ../adalight_host_test.py rfc2217://localhost:4000 --leds 256 --cdc --time-scale 5 --fps 20
```

The simulator ran at about 0.28× real time here (WLED uptime against the wall clock), so `--fps 20` is roughly 70 fps of simulated time. Add `-D WLED_SERIAL_RX_BUFFER_SIZE=4096` to the env to try a larger `HWCDC` queue. Wokwi doesn't document how fast its USB hands bytes to the chip, so treat a Wokwi result as a functional check of the parser and the RX queue, not as a measurement of real-world loss.

## Results so far (2026-12-19)

Wokwi ESP32-S3 with USB CDC, 256 LEDs, `--time-scale 5 --fps 20`. Frames intact out of those sent:

| `HWCDC` RX queue | parser | single frames | 2 back to back | 30-frame stream |
|---|---|---|---|---|
| 256 B (default) | stock | 0/6 | 0/3 | 0/3 |
| 256 B (default) | block reads | 2/6 | 0/3 | 0/3 |
| 1 KB | stock / block reads | 6/6 / 6/6 | 3/3 / 3/3 | 0/3 / 0/3 |
| 2 KB | stock / block reads | 6/6 / 6/6 | 3/3 / 3/3 | 0/9 / 0/9 |
| 4 KB | stock | 6/6 | 3/3 | 0/9 |
| 4 KB | block reads | 6/6 | 3/3 | 9/9 |

The stream counts include trials whose readback failed after the parser lost sync. Each time it lost sync, WLED printed `Baud is now …` (90–280 times per run): it had read pixel bytes as baud-rate commands. The 4 KB + block reads runs printed it 0 times.

Classic ESP32 on WLED 16.0.1 (on-device loopback, 16 frames per cell, default 256 B RX buffer):

| | stock | block reads |
|---|---|---|
| 921600 | 8/16 | 16/16 |
| 1.5M | 4/16 | 15/16 |
| 921600 + /json/info polling | 9/16 | 16/16 |
| 1.5M + /json/info polling | 8/16 | 10/16 |
| longest single `handleSerial()` call | 150–205 ms | 1.0–1.5 ms (one 75 ms at 1.5M under HTTP) |

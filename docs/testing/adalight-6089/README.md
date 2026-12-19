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

Set the LED count in WLED first; the script reads every LED back with `l`. It runs single frames, two frames back to back, and a 60 fps stream, each sent in one write at full speed. `--pace 64:2` sends the frames in 64-byte pieces 2 ms apart, to separate parser errors from overruns. `--time-scale 5` stretches every wait for slow links or a simulator.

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
sleep 30; python ../adalight_host_test.py rfc2217://localhost:4000 --leds 256 --cdc --time-scale 5
```

The simulator runs at about a third of real time, and its USB delivers bytes faster than a real bus. Treat a Wokwi result as a functional check of the parser and the RX queue, not as a measurement of real-world loss.

#!/bin/sh
# Merge a PlatformIO ESP32-S3 build into one 8 MB flash image for Wokwi. Usage: ./make_flash.sh <env>
set -e
ENV=${1:-esp32s3_6089_wokwi}
B=../../../../.pio/build/$ENV
BOOT_APP0=$(find ~/.platformio/packages -path '*tools/partitions/boot_app0.bin' | head -1)
esptool --chip esp32s3 merge-bin -o flash.bin --flash-mode dio --flash-size 8MB \
  0x0 $B/bootloader.bin 0x8000 $B/partitions.bin 0xe000 "$BOOT_APP0" 0x10000 $B/firmware.bin
cp $B/firmware.elf .

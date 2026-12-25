#!/bin/sh
set -eu
exec qemu-system-arm -M vexpress-a9 -cpu cortex-a9 -m 1G -smp 1 \
    -kernel out/u-boot -drive if=sd,format=raw,file="${SD_IMAGE:-out/sd.img}" \
    -nographic -nic user,restrict=on -audio none -no-reboot

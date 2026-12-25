#!/bin/sh
set -eu

make defconfig
# The root filesystems do not need an ARM dynamic linker or shared libraries.
sed -i 's/^# CONFIG_STATIC is not set$/CONFIG_STATIC=y/;s/^CONFIG_TC=y$/# CONFIG_TC is not set/' .config
make oldconfig </dev/null
make -j"$JOBS"
make CONFIG_PREFIX="$PWD/_install" install

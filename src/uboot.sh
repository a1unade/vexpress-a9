#!/bin/sh
set -eu

make vexpress_ca9x4_defconfig
# Stop the sequence on the first failure. Keep ${filesize} for the U-Boot shell.
cmd=$(awk 'NF {printf "%s%s", sep, $0; sep=" && "}' "$1")
sed -i '/^CONFIG_BOOTCOMMAND=/d' .config
printf 'CONFIG_BOOTCOMMAND="%s"\n' "$cmd" >> .config
scripts/config --disable ENV_IS_IN_FLASH \
    --enable ENV_IS_NOWHERE --disable TOOLS_MKEFICAPSULE
make olddefconfig
grep '^CONFIG_BOOTCOMMAND=' .config
make -j"$JOBS"

#!/bin/sh
set -eu

make vexpress_defconfig
# Keep the console, the SD controller and ext4 built into the kernel.
scripts/config --enable BLK_DEV_INITRD --enable RD_GZIP --enable DEVTMPFS \
    --enable MMC --enable MMC_BLOCK --enable MMC_ARMMMCI --enable EXT4_FS \
    --enable SERIAL_AMBA_PL011_CONSOLE --enable IKCONFIG_PROC \
    --disable DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT --enable DEBUG_INFO_NONE \
    --disable DRM --disable FB --disable SOUND --disable USB_SUPPORT \
    --disable NET --disable MTD --disable SCSI --disable ATA --disable MODULES
make olddefconfig
for option in ARCH_VEXPRESS BLK_DEV_INITRD RD_GZIP DEVTMPFS MMC MMC_BLOCK \
              MMC_ARMMMCI EXT4_FS SERIAL_AMBA_PL011_CONSOLE IKCONFIG_PROC; do
    grep -x "CONFIG_${option}=y" .config
done
make -j"$JOBS" zImage arm/vexpress-v2p-ca9.dtb

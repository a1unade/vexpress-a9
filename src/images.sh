#!/bin/sh
set -eu

export SRC="$PWD/src"
export BUSYBOX="$PWD/build/busybox/_install/bin/busybox"
out="$PWD/out"
root="$PWD/build/rootfs"
mkdir -p "$out"
install -m 644 build/uboot/u-boot "$out/u-boot"
install -m 644 build/linux/arch/arm/boot/zImage "$out/"
install -m 644 build/linux/arch/arm/boot/dts/arm/vexpress-v2p-ca9.dtb "$out/"

# The board DTS describes four CPUs. QEMU here exposes only CPU 0.
dtb="$out/vexpress-v2p-ca9.dtb"
fdtput -r "$dtb" /cpus/cpu@1 /cpus/cpu@2 /cpus/cpu@3
fdtput -t x "$dtb" /pmu interrupt-affinity "$(fdtget -t x "$dtb" /cpus/cpu@0 phandle)"
fdtput -t x "$dtb" /pmu interrupts 0 3c 4

build/linux/usr/gen_init_cpio "$SRC/initramfs/files" > build/initramfs.cpio
gzip -n -c build/initramfs.cpio > "$out/initramfs.cpio.gz"

rm -rf "$root"
mkdir -p "$root"
cp -a build/busybox/_install/. "$root/"
rm -f "$root/linuxrc"
cp -a "$SRC/rootfs/." "$root/"
chmod 755 "$root/etc/init.d/rcS"
for dir in boot dev proc sys root tmp; do mkdir -p "$root/$dir"; done
chmod 1777 "$root/tmp"
cp "$out/zImage" "$out/vexpress-v2p-ca9.dtb" "$out/initramfs.cpio.gz" "$root/boot/"

# A whole-card filesystem, no partitions and no loop mounts.
rm -f "$out/sd.img"
truncate -s 128M "$out/sd.img"
mkfs.ext4 -q -F -L rootfs -O ^64bit,^metadata_csum,^metadata_csum_seed,^orphan_file \
    -d "$root" "$out/sd.img"
ls -lh "$out"

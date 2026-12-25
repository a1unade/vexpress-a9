#!/bin/sh
set -eu

fetch() {
    dest=$1
    digest=$2
    shift 2
    archive="build/${1##*/}"
    for url do
        if curl -fL --retry 3 --connect-timeout 20 --max-time 900 "$url" -o "$archive" &&
           printf '%s  %s\n' "$digest" "$archive" | sha256sum -c -; then
            mkdir -p "build/$dest"
            tar -xf "$archive" --strip-components=1 -C "build/$dest"
            rm "$archive"
            return
        fi
    done
    echo "Download or checksum failed: $dest" >&2
    exit 1
}

mkdir -p build
fetch linux 8113b22d40f3b971283e134e5c666b3ad7f3874d9c1e9bbc0356ca3ff6cfc65e \
    https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.11.tar.xz
fetch uboot b28daf4ac17e43156363078bf510297584137f6df50fced9b12df34f61a92fb0 \
    https://sources.buildroot.net/uboot/u-boot-2024.10.tar.bz2 \
    https://ftp.denx.de/pub/u-boot/u-boot-2024.10.tar.bz2
fetch busybox b8cc24c9574d809e7279c3be349795c5d5ceb6fdf19ca709f80cde50e47de314 \
    https://busybox.net/downloads/busybox-1.36.1.tar.bz2 \
    https://sources.buildroot.net/busybox/busybox-1.36.1.tar.bz2

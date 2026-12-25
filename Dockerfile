FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    git ca-certificates curl xz-utils bzip2 gzip cpio file \
    build-essential gcc-arm-linux-gnueabihf libc6-dev-armhf-cross \
    bc bison flex pkg-config libssl-dev python3 python3-setuptools \
    python3-pyelftools device-tree-compiler e2fsprogs qemu-system-arm \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /lab
ENV ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
COPY src/fetch.sh src/
RUN sh src/fetch.sh
ARG JOBS=4
COPY src/kernel.sh src/
RUN cd build/linux && sh ../../src/kernel.sh
COPY src/busybox.sh src/
RUN cd build/busybox && sh ../../src/busybox.sh
COPY src/boot.cmd src/uboot.sh src/
RUN cd build/uboot && sh ../../src/uboot.sh ../../src/boot.cmd
COPY src/ src/
RUN sh src/images.sh
CMD ["sh", "src/run.sh"]

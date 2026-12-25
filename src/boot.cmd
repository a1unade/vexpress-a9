setenv bootargs console=ttyAMA0,38400 rdinit=/init root=/dev/mmcblk0 rw
mmc dev 0
ext4load mmc 0:0 0x62000000 /boot/zImage
ext4load mmc 0:0 0x64000000 /boot/vexpress-v2p-ca9.dtb
ext4load mmc 0:0 0x65000000 /boot/initramfs.cpio.gz
bootz 0x62000000 0x65000000:${filesize} 0x64000000

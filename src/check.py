"""Boot the same disposable SD card twice and verify persistence over UART."""
import os
from pathlib import Path
import select
import shutil
import subprocess
import sys
import tempfile
import time

STAGES = (
    "U-Boot 2024.10",
    "Starting kernel ...",
    "Linux version 7.3.11",
    "Machine model: V2P-CA9",
    "Unpacking initramfs",
    "Run /init as init process",
    "[initramfs] /init started, PID=1",
    "/dev/mmcblk0 /newroot ext4 rw",
    "[initramfs] switch_root /newroot /sbin/init",
    "[rootfs] /etc/init.d/rcS started by PID 1",
    "/dev/mmcblk0 / ext4 rw",
    "vexpress-a9:/root # ",
)


def boot(image, command, expected):
    env = dict(os.environ, SD_IMAGE=str(image))
    with subprocess.Popen(
        ["sh", "src/run.sh"], env=env, stdin=subprocess.PIPE,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
    ) as vm:
        deadline = time.monotonic() + 120
        pending = b""

        def expect(text):
            nonlocal pending
            marker = text.encode()
            while marker not in pending:
                remaining = deadline - time.monotonic()
                if remaining <= 0 or not select.select([vm.stdout], [], [], remaining)[0]:
                    raise TimeoutError(f"Waiting for {text!r}")
                chunk = os.read(vm.stdout.fileno(), 4096)
                if not chunk:
                    raise RuntimeError(f"QEMU exited before {text!r}")
                sys.stdout.buffer.write(chunk)
                sys.stdout.buffer.flush()
                pending += chunk.replace(b"\r", b"")

            pending = pending.split(marker, 1)[1]

        try:
            for stage in STAGES:
                expect(stage)
            vm.stdin.write(command.encode() + b"\r")
            vm.stdin.flush()
            expect("\n" + expected + "\n")
            expect(STAGES[-1])
            vm.stdin.write(b"reboot\r")
            vm.stdin.flush()
            expect("reboot: Restarting system")
            if vm.wait(timeout=15):
                raise RuntimeError("QEMU exited with an error")
        finally:
            if vm.poll() is None:
                vm.kill()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        card = Path(tmp) / "sd.img"
        shutil.copyfile("out/sd.img", card)
        boot(card, "uname -m > /root/arch && sync && cat /root/arch", "armv7l")
        boot(card, "cat /root/arch", "armv7l")
    print("PASS: U-Boot -> Linux -> initramfs -> ext4, data survived reboot")

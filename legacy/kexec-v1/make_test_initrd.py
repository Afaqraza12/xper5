#!/usr/bin/env python3
"""
make_test_initrd.py - Generate a minimal, standalone CPIO ramdisk with BusyBox
Owned by root (UID 0, GID 0) and gzipped.
"""
import io
import os
import struct
import gzip
import sys

def cpio_entry(filename, data, mode, is_symlink=False, symlink_target=""):
    """
    Format entry according to CPIO newc format.
    """
    # newc header format
    # magic (6), ino (8), mode (8), uid (8), gid (8), nlink (8), mtime (8),
    # filesize (8), devmajor (8), devminor (8), rdevmajor (8), rdevminor (8),
    # namesize (8), check (8)
    name_bytes = filename.encode('ascii') + b'\x00'
    namesize = len(name_bytes)
    
    if is_symlink:
        file_bytes = symlink_target.encode('ascii')
        filesize = len(file_bytes)
    elif data:
        file_bytes = data
        filesize = len(file_bytes)
    else:
        file_bytes = b''
        filesize = 0

    header = struct.pack(
        "6s8s8s8s8s8s8s8s8s8s8s8s8s8s",
        b"070701",
        b"00000000", # ino
        f"{mode:08x}".encode('ascii'),
        b"00000000", # uid 0
        b"00000000", # gid 0
        b"00000001", # nlink
        b"00000000", # mtime
        f"{filesize:08x}".encode('ascii'),
        b"00000000", # devmajor
        b"00000000", # devminor
        b"00000000", # rdevmajor
        b"00000000", # rdevminor
        f"{namesize:08x}".encode('ascii'),
        b"00000000", # check
    )
    
    # Pad name to 4-byte boundary
    pad_name_len = (4 - (len(header) + namesize) % 4) % 4
    pad_name = b'\x00' * pad_name_len
    
    # Pad data to 4-byte boundary
    pad_data_len = (4 - filesize % 4) % 4
    pad_data = b'\x00' * pad_data_len
    
    return header + name_bytes + pad_name + file_bytes + pad_data

def build_initrd(busybox_path, output_path):
    with open(busybox_path, 'rb') as f:
        bb_data = f.read()

    init_script = (
        b"#!/bin/sh\n"
        b"# Minimal Standalone Test Init for Xperia 5 III Custom Kernel\n"
        b"/bin/busybox mount -t proc proc /proc 2>/dev/null || true\n"
        b"/bin/busybox mount -t sysfs sysfs /sys 2>/dev/null || true\n"
        b"/bin/busybox mount -t devtmpfs devtmpfs /dev 2>/dev/null || true\n"
        b"\n"
        b"/bin/busybox echo '==================================================' > /dev/kmsg 2>/dev/null || true\n"
        b"/bin/busybox echo '>>> SUCCESS: KEXEC CUSTOM KERNEL 5.4 IS ALIVE! <<<' > /dev/kmsg 2>/dev/null || true\n"
        b"/bin/busybox echo '>>> EXECUTING USERSPACE MINIMAL INITRD STAGE 1 <<<' > /dev/kmsg 2>/dev/null || true\n"
        b"/bin/busybox echo '==================================================' > /dev/kmsg 2>/dev/null || true\n"
        b"\n"
        b"# 1. Vibrate phone for 1000ms as tactile confirmation\n"
        b"/bin/busybox echo 1000 > /sys/class/leds/vibrator/duration 2>/dev/null || true\n"
        b"/bin/busybox echo 1 > /sys/class/leds/vibrator/activate 2>/dev/null || true\n"
        b"\n"
        b"# 2. Turn on all LEDs (green, red, blue)\n"
        b"for l in /sys/class/leds/*/brightness; do\n"
        b"    /bin/busybox echo 255 > \"$l\" 2>/dev/null || true\n"
        b"done\n"
        b"\n"
        b"# 3. Keep CPU alive - continuous LED pulse\n"
        b"while true; do\n"
        b"    /bin/busybox echo 255 > /sys/class/leds/green/brightness 2>/dev/null || true\n"
        b"    /bin/busybox echo 255 > /sys/class/leds/red/brightness 2>/dev/null || true\n"
        b"    /bin/busybox sleep 1\n"
        b"    /bin/busybox echo 0 > /sys/class/leds/green/brightness 2>/dev/null || true\n"
        b"    /bin/busybox echo 0 > /sys/class/leds/red/brightness 2>/dev/null || true\n"
        b"    /bin/busybox sleep 1\n"
        b"done\n"
    )

    buf = bytearray()
    
    # Directories (mode 040755)
    for d in ["bin", "dev", "proc", "sys", "etc", "mnt"]:
        buf += cpio_entry(d, None, 0o040755)

    # Binaries (mode 0100755)
    buf += cpio_entry("bin/busybox", bb_data, 0o100755)
    buf += cpio_entry("init", init_script, 0o100755)

    # Symlinks (mode 0120777)
    for tool in ["sh", "echo", "mount", "sleep", "cat", "ls", "sync", "dmesg"]:
        buf += cpio_entry(f"bin/{tool}", None, 0o120777, is_symlink=True, symlink_target="/bin/busybox")

    # Trailer
    trailer_header = struct.pack(
        "6s8s8s8s8s8s8s8s8s8s8s8s8s8s",
        b"070701",
        b"00000000",
        b"00000000",
        b"00000000",
        b"00000000",
        b"00000001",
        b"00000000",
        b"00000000",
        b"00000000",
        b"00000000",
        b"00000000",
        b"00000000",
        f"{len('TRAILER!!!') + 1:08x}".encode('ascii'),
        b"00000000"
    )
    name_bytes = b"TRAILER!!!\x00"
    pad_name_len = (4 - (len(trailer_header) + len(name_bytes)) % 4) % 4
    buf += trailer_header + name_bytes + (b'\x00' * pad_name_len)
    
    # Pad total archive to 512 bytes
    pad_total = (512 - len(buf) % 512) % 512
    buf += b'\x00' * pad_total

    # Gzip compress
    with gzip.open(output_path, 'wb') as gz:
        gz.write(buf)

    print(f"[+] Successfully built {output_path} ({len(buf)} raw bytes -> {os.path.getsize(output_path)} compressed bytes)")

if __name__ == '__main__':
    bb = sys.argv[1] if len(sys.argv) > 1 else "./busybox_arm64"
    out = sys.argv[2] if len(sys.argv) > 2 else "./test_initrd.img"
    build_initrd(bb, out)

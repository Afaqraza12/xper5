#!/usr/bin/env bash
# kexec/launcher/build_busybox.sh - Build static ARM64 busybox into prebuilt/kexec/busybox
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
PREBUILT="$REPO/prebuilt/kexec"
VER="${BUSYBOX_VER:-1.36.1}"
URL="https://busybox.net/downloads/busybox-${VER}.tar.bz2"
WORK="$(mktemp -d /tmp/busybox_bld.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

for tool in aarch64-linux-gnu-gcc aarch64-linux-gnu-strip make curl tar bzip2; do
    command -v "$tool" >/dev/null 2>&1 || { echo "[-] Missing tool: $tool" >&2; exit 1; }
done

mkdir -p "$PREBUILT"
echo "[*] Downloading busybox-${VER}..."
curl -fL --retry 3 -o "$WORK/busybox.tar.bz2" "$URL"
tar -xjf "$WORK/busybox.tar.bz2" -C "$WORK"

cd "$WORK/busybox-${VER}"
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- defconfig
sed -i 's/# CONFIG_STATIC is not set/CONFIG_STATIC=y/' .config
# Disable tc (linux/pkt_cls.h CBQ removed in Linux 6.8+ host headers) and SHA1/256 HW accel
sed -i 's/CONFIG_TC=y/# CONFIG_TC is not set/' .config
sed -i 's/CONFIG_SHA1_HWACCEL=y/# CONFIG_SHA1_HWACCEL is not set/' .config
sed -i 's/CONFIG_SHA256_HWACCEL=y/# CONFIG_SHA256_HWACCEL is not set/' .config
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- oldconfig </dev/null >/dev/null || true
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- -j"$(nproc)" busybox
aarch64-linux-gnu-strip busybox
cp -f busybox "$PREBUILT/busybox"
chmod 755 "$PREBUILT/busybox"
ls -lh "$PREBUILT/busybox"
file "$PREBUILT/busybox"

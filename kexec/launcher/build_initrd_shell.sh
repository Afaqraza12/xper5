#!/usr/bin/env bash
# build_initrd_shell.sh - Pack minimal BusyBox USB-serial initrd into prebuilt/kexec/initrd_shell.img
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
PREBUILT="$REPO/prebuilt/kexec"
OUT="$PREBUILT/initrd_shell.img"
WORK="$(mktemp -d /tmp/initrd_shell.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

if [ ! -f "$PREBUILT/busybox" ]; then
    bash "$SCRIPT_DIR/build_busybox.sh"
fi

mkdir -p "$WORK/bin" "$WORK/dev" "$WORK/etc" "$WORK/mnt" "$WORK/proc" "$WORK/sys"
cp "$PREBUILT/busybox" "$WORK/bin/busybox"
chmod 755 "$WORK/bin/busybox"
for cmd in sh cat dmesg echo ls mount sleep sync; do
    ln -sf /bin/busybox "$WORK/bin/$cmd"
done
tr -d '\r' < "$SCRIPT_DIR/initrd/init_shell.sh" > "$WORK/init"
chmod 755 "$WORK/init"

(cd "$WORK" && find . | cpio -o -H newc 2>/dev/null | gzip -9 > "$OUT")
ls -lh "$OUT"

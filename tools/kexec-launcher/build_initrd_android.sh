#!/bin/bash
set -e
DIR=/mnt/d/xperia/xper5/tools/kexec-launcher
OUT=/mnt/d/xperia/kexec-bundle/staging_live/initrd_android.img

aarch64-linux-gnu-gcc -O2 -static -Wall -Wextra -o "$DIR/nbd_client" "$DIR/nbd_client.c"
aarch64-linux-gnu-gcc -O2 -static -Wall -Wextra -o "$DIR/dm_setup" "$DIR/dm_setup.c"
aarch64-linux-gnu-gcc -O2 -static -Wall -Wextra -o "$DIR/f2fs_pin_check" "$DIR/f2fs_pin_check.c"
tr -d '\r' < "$DIR/boot_kexec.sh" > /tmp/boot_kexec_lf.sh && cp /tmp/boot_kexec_lf.sh "$DIR/boot_kexec.sh"

rm -rf /tmp/initrd_and
mkdir -p /tmp/initrd_and/bin /tmp/initrd_and/etc \
         /tmp/initrd_and/proc /tmp/initrd_and/sys /tmp/initrd_and/dev \
         /tmp/initrd_and/tmp /tmp/initrd_and/mnt /tmp/initrd_and/newroot \
         /tmp/initrd_and/sbin /tmp/initrd_and/usr/bin /tmp/initrd_and/usr/sbin

# Extract proven static ARM64 busybox from initrd_shell.img
mkdir -p /tmp/bb_ext
(cd /tmp/bb_ext && gzip -dc /mnt/d/xperia/kexec-bundle/staging_live/initrd_shell.img | cpio -id bin/busybox 2>/dev/null)
cp /tmp/bb_ext/bin/busybox /tmp/initrd_and/bin/busybox
cp /tmp/bb_ext/bin/busybox /mnt/d/xperia/kexec-bundle/staging_live/busybox_arm64
ln -sf busybox /tmp/initrd_and/bin/sh
cp "$DIR/nbd_client" /tmp/initrd_and/bin/nbd_client
cp "$DIR/dm_setup"   /tmp/initrd_and/bin/dm_setup
cp "$DIR/dm_linear"  /tmp/initrd_and/bin/dm_linear
tr -d '\r' < "$DIR/fstab.nbd"       > /tmp/initrd_and/etc/fstab.nbd
tr -d '\r' < "$DIR/fstab.ufs"       > /tmp/initrd_and/etc/fstab.ufs
tr -d '\r' < "$DIR/init_android.sh" > /tmp/initrd_and/init
chmod 755 /tmp/initrd_and/init /tmp/initrd_and/bin/busybox /tmp/initrd_and/bin/nbd_client /tmp/initrd_and/bin/dm_setup /tmp/initrd_and/bin/dm_linear

(cd /tmp/initrd_and && find . | cpio -o -H newc 2>/dev/null | gzip -9 > "$OUT")
ls -lh "$OUT"

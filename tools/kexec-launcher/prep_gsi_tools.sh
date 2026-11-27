#!/bin/bash
set -e
DIR=/mnt/d/xperia/xper5/tools/kexec-launcher
GSIDIR=/mnt/d/xperia/gsi
mkdir -p "$GSIDIR"

# 1. Compile static ARM64 nbd_client and dm_linear
aarch64-linux-gnu-gcc -static -Os -Wall "$DIR/nbd_client.c" -o "$DIR/nbd_client"
aarch64-linux-gnu-strip "$DIR/nbd_client"
aarch64-linux-gnu-gcc -static -Os -Wall "$DIR/dm_linear.c" -o "$DIR/dm_linear"
aarch64-linux-gnu-strip "$DIR/dm_linear"
ls -lh "$DIR/nbd_client" "$DIR/dm_linear"

# 2. Create isolated virtual ext4 disk images on PC (zero phone flash writes!)
if [ ! -f "$GSIDIR/userdata.img" ]; then
    truncate -s 6G "$GSIDIR/userdata.img"
    mkfs.ext4 -F -L userdata -O ^metadata_csum "$GSIDIR/userdata.img"
fi
if [ ! -f "$GSIDIR/metadata.img" ]; then
    truncate -s 16M "$GSIDIR/metadata.img"
    mkfs.ext4 -F -L metadata -O ^metadata_csum "$GSIDIR/metadata.img"
fi
if [ ! -f "$GSIDIR/persist.img" ] && [ -f /mnt/d/xperia/backups/persist.img ]; then
    cp /mnt/d/xperia/backups/persist.img "$GSIDIR/persist.img"
fi
ls -lh "$GSIDIR"

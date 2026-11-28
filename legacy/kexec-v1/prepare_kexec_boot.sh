#!/bin/sh
# prepare_kexec_boot.sh - Automated stage and verify script for Xperia 5 III kexec
set -e

DIR="/data/kexec"

echo "=== [1/5] Verifying staged components ==="
for f in Image live_pdx214.dtb initrd.img kexec redir.so; do
    if [ ! -f "$DIR/$f" ]; then
        echo "[-] ERROR: Missing $DIR/$f"
        exit 1
    fi
    echo "[+] Found $DIR/$f ($(ls -lh "$DIR/$f" | awk '{print $5}'))"
done

echo "=== [2/5] Inserting Kexec Kernel Modules ==="
if [ -f "$DIR/kexec_mod_arm64.ko" ]; then
    insmod "$DIR/kexec_mod_arm64.ko" || true
fi
if [ -f "$DIR/kexec_mod.ko" ]; then
    insmod "$DIR/kexec_mod.ko" || true
fi

if [ ! -c /dev/kexec ]; then
    echo "[-] Warning: /dev/kexec device node not found automatically, checking major..."
    if grep -q "kexec" /proc/devices; then
        MAJ=$(awk '$2=="kexec"{print $1}' /proc/devices)
        echo "[+] Found major $MAJ, creating /dev/kexec"
        mknod /dev/kexec c $MAJ 0
        chmod 666 /dev/kexec
    fi
fi

if [ -c /dev/kexec ]; then
    echo "[+] /dev/kexec is READY!"
else
    echo "[-] /dev/kexec still not accessible!"
    exit 1
fi

echo "=== [3/5] Staging Kernel into RAM via kexec -l ==="
# Strip AVB enforcement flags and set orange/unlocked/disabled + ramoops console
RAW_CMDLINE="$(cat /proc/cmdline)"
CMDLINE="$(echo "$RAW_CMDLINE" | sed \
    -e 's/androidboot.veritymode=enforcing/androidboot.veritymode=disabled/g' \
    -e 's/androidboot.vbmeta.invalidate_on_error=yes/androidboot.vbmeta.invalidate_on_error=no/g' \
    -e 's/androidboot.vbmeta.device_state=locked/androidboot.vbmeta.device_state=unlocked/g' \
    -e 's/androidboot.verifiedbootstate=green/androidboot.verifiedbootstate=orange/g') console=pstore-1 ramoops.mem_address=0xffc00000 ramoops.mem_size=0x100000 ramoops.console_size=0x40000"

echo "[+] Filtered Cmdline: $CMDLINE"

LD_PRELOAD="$DIR/redir.so" "$DIR/kexec" -l -i "$DIR/Image" \
    --initrd="$DIR/initrd.img" \
    --dtb="$DIR/live_pdx214.dtb" \
    --command-line="$CMDLINE"

LOADED=$(cat /sys/kernel/kexec_loaded 2>/dev/null || echo "0")
echo "[+] /sys/kernel/kexec_loaded: $LOADED"

if [ "$LOADED" = "1" ]; then
    echo "=========================================================="
    echo "🎉 KEXEC KERNEL IS LOADED IN MEMORY AND READY FOR EXECUTION!"
    echo "To perform live in-memory handover, run:"
    echo "  LD_PRELOAD=/data/kexec/redir.so /data/kexec/kexec -e"
    echo "=========================================================="
else
    echo "[-] Kernel staging failed."
    exit 1
fi

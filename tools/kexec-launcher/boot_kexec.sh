#!/system/bin/sh
# Standalone on-device kexec launcher for Sony Xperia 5 III (SOG05 / pdx214)
# 100% volatile RAM operation - zero writes to /dev/block/*
#
# Usage:
#   su -c "/data/kexec/boot_kexec.sh"                 # Safe default: stage in RAM only
#   su -c "/data/kexec/boot_kexec.sh --boot"          # Stage + execute kexec -e (stay-alive)
#   su -c "/data/kexec/boot_kexec.sh --diag --boot"   # 22s auto-warm-reset ramoops capture
#   su -c "/data/kexec/boot_kexec.sh --kernel /data/kexec/Image.xperia --initrd /data/kexec/initrd_shell.img --boot"

set -e

KDIR="/data/kexec"
KERNEL="$KDIR/Image.xperia"
INITRD="$KDIR/initrd_shell.img"
STOCK_DTB="$KDIR/live_pdx214.dtb"
PATCHED_DTB="$KDIR/live_pdx214_kexec.dtb"
EXTRA_CMD="console=pstore-1 panic=0 nokaslr ignore_loglevel printk.devkmsg=on"
DO_BOOT=0
DIAG_MODE=0
DISABLE_QMP=0
FORCE_BAT=0
ANDROID_MODE=0

while [ $# -gt 0 ]; do
    case "$1" in
        --boot)        DO_BOOT=1 ;;
        --stage-only)  DO_BOOT=0 ;;
        --diag)        DIAG_MODE=1 ;;
        --android)     ANDROID_MODE=1; INITRD="$KDIR/initrd_android.img" ;;
        --disable-qmp) DISABLE_QMP=1 ;;
        --force-bat)   FORCE_BAT=1 ;;
        --kernel)      KERNEL="$2"; shift ;;
        --initrd)      INITRD="$2"; shift ;;
        --extra-cmd)   EXTRA_CMD="$2"; shift ;;
        -h|--help)
            echo "Usage: $0 [--stage-only|--boot] [--diag] [--android] [--disable-qmp] [--kernel PATH] [--initrd PATH]"
            exit 0 ;;
        *)
            echo "[-] Unknown arg: $1" >&2; exit 1 ;;
    esac
    shift
done

if [ "$(id -u)" != "0" ]; then
    echo "[-] Must run as root (su -c '$0 ...')" >&2
    exit 1
fi

# 1. Battery & thermal safety pre-flight (SD888 rule: > 50% battery, < 42 C)
BAT_CAP=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null || echo 100)
BAT_TEMP=$(cat /sys/class/power_supply/battery/temp 2>/dev/null || echo 250)
echo "[*] Pre-flight: Battery=${BAT_CAP}%, Temp=${BAT_TEMP} (0.1C)"
if [ "$FORCE_BAT" -eq 0 ] && [ "$BAT_CAP" -lt 50 ]; then
    echo "[-] ABORT: Battery ${BAT_CAP}% < 50% safety floor (pass --force-bat to override)" >&2
    exit 1
fi
if [ "$BAT_TEMP" -gt 420 ]; then
    echo "[-] ABORT: Battery temp ${BAT_TEMP} > 42.0C; let SD888 cool down first" >&2
    exit 1
fi

# 2. Verify required files exist
for f in "$KERNEL" "$INITRD" "$STOCK_DTB" "$KDIR/kexec" "$KDIR/redir.so" "$KDIR/kexec_dtb_patch" "$KDIR/kexec_mod_arm64.ko" "$KDIR/kexec_mod.ko"; do
    if [ ! -e "$f" ]; then
        echo "[-] Missing required file: $f" >&2
        exit 1
    fi
done

# 3. Load kexec modules if not already loaded
lsmod | grep -q '^kexec_mod_arm64 ' || insmod "$KDIR/kexec_mod_arm64.ko"
lsmod | grep -q '^kexec_mod '       || insmod "$KDIR/kexec_mod.ko"

# Configure Gunyah watchdog handover mode
if [ "$DIAG_MODE" -eq 1 ]; then
    echo 22 > /sys/module/kexec_mod_arm64/parameters/wdt_diag_secs
    echo "[*] Mode: DIAGNOSTIC (22s auto-warm-reset WDT for console-ramoops-0)"
else
    echo 0 > /sys/module/kexec_mod_arm64/parameters/wdt_diag_secs
    echo "[*] Mode: STAY-ALIVE (Gunyah WDT disabled for permanent guest boot)"
fi

# 3b. Blank stock display before snapshotting secure pages when booting
# Prevents active SDE MDP DMA (qsmmuv500-tbu mnoc_hf_0_tbu) & late display secure allocs!
if [ "$DO_BOOT" -eq 1 ]; then
    echo "[*] Putting stock display to sleep (KEYCODE_SLEEP) so SDE MDP DMA idles cleanly..."
    input keyevent 223 2>/dev/null || true
    sleep 1
fi

# 4. Snapshot live Stage-2 non-HLOS pages & patch DTB on-device
SEC_SNAP="/data/local/tmp/kexec_sec_snap.txt"
cat /proc/kexec_secure_pages > "$SEC_SNAP"
MD5_BEFORE=$(md5sum "$SEC_SNAP" | awk '{print $1}')

DTB_FLAGS=""
[ "$DIAG_MODE" -eq 1 ] && DTB_FLAGS="$DTB_FLAGS --diag-wdt"
[ "$DISABLE_QMP" -eq 1 ] && DTB_FLAGS="$DTB_FLAGS --disable-qmp"

"$KDIR/kexec_dtb_patch" "$STOCK_DTB" "$SEC_SNAP" "$PATCHED_DTB" $DTB_FLAGS

# 5. Stage kernel + DTB + initrd in RAM (keep full stock cmdline; COMMAND_LINE_SIZE=4096)
BASE_CMD=$(cat /proc/cmdline | sed -E 's/ramoops\.[^ ]+//g')
if [ "$ANDROID_MODE" -eq 1 ]; then
    BASE_CMD=$(echo "$BASE_CMD" | sed \
        -e 's/androidboot\.verifiedbootstate=green/androidboot.verifiedbootstate=orange/g' \
        -e 's/androidboot\.vbmeta\.device_state=locked/androidboot.vbmeta.device_state=unlocked/g' \
        -e 's/androidboot\.veritymode=enforcing/androidboot.veritymode=disabled/g' \
        -e 's/androidboot\.vbmeta\.invalidate_on_error=yes/androidboot.vbmeta.invalidate_on_error=no/g')
    BASE_CMD="$BASE_CMD androidboot.selinux=permissive"
fi
FULL_CMD="$BASE_CMD $EXTRA_CMD"
echo "[*] Cmdline length: $(echo -n "$FULL_CMD" | wc -c) bytes"
LD_PRELOAD="$KDIR/redir.so" "$KDIR/kexec" -l "$KERNEL" \
    --dtb="$PATCHED_DTB" \
    --initrd="$INITRD" \
    --command-line="$FULL_CMD"

LOADED=$(cat /sys/kernel/kexec_loaded 2>/dev/null || echo 0)
MD5_AFTER=$(cat /proc/kexec_secure_pages | md5sum | awk '{print $1}')
echo "[+] Staged: LOADED=$LOADED, SEC_MD5=$MD5_AFTER"

if [ "$LOADED" != "1" ]; then
    echo "[-] kexec_loaded != 1, aborting!" >&2
    exit 1
fi
if [ "$MD5_BEFORE" != "$MD5_AFTER" ]; then
    echo "[!] Secure page map changed during staging ($MD5_BEFORE -> $MD5_AFTER); re-run script!" >&2
    exit 1
fi

if [ "$DO_BOOT" -eq 1 ]; then
    echo "[!] Executing kexec -e now (volatile RAM handover)..."
    sync
    LD_PRELOAD="$KDIR/redir.so" "$KDIR/kexec" -e
else
    echo "[+] Dry-run staging complete! Run '$0 --boot' to execute handover."
fi

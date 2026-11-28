#!/usr/bin/env bash
# build.sh - Rebuild all kexec components into prebuilt/kexec/
#
# Usage:
#   bash build.sh                     # Rebuild LKMs, redir.so, kexec_dtb_patch, f2fs_pin_check, both initrds
#   bash build.sh --with-kernel       # Also rebuild 5.4 guest kernel -> prebuilt/kexec/Image.xperia
#   bash build.sh --clean-mod         # Clean mod_src before building kexec_mod*.ko
#   bash build.sh --build-root /path  # Custom workspace for kernel source trees
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREBUILT="$REPO/prebuilt/kexec"

WITH_KERNEL=0
CLEAN_MOD=0
if [ -n "${BUILD_ROOT:-}" ]; then
    BROOT="$BUILD_ROOT"
elif [ -d /root/kexec-build/kernel_tree ]; then
    BROOT="/root/kexec-build"
else
    BROOT="$REPO/build/kexec"
fi

while [ $# -gt 0 ]; do
    case "$1" in
        --with-kernel) WITH_KERNEL=1 ;;
        --clean-mod)   CLEAN_MOD=1 ;;
        --build-root)  BROOT="$2"; shift ;;
        -h|--help)
            echo "Usage: $0 [--with-kernel] [--clean-mod] [--build-root DIR]"
            exit 0 ;;
        *)
            echo "[-] Unknown argument: $1" >&2
            exit 1 ;;
    esac
    shift
done

export BUILD_ROOT="$BROOT"

echo "=== Xperia 5 III kexec full rebuild (BUILD_ROOT=$BROOT) ==="

echo ""
echo "=== [1/5] kexec_mod*.ko & redir.so ==="
MOD_ARGS=(--build-root "$BROOT")
[ "$CLEAN_MOD" -eq 1 ] && MOD_ARGS+=(--clean)
bash "$REPO/kexec/mod/build.sh" "${MOD_ARGS[@]}"

echo ""
echo "=== [2/5] kexec_dtb_patch ==="
FDT_DIR="$BROOT/kernel_tree/scripts/dtc/libfdt" bash "$REPO/kexec/launcher/build_dtb_patch.sh"

echo ""
echo "=== [3/5] f2fs_pin_check & initrd_android.img ==="
bash "$REPO/kexec/launcher/build_initrd_android.sh"

echo ""
echo "=== [4/5] initrd_shell.img ==="
bash "$REPO/kexec/launcher/build_initrd_shell.sh"

echo ""
if [ "$WITH_KERNEL" -eq 1 ]; then
    echo "=== [5/5] Guest kernel Image.xperia ==="
    bash "$REPO/kexec/kernel/build.sh" --build-root "$BROOT"
else
    echo "=== [5/5] Skipping guest kernel (pass --with-kernel or run kexec/kernel/build.sh) ==="
fi

echo ""
echo "[+] Build complete ($PREBUILT):"
ls -lh "$PREBUILT"

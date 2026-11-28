#!/usr/bin/env bash
# kexec/mod/build.sh - Build kexec_mod_arm64.ko, kexec_mod.ko (5.4.210-qgki), redir.so, and static ARM64 kexec
#
# Usage:
#   bash kexec/mod/build.sh [--clean] [--with-kexec] [--build-root DIR]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/../.." && pwd)"
DEVICE="$REPO/device/sog05-5.4.210"
PREBUILT="$REPO/prebuilt/kexec"

CLEAN=0
WITH_KEXEC=0
if [ -n "${BUILD_ROOT:-}" ]; then
    BROOT="$BUILD_ROOT"
elif [ -d /root/kexec-build/kernel_tree ]; then
    BROOT="/root/kexec-build"
else
    BROOT="$REPO/build/kexec"
fi

while [ $# -gt 0 ]; do
    case "$1" in
        --clean)      CLEAN=1 ;;
        --with-kexec) WITH_KEXEC=1 ;;
        --build-root) BROOT="$2"; shift ;;
        -h|--help)
            echo "Usage: $0 [--clean] [--with-kexec] [--build-root DIR]"
            exit 0 ;;
        *)
            echo "[-] Unknown argument: $1" >&2
            exit 1 ;;
    esac
    shift
done

if [ -d "${CLANG_DIR:-/opt/clang-11/bin}" ]; then
    export PATH="${CLANG_DIR:-/opt/clang-11/bin}:$PATH"
fi

for tool in aarch64-linux-gnu-gcc clang ld.lld make; do
    command -v "$tool" >/dev/null 2>&1 || { echo "[-] Missing tool: $tool" >&2; exit 1; }
done

mkdir -p "$PREBUILT" "$BROOT"
JOBS="$(nproc)"
STOCK_TREE="$BROOT/kernel_tree"
MOD_SRC="$BROOT/mod_src"
KERNEL_REPO_URL="${KERNEL_REPO_URL:-https://github.com/Skyler1n/android_kernel_sony_sm8350.git}"
KERNEL_REPO_BRANCH="${KERNEL_REPO_BRANCH:-master_qcom_a13}"

if [ ! -f "$STOCK_TREE/include/generated/utsrelease.h" ]; then
    if [ ! -d "$STOCK_TREE" ]; then
        echo "[*] Cloning stock 5.4 kernel tree into $STOCK_TREE..."
        git clone --depth=1 -b "$KERNEL_REPO_BRANCH" "$KERNEL_REPO_URL" "$STOCK_TREE"
    fi
    (
        cd "$STOCK_TREE"
        sed -i 's/^SUBLEVEL = .*/SUBLEVEL = 210/' Makefile
        printf '#!/usr/bin/env python3\nimport sys, os\nos.execvp(sys.argv[1], sys.argv[1:])\n' > scripts/gcc-wrapper.py
        chmod +x scripts/gcc-wrapper.py
        cp "$DEVICE/kernel_config" .config
        cp "$DEVICE/Module.symvers" Module.symvers
        sed -i 's/CONFIG_UAPI_HEADER_TEST=y/# CONFIG_UAPI_HEADER_TEST is not set/' .config
        sed -i 's/CONFIG_HEADERS_INSTALL=y/# CONFIG_HEADERS_INSTALL is not set/' .config
        sed -i 's/CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-qgki-g55a0c74ba38a"/' .config
        sed -i 's/CONFIG_LOCALVERSION_AUTO=y/# CONFIG_LOCALVERSION_AUTO is not set/' .config
        printf '#!/bin/sh\necho ""\n' > scripts/setlocalversion
        chmod +x scripts/setlocalversion
        make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LLVM=1 olddefconfig
        echo '#define UTS_RELEASE "5.4.210-qgki-g55a0c74ba38a"' > include/generated/utsrelease.h
        make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LLVM=1 prepare modules_prepare -j"$JOBS"
        tar -xf "$DEVICE/kheaders.tar.xz" -C .
        echo '#define UTS_RELEASE "5.4.210-qgki-g55a0c74ba38a"' > include/generated/utsrelease.h
    )
fi

[ "$CLEAN" -eq 1 ] && rm -rf "$MOD_SRC"
mkdir -p "$MOD_SRC"
cp -a "$SCRIPT_DIR/kernel/." "$MOD_SRC/"

make -C "$STOCK_TREE" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LLVM=1 \
    KBUILD_MODPOST_WARN=1 \
    KCFLAGS="-fno-pic -mcmodel=large -fno-sanitize-trap=cfi -fsanitize-recover=cfi -Wno-error" \
    M="$MOD_SRC" modules -j"$JOBS"

cp -f "$MOD_SRC/arch/arm64/kexec_mod_arm64.ko" "$PREBUILT/kexec_mod_arm64.ko"
cp -f "$MOD_SRC/kexec_mod.ko"                  "$PREBUILT/kexec_mod.ko"
for ko in "$PREBUILT/kexec_mod_arm64.ko" "$PREBUILT/kexec_mod.ko"; do
    VM="$(strings "$ko" | grep -m1 '^vermagic=' || true)"
    echo "[+] Built $(basename "$ko"): $VM"
    echo "$VM" | grep -q "5.4.210-qgki-g55a0c74ba38a" || { echo "[-] Vermagic mismatch on $ko!" >&2; exit 1; }
done

aarch64-linux-gnu-gcc -O2 -Wall -shared -fpic \
    -o "$PREBUILT/redir.so" "$SCRIPT_DIR/user/redir.c"

# Build patched static ARM64 kexec binary if missing or explicitly requested
if [ "$WITH_KEXEC" -eq 1 ] || [ ! -f "$PREBUILT/kexec" ]; then
    echo "[*] Building static ARM64 kexec-tools-2.0.29 with kexec-mod patch..."
    KWORK="$(mktemp -d /tmp/kexec_tools.XXXXXX)"
    trap 'rm -rf "$KWORK"' EXIT
    curl -fL --retry 3 -o "$KWORK/kexec-tools.tar.xz" \
        "https://mirrors.edge.kernel.org/pub/linux/utils/kernel/kexec/kexec-tools-2.0.29.tar.xz"
    tar -xJf "$KWORK/kexec-tools.tar.xz" -C "$KWORK"
    (
        cd "$KWORK/kexec-tools-2.0.29"
        patch -p1 < "$SCRIPT_DIR/user/kexec-tools-2.0.29-kexec-mod.patch"
        CC=aarch64-linux-gnu-gcc LDFLAGS="-static" \
            ./configure --host=aarch64-linux-gnu --without-lzma --without-zlib --without-xen >/dev/null
        make -j"$JOBS" build/sbin/kexec
        aarch64-linux-gnu-strip build/sbin/kexec
        cp -f build/sbin/kexec "$PREBUILT/kexec"
        chmod 755 "$PREBUILT/kexec"
    )
fi

ls -lh "$PREBUILT/kexec_mod_arm64.ko" "$PREBUILT/kexec_mod.ko" "$PREBUILT/redir.so" "$PREBUILT/kexec"

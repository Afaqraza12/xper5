#!/usr/bin/env bash
# root.sh - Obtain temporary root & load KernelSU-Next on Stock Android 13 over USB ADB
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$REPO/root/ksu/load_ksu.sh" "$@"

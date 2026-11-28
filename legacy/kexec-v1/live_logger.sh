#!/usr/bin/env bash
# live_logger.sh - Streams real-time kernel dmesg during kexec execution
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
LOG_FILE="${WORKSPACE_DIR}/live_kexec.log"

echo "=== Sony Xperia 5 III Real-Time Kernel Logger ==="
echo "[*] Streaming live kernel dmesg to console and saving to: $LOG_FILE"
echo "[*] Press Ctrl+C at any time to exit."
echo "================================================="

# Stream real-time dmesg using cat /proc/kmsg through su
adb shell "su -c 'cat /proc/kmsg'" 2>&1 | tee -a "$LOG_FILE"

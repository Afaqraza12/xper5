#!/bin/bash
set -e
FDT=/root/kexec-build/guest_kernel/scripts/dtc/libfdt
DIR=/mnt/d/xperia/xper5/tools/kexec-launcher
FDT_SRCS="$FDT/fdt.c $FDT/fdt_ro.c $FDT/fdt_rw.c $FDT/fdt_wip.c $FDT/fdt_sw.c $FDT/fdt_strerror.c $FDT/fdt_addresses.c"

# Ensure LF line endings on boot_kexec.sh
tr -d '\r' < "$DIR/boot_kexec.sh" > /tmp/boot_kexec.sh.lf && mv /tmp/boot_kexec.sh.lf "$DIR/boot_kexec.sh"
chmod +x "$DIR/boot_kexec.sh"

# Build ARM64 static binary
aarch64-linux-gnu-gcc -static -Os -Wall -I"$FDT" "$DIR/kexec_dtb_patch.c" $FDT_SRCS -o "$DIR/kexec_dtb_patch"
aarch64-linux-gnu-strip "$DIR/kexec_dtb_patch"
ls -lh "$DIR/kexec_dtb_patch"
file "$DIR/kexec_dtb_patch"

# Unit-test on x86_64 host against live_pdx214.dtb + host_secure_pages.txt
gcc -Os -Wall -I"$FDT" "$DIR/kexec_dtb_patch.c" $FDT_SRCS -o /tmp/kexec_dtb_patch_x86
/tmp/kexec_dtb_patch_x86 /mnt/d/xperia/xper5/dts/live_pdx214.dtb /mnt/d/xperia/docs/host_secure_pages.txt /tmp/test_c_out.dtb
/root/kexec-build/kernel_tree/scripts/dtc/dtc -I dtb -O dts /tmp/test_c_out.dtb 2>/dev/null > /tmp/test_c_out.dts
echo "=== VERIFY MEMORY REG ==="
grep -n -A 2 'device_type = "memory"' /tmp/test_c_out.dts
echo "=== VERIFY ION14 ==="
grep -n -A 7 'qcom,ion-heap@14 {' /tmp/test_c_out.dts
echo "=== VERIFY HH-WDT & QMP ==="
grep -n -A 3 'qcom,hh-watchdog' /tmp/test_c_out.dts
grep -n -A 3 'qcom,qmp-aop@c300000' /tmp/test_c_out.dts

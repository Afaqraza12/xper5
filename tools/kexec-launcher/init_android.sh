#!/bin/sh
BB=/bin/busybox
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
export PS1='xperia-gsi-init# '

$BB mkdir -p /proc /sys /dev /tmp /newroot /sbin /usr/bin /usr/sbin
$BB --install -s /bin 2>/dev/null || true

$BB mount -t devtmpfs devtmpfs /dev 2>/dev/null || true
log() {
    $BB echo "<0>[KEXEC-GSI] $*" > /dev/kmsg 2>/dev/null || true
}

M_PROC=$($BB mount -t proc proc /proc 2>&1); RC_PROC=$?
M_SYS=$($BB mount -t sysfs sysfs /sys 2>&1); RC_SYS=$?
$BB mkdir -p /dev/pts /dev/shm /dev/mapper /dev/.kexec_bin /dev/.kexec_ovl /dev/.kexec_empty_mods
$BB mount -t devpts devpts /dev/pts 2>/dev/null || true
$BB mkdir -p /sys/kernel/config
M_CFG=$($BB mount -t configfs none /sys/kernel/config 2>&1); RC_CFG=$?

# Copy static tools into devtmpfs (keep filename "busybox" so applet dispatch works!)
KBB=/dev/.kexec_bin/busybox
$BB cp /bin/busybox "$KBB" && $BB chmod 755 "$KBB"
$BB ln -sf busybox /dev/.kexec_bin/sh
$BB cp /bin/nbd_client /dev/.kexec_bin/nbd_client && $BB chmod 755 /dev/.kexec_bin/nbd_client
$BB cp /etc/fstab.nbd /dev/.kexec_ovl/fstab.default
$BB touch /dev/.kexec_ovl/empty.rc

led() {
    $BB echo "$1" > /sys/class/leds/red/brightness 2>/dev/null || true
    $BB echo "$2" > /sys/class/leds/green/brightness 2>/dev/null || true
    $BB echo "$3" > /sys/class/leds/blue/brightness 2>/dev/null || true
}

# Solid BLUE = initrd_android started
led 0 0 255
log "========================================================"
log "XPERIA 5 III KEXEC ANDROID (LINEAGEOS 20 OVER USB-NBD)"
log "UNAME: $($BB uname -a)"
log "MOUNTS rc: proc=$RC_PROC($M_PROC) sys=$RC_SYS($M_SYS) cfg=$RC_CFG($M_CFG)"
log "SYS_LS: $($BB ls /sys 2>&1 | $BB tr '\n' ' ')"
log "UDC_LS: $($BB ls -la /sys/class/udc 2>&1 | $BB tr '\n' ' ')"
log "SSUSB:  $($BB ls /sys/devices/platform/soc/a600000.ssusb/mode 2>&1)"
log "========================================================"

# 1. Bring up Composite USB Gadget: CDC-ACM (COMx) + CDC-NCM (426 Mbps Ethernet)
G=/sys/kernel/config/usb_gadget/g1
$BB mkdir -p $G $G/strings/0x409 $G/configs/c.1/strings/0x409
$BB echo 0x1d6b > $G/idVendor
$BB echo 0x0105 > $G/idProduct
$BB echo 0x0200 > $G/bcdUSB
$BB echo 0xef > $G/bDeviceClass
$BB echo 0x02 > $G/bDeviceSubClass
$BB echo 0x01 > $G/bDeviceProtocol
$BB echo "XperiaKexec" > $G/strings/0x409/manufacturer
$BB echo "Xperia5III-Linux-ACM+NCM" > $G/strings/0x409/product
$BB echo "PDX214KEXEC2" > $G/strings/0x409/serialnumber
$BB echo "ACM+NCM" > $G/configs/c.1/strings/0x409/configuration
$BB echo 250 > $G/configs/c.1/MaxPower

$BB mkdir -p $G/functions/acm.usb0 $G/functions/ncm.usb0
$BB ln -s $G/functions/acm.usb0 $G/configs/c.1/ 2>/dev/null || true
$BB ln -s $G/functions/ncm.usb0 $G/configs/c.1/ 2>/dev/null || true

UDC=$($BB ls /sys/class/udc 2>/dev/null | $BB grep -v dummy | $BB head -n 1)
[ -z "$UDC" ] && UDC="a600000.dwc3"
BIND_ERR=$($BB echo "$UDC" > $G/UDC 2>&1); BIND_RC=$?
log "UDC bind [$UDC] rc=$BIND_RC ($BIND_ERR)"
MODE_ERR=$($BB echo peripheral > /sys/devices/platform/soc/a600000.ssusb/mode 2>&1); MODE_RC=$?
log "SSUSB mode=peripheral rc=$MODE_RC ($MODE_ERR)"

# Wait up to 3s for usb0 netdev to appear, then configure 192.168.7.2/24 + udhcpd
USB_IF=""
w=0
while [ "$w" -lt 6 ]; do
    for cand in usb0 ncm0; do
        if [ -d "/sys/class/net/$cand" ]; then
            USB_IF="$cand"
            break
        fi
    done
    [ -n "$USB_IF" ] && break
    w=$((w + 1))
    $BB usleep 500000 2>/dev/null || $BB sleep 1
done

log "Netdevs: $($BB ls /sys/class/net 2>/dev/null | $BB tr '\n' ' ') | USB_IF=[$USB_IF] | UDC_STATE=$($BB cat /sys/class/udc/$UDC/state 2>/dev/null)"
$BB ip link set lo up 2>/dev/null || $BB ifconfig lo 127.0.0.1 up 2>/dev/null || true
if [ -n "$USB_IF" ]; then
    $BB ip addr flush dev "$USB_IF" 2>/dev/null || true
    $BB ip addr add 192.168.7.2/24 dev "$USB_IF" 2>/dev/kmsg || true
    $BB ip link set "$USB_IF" up 2>/dev/kmsg || true
    $BB ifconfig "$USB_IF" 192.168.7.2 netmask 255.255.255.0 up 2>/dev/kmsg || true
    log "IF_ADDR: $($BB ip -4 addr show dev "$USB_IF" 2>/dev/null | $BB tr '\n' ' ')"
    cat << DHCPEOF > /dev/.kexec_udhcpd.conf
start 192.168.7.1
end 192.168.7.1
interface $USB_IF
opt subnet 255.255.255.0
opt lease 86400
lease_file /dev/.kexec_udhcpd.leases
DHCPEOF
    $BB touch /dev/.kexec_udhcpd.leases
    "$KBB" udhcpd -f /dev/.kexec_udhcpd.conf >/dev/kmsg 2>&1 &
    log "USB_IF=$USB_IF configured at 192.168.7.2/24 + udhcpd offering 192.168.7.1"
else
    log "ERROR: No usb0/ncm0 interface appeared!"
fi

# Spawn persistent debug root shells that survive switch_root!
(
    $BB sleep 1
    "$KBB" telnetd -p 2323 -l /dev/.kexec_bin/sh 2>/dev/null || true
    if [ ! -c /dev/ttyGS0 ] && [ -r /sys/class/tty/ttyGS0/dev ]; then
        DEVNUM=$($BB cat /sys/class/tty/ttyGS0/dev)
        $BB mknod -m 666 /dev/ttyGS0 c "${DEVNUM%:*}" "${DEVNUM#*:}" 2>/dev/null || true
    fi
    if [ -c /dev/ttyGS0 ]; then
        while true; do
            "$KBB" stty -F /dev/ttyGS0 115200 cs8 -cstopb -parenb echo icrnl onlcr 2>/dev/null || true
            "$KBB" setsid /dev/.kexec_bin/sh -i </dev/ttyGS0 >/dev/ttyGS0 2>&1
            "$KBB" sleep 1
        done
    fi
) &

# 2. IRON RULE HARDWARE LOCK: Mark ALL physical UFS disks & partitions strictly READ-ONLY in kernel!
for d in /dev/sd*; do
    [ -b "$d" ] && $BB blockdev --setro "$d" 2>/dev/null || true
done
log "IRON RULE: All /dev/sd* UFS devices locked READ-ONLY (BLKROSET)"

# 3. Wait for PC NBD server at 192.168.7.1:10809 (up to 90s; blink BLUE<->GREEN while waiting)
NBD_HOST="192.168.7.1"
NBD_PORT="10809"
NBD_OK=0
i=0
while [ "$i" -lt 90 ]; do
    i=$((i + 1))
    if [ $((i % 2)) -eq 0 ]; then led 0 255 0; else led 0 0 255; fi
    if [ -n "$USB_IF" ] && ! $BB ip -4 addr show dev "$USB_IF" 2>/dev/null | $BB grep -q 192.168.7.2; then
        $BB ifconfig "$USB_IF" 192.168.7.2 netmask 255.255.255.0 up 2>/dev/null || true
    fi
    if /dev/.kexec_bin/nbd_client "$NBD_HOST" "$NBD_PORT" system /dev/nbd0 >/dev/kmsg 2>&1; then
        NBD_OK=1
        break
    fi
    $BB sleep 1
done

if [ "$NBD_OK" -ne 1 ]; then
    led 255 0 0
    log "ERROR: Could not connect to PC NBD server $NBD_HOST:$NBD_PORT after 90s! Staying in debug shell."
    while true; do $BB sleep 60; done
fi

log "Connected /dev/nbd0 (system.img)! Attaching userdata, metadata, persist..."
/dev/.kexec_bin/nbd_client "$NBD_HOST" "$NBD_PORT" userdata /dev/nbd1 >/dev/kmsg 2>&1 || log "WARN: userdata nbd1 failed"
/dev/.kexec_bin/nbd_client "$NBD_HOST" "$NBD_PORT" metadata /dev/nbd2 >/dev/kmsg 2>&1 || log "WARN: metadata nbd2 failed"
/dev/.kexec_bin/nbd_client "$NBD_HOST" "$NBD_PORT" persist  /dev/nbd3 >/dev/kmsg 2>&1 || log "WARN: persist nbd3 failed"

# 4. Create strictly READ-ONLY dm-linear devices for stock vendor_a & odm_a from UFS super (/dev/sda83)
[ -c /dev/device-mapper ] && [ ! -e /dev/mapper/control ] && $BB ln -s /dev/device-mapper /dev/mapper/control
/bin/dm_linear vendor_a /dev/sda83 8574976 2223776 >/dev/kmsg 2>&1 || log "ERROR: dm_linear vendor_a failed"
/bin/dm_linear odm_a    /dev/sda83 10799104 3272   >/dev/kmsg 2>&1 || log "ERROR: dm_linear odm_a failed"
$BB sleep 1
for dm in /dev/dm-*; do
    [ -b "$dm" ] && $BB blockdev --setro "$dm" 2>/dev/null || true
done

# 5. Mount LineageOS 20 system.img (RO) + stock vendor/odm/oem (RO) + isolated NBD metadata/persist
$BB mount -t ext4 -o ro /dev/nbd0 /newroot || { led 255 0 0; log "ERROR: mount /dev/nbd0 failed"; while true; do $BB sleep 60; done; }
$BB mount -t ext4 -o ro /dev/dm-0 /newroot/vendor || log "ERROR: mount vendor_a failed"
$BB mount -t ext4 -o ro /dev/dm-1 /newroot/odm    || log "ERROR: mount odm_a failed"
$BB mount -t ext4 -o ro /dev/sda66 /newroot/oem   || log "WARN: mount oem_a failed"
$BB mount -t ext4 -o rw,noatime,nosuid,nodev /dev/nbd2 /newroot/metadata || log "WARN: mount metadata failed"
$BB mkdir -p /newroot/mnt/vendor/persist
$BB mount -t ext4 -o rw,noatime,nosuid,nodev /dev/nbd3 /newroot/mnt/vendor/persist || log "WARN: mount persist failed"

# 6. Apply Iron-Rule & USB-NBD preservation bind-mounts over stock /vendor
$BB mount --bind /dev/.kexec_ovl/fstab.default /newroot/vendor/etc/fstab.default
$BB mount --bind /dev/.kexec_empty_mods /newroot/vendor/lib/modules

# Mask USB gadget teardown & flash-writing vendor services
for rc in \
    /newroot/vendor/etc/init/hw/init.qcom.usb.rc \
    /newroot/vendor/etc/init/init.sony.usb.rc \
    /newroot/vendor/etc/init/init.sony.usb.eng.rc \
    /newroot/vendor/etc/init/android.hardware.usb@1.2-service-qti.rc \
    /newroot/vendor/etc/init/vendor.qti.rmt_storage.rc \
    /newroot/vendor/etc/init/vendor.somc.hardware.miscta-somc.rc \
    /newroot/vendor/etc/init/vendor.somc.hardware.aidlmiscta-somc.rc \
    /newroot/vendor/etc/init/init.taqmi.rc \
    /newroot/vendor/etc/init/vendor_flash_recovery.rc \
    /newroot/vendor/etc/init/trigger_ffu.rc \
    /newroot/vendor/etc/init/nv_updater.rc; do
    [ -f "$rc" ] && $BB mount --bind /dev/.kexec_ovl/empty.rc "$rc"
done

log "All filesystems & Iron-Rule overlays mounted! Switching root -> Android /system/bin/init selinux_setup..."
led 0 255 0

# Move pseudo-filesystems into /newroot and hand off PID 1 to LineageOS 20 init!
$BB mount --move /dev  /newroot/dev
$BB mount --move /proc /newroot/proc
$BB mount --move /sys  /newroot/sys

exec $BB switch_root /newroot /system/bin/init selinux_setup

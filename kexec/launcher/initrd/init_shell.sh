#!/bin/sh
BB=/bin/busybox
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
export HOME=/root
export TERM=vt100
export PS1='xperia-kexec# '

$BB mkdir -p /proc /sys /dev /tmp /root /sbin /usr/bin /usr/sbin /mnt
$BB --install -s /bin 2>/dev/null || true

$BB mount -t proc proc /proc 2>/dev/null || true
$BB mount -t sysfs sysfs /sys 2>/dev/null || true

# Prefer devtmpfs (CONFIG_DEVTMPFS=y in Image.xperia), fallback to tmpfs + mdev
if ! $BB mount -t devtmpfs devtmpfs /dev 2>/dev/null; then
    $BB mount -t tmpfs tmpfs /dev 2>/dev/null || true
    $BB mknod -m 666 /dev/null c 1 3 2>/dev/null || true
    $BB mknod -m 666 /dev/zero c 1 5 2>/dev/null || true
    $BB mknod -m 666 /dev/kmsg c 1 11 2>/dev/null || true
    $BB mknod -m 666 /dev/tty c 5 0 2>/dev/null || true
    $BB mknod -m 600 /dev/console c 5 1 2>/dev/null || true
    $BB mknod -m 666 /dev/ptmx c 5 2 2>/dev/null || true
    $BB mdev -s 2>/dev/null || true
fi
$BB mkdir -p /dev/pts /dev/shm /dev/dri
$BB mount -t devpts devpts /dev/pts 2>/dev/null || true

$BB mkdir -p /sys/kernel/config
$BB mount -t configfs none /sys/kernel/config 2>/dev/null || true

log() {
    $BB echo "<0>[KEXEC-INIT] $*" > /dev/kmsg 2>/dev/null || true
    [ -c /dev/tty0 ] && $BB echo "[KEXEC-INIT] $*" > /dev/tty0 2>/dev/null || true
}

# Immediate BLUE LED to confirm /init entry
$BB echo 0 > /sys/class/leds/green/brightness 2>/dev/null || true
$BB echo 0 > /sys/class/leds/red/brightness 2>/dev/null || true
$BB echo 255 > /sys/class/leds/blue/brightness 2>/dev/null || true

# Comfortable OLED backlight (35% = 360/1023) if fbcon active
[ -w /sys/class/backlight/panel0-backlight/brightness ] && $BB echo 360 > /sys/class/backlight/panel0-backlight/brightness 2>/dev/null || true

log "===================================================="
log "XPERIA 5 III CUSTOM KEXEC LINUX USERSPACE LIVE!"
log "UNAME: $($BB uname -a)"
log "CPUS:  $($BB grep -c ^processor /proc/cpuinfo)"
log "MEM:   $($BB grep MemTotal /proc/meminfo)"
log "GPU:   $($BB ls -d /dev/kgsl-3d0 /sys/class/kgsl/kgsl-3d0 2>/dev/null | $BB tr '\n' ' ')"
log "FB:    $($BB ls /dev/fb* /dev/dri/* 2>/dev/null | $BB tr '\n' ' ')"
log "INPUT: $($BB cat /sys/class/input/input*/name 2>/dev/null | $BB tr '\n' ', ')"
log "===================================================="

# Configure Composite USB Gadget: CDC-ACM (COM port) + CDC-NCM (100+ Mbps USB Ethernet)
# Windows 10/11 loads built-in usbser.sys + UsbNcm.sys natively with IAD (0xEF/0x02/0x01)
G=/sys/kernel/config/usb_gadget/g1
if [ -d /sys/kernel/config/usb_gadget ]; then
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

    # Function 1: CDC-ACM Serial Shell
    $BB mkdir -p $G/functions/acm.usb0
    $BB ln -s $G/functions/acm.usb0 $G/configs/c.1/ 2>/dev/null || true

    # Function 2: CDC-NCM USB Ethernet (static MACs so Windows keeps interface settings)
    if $BB mkdir -p $G/functions/ncm.usb0 2>/dev/null; then
        $BB echo "02:58:50:45:52:01" > $G/functions/ncm.usb0/host_addr 2>/dev/null || true
        $BB echo "02:58:50:45:52:02" > $G/functions/ncm.usb0/dev_addr 2>/dev/null || true
        $BB ln -s $G/functions/ncm.usb0 $G/configs/c.1/ 2>/dev/null || true
        log "Added ncm.usb0 USB Ethernet function"
    fi

    UDC=$($BB ls /sys/class/udc 2>/dev/null | $BB grep -v dummy | $BB head -n 1)
    if [ -n "$UDC" ]; then
        $BB echo "$UDC" > $G/UDC 2>/dev/null && log "Bound ACM+NCM gadget to UDC=$UDC" || log "Failed binding UDC=$UDC"
    fi

    if [ -w /sys/devices/platform/soc/a600000.ssusb/mode ]; then
        $BB echo peripheral > /sys/devices/platform/soc/a600000.ssusb/mode 2>/dev/null && log "Forced a600000.ssusb mode=peripheral"
    fi
fi

# Bring up USB Ethernet usb0 (192.168.7.2/24) + telnetd if available
(
    $BB sleep 2
    if [ -d /sys/class/net/usb0 ]; then
        $BB ip link set lo up 2>/dev/null || true
        $BB ip addr add 192.168.7.2/24 dev usb0 2>/dev/null || $BB ifconfig usb0 192.168.7.2 netmask 255.255.255.0 up 2>/dev/null || true
        $BB ip link set usb0 up 2>/dev/null || true
        log "USB0 Ethernet UP at 192.168.7.2/24"
        $BB telnetd -l /bin/sh 2>/dev/null || true
    fi
) &

# Ensure /dev/ttyGS0 exists and spawn interactive root shell
(
    $BB sleep 1
    if [ ! -c /dev/ttyGS0 ] && [ -r /sys/class/tty/ttyGS0/dev ]; then
        DEVNUM=$($BB cat /sys/class/tty/ttyGS0/dev)
        $BB mknod -m 666 /dev/ttyGS0 c "${DEVNUM%:*}" "${DEVNUM#*:}" 2>/dev/null || true
    fi
    log "UDC_STATE=$($BB cat /sys/class/udc/a600000.dwc3/state 2>/dev/null) TTYGS0=$($BB ls /dev/ttyGS0 2>/dev/null)"
    if [ -c /dev/ttyGS0 ]; then
        while true; do
            $BB stty -F /dev/ttyGS0 115200 cs8 -cstopb -parenb echo icrnl onlcr 2>/dev/null || true
            $BB printf "\r\n=== XPERIA 5 III CUSTOM KEXEC LINUX ROOT SHELL ===\r\n" > /dev/ttyGS0 2>/dev/null || true
            $BB setsid $BB sh -i </dev/ttyGS0 >/dev/ttyGS0 2>&1
            $BB sleep 1
        done
    fi
) &

# Gentle BLUE <-> RED heartbeat LED
while true; do
    $BB echo 255 > /sys/class/leds/blue/brightness 2>/dev/null || true
    $BB echo 0 > /sys/class/leds/red/brightness 2>/dev/null || true
    $BB sleep 1
    $BB echo 0 > /sys/class/leds/blue/brightness 2>/dev/null || true
    $BB echo 255 > /sys/class/leds/red/brightness 2>/dev/null || true
    $BB sleep 1
done

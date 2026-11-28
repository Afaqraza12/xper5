# xper5 — Volatile Root & In-Memory `kexec` for Sony Xperia 5 III (`SOG05` / `pdx214`)

Temporary **KernelSU-Next** LKM root and **in-memory `kexec` handover** (`kexec_mod`) for bootloader-locked Sony Xperia 5 III (`SM8350` / Android 13 stock kernel `5.4.210-qgki`).

Everything runs in RAM. Physical UFS partitions are never modified; holding **Power + Vol Up** (~10 s) always cold-reboots back to Stock Android.

## Target

| Item | Value |
| :--- | :--- |
| Device | Sony Xperia 5 III (`SOG05` / `pdx214`, `SM8350` Snapdragon 888) |
| Stock Kernel | `5.4.210-qgki-g55a0c74ba38a` (`aarch64`, Android 13) |
| Bootloader | Locked (`Bootloader unlock allowed: No`) |
| Hypervisor | Qualcomm Gunyah (EL2) — `kexec` runs at EL1 with live Stage-2 memory carving |

## Safety Notes

- **Back up critical partitions to PC first** (read-only): `ta`, `modemst1`, `modemst2`, `persist`, `fsc`, `fsg`.
- **Keep battery > 50% and phone cool** before running `kexec -e`.
- **Recovery:** Hold **Power + Vol Up** (~10 s) to return to untouched Stock Android.

---

## 1. Root on Stock Android 13

You need root (`su`) on Stock Android before loading `kexec_mod*.ko`.

**Option A — On-device APK:**
1. Install [Shizuku](https://shizuku.rikka.app/), [ReSukiSU](https://github.com/resukisu/resukisu/releases), and `out/app-arm64-v8a-release.apk`.
2. Start Shizuku via Wireless Debugging.
3. Open the root app, grant Shizuku permission, and tap **One-click root**.

**Option B — PC over USB ADB:**
```bash
bash scripts/load_ksu.sh
```

---

## 2. Booting a Custom Kernel via `kexec` (Minimal Kernel + Shell)

Use this path if you only want to boot your own ARM64 Linux 5.4 kernel + BusyBox initrd in RAM.

### Files Required in `/data/kexec/` on the Phone

| File | Source |
| :--- | :--- |
| `kexec_mod_arm64.ko`, `kexec_mod.ko` | Built from `tools/j4nn-kexec-mod/kernel/` against stock `5.4.210-qgki` (`kheaders.tar.xz` + `Module.symvers`) using Android Clang 11 (`r383902b1`) |
| `kexec`, `redir.so` | ARM64 `kexec-tools` patched with `tools/j4nn-kexec-mod/user/kexec-tools-2.0.29-kexec-mod.patch` and `redir.c` |
| `kexec_dtb_patch` | Static ARM64 binary built from `tools/kexec-launcher/kexec_dtb_patch.c` (`tools/kexec-launcher/build.sh`) |
| `boot_kexec.sh` | `tools/kexec-launcher/boot_kexec.sh` |
| `live_pdx214.dtb` | `dts/live_pdx214.dtb` |
| `Image.xperia` | Your guest ARM64 kernel `Image` (5.4 SM8350 `sagami`/`pdx214` config; `CONFIG_DEVTMPFS=y`, `CONFIG_KEXEC=n`, `CONFIG_USB_CONFIGFS_ACM=y`, `CONFIG_USB_CONFIGFS_NCM=y`) |
| `initrd_shell.img` | Minimal gzipped CPIO BusyBox ramdisk that binds `a600000.dwc3` (`acm.usb0`) and writes `peripheral > /sys/devices/platform/soc/a600000.ssusb/mode` |

### How `boot_kexec.sh` Handles Locked-Bootloader / Gunyah Quirks Automatically
- Blanks Stock Android display (`KEYCODE_SLEEP`) so active SDE MDP DMA does not fault the guest SMMU.
- Reads `/proc/kexec_secure_pages` (exposed by `kexec_mod_arm64.ko`) and runs `kexec_dtb_patch` to carve 2 MB-aligned holes around Gunyah Stage-2-locked pages (`SECURE_PAGE_MAGIC`) out of `/memory` and disable `qcom,ion-heap@14`.
- Disables Gunyah virtual watchdog (`wdt_diag_secs=0`) for stay-alive boots, or arms a 22 s auto-warm-reset (`--diag`) that preserves `/sys/fs/pstore/console-ramoops-0` on reboot.
- Strips `ramoops.*` from `/proc/cmdline` to avoid double-init crashes and appends `console=pstore-1 panic=0 nokaslr`.

### Commands

```sh
# 1. Dry-run stage in RAM (verifies DTB carving and SEC_MD5 without rebooting)
adb shell "su -c '/data/kexec/boot_kexec.sh'"

# 2. Boot guest kernel + shell (stay-alive)
adb shell "su -c '/data/kexec/boot_kexec.sh --boot'"

# Optional: 22s diagnostic warm-reset boot (auto-returns to Stock Android with /sys/fs/pstore/console-ramoops-0)
adb shell "su -c '/data/kexec/boot_kexec.sh --diag --boot'"
```

When the guest kernel boots with `initrd_shell.img`, the phone enumerates over USB as a **USB Serial Device (`COMx` / `/dev/ttyACM0`)** with a root shell.

---

## 3. Booting Android 13 (LineageOS 20.0 GSI over USB-NBD)

Current Android 13 bring-up runs **LineageOS 20.0 (`arm64_bvN`, Android 13)** completely volatile over 426 Mbps USB-NCM NBD, mounting Stock `vendor_a` / `odm_a` / `oem_a` strictly read-only (`BLKROSET=1` on all `/dev/sd*`).

### Setup & Boot

1. **Guest kernel requirements:** Enable `CONFIG_BLK_DEV_NBD=y`, `CONFIG_EXT4_FS_SECURITY=y`, `CONFIG_EXT4_FS_POSIX_ACL=y`, `CONFIG_DM_SNAPSHOT=y`, plus warm-kexec fixes (`msm_qmp.c`, Adreno 660 RSCC wakeup in `adreno_a6xx_{gmu,hwsched}.c`, `gpi.c` stale channel teardown, and `subsys-pil-tz.c` SMP2P `force_stop` + `pas_shutdown` + `ignore_ssr_failure`).
2. **Build `initrd_android.img`** and push it to `/data/kexec/initrd_android.img`:
   ```bash
   bash tools/kexec-launcher/build_initrd_android.sh
   adb push initrd_android.img /data/local/tmp/
   adb shell "su -c 'cp /data/local/tmp/initrd_android.img /data/kexec/initrd_android.img'"
   ```
3. **Prepare virtual disk images on your PC** (`system.img` from LineageOS 20.0 `arm64_bvN`, plus empty ext4 `userdata.img`, `metadata.img`, `persist.img`) and start an NBD server listening on `0.0.0.0:10809` exporting `system` (RO), `userdata`, `metadata`, and `persist`.
4. **Boot into `initrd_android`:**
   ```sh
   adb shell "su -c '/data/kexec/boot_kexec.sh --android --boot'"
   ```
5. The phone enumerates as composite **USB NCM (`192.168.7.2`, DHCP leases `192.168.7.1` to PC) + USB Serial (`COMx`)**, attaches `/dev/nbd0..3`, sets up RAM overlays (VINTF/QSEE masking, `RT_TABLE_LOCAL` route pinning, PureSoft KeyMint RAM patch), and waits for `/dev/.kexec_go` (solid green LED).
6. **Start Android `init`:**
   ```sh
   # Connect via telnet 192.168.7.2:2323 (or USB serial) and run:
   touch /dev/.kexec_go
   ```
   After `switch_root`, a root shell inside the Android root namespace stays available on `telnet 192.168.7.2:2324` and USB serial.

> **Storage note:** Stock `/data` (`/dev/block/dm-41` over `sda84`) uses hardware `dm-default-key` (`wrappedkey_v0`) encryption, so the guest kernel cannot mount raw `sda84` extents without QSEE. Untethered (no-PC) boot will require a MicroSD (`mmcblk0`) loader.

---

## 4. Android 13 (LineageOS 20.0) Status Checklist

Status legend: **Yes** = verified working, **No** = not working / masked in current build, **?** = not tested yet.

| Feature | Status | Notes |
| :--- | :---: | :--- |
| Display (1080×2520, 120 Hz OLED) | **Yes** | `modeId=2` (120 Hz) works and persists in `userdata.img` |
| Touchscreen (`sec_ts`) | **Yes** | Instant ~98 ms wake with `gpi.c` teardown patch |
| Wi-Fi | **Yes** | `wlan0` connects normally |
| Vibration / Haptics | **Yes** | Works |
| Notification LED | **Yes** | Works |
| Camera | **No** | Camera HAL & CDSP masked in current baseline |
| Modem / SIM / Cellular | **No** | Masked; `smp2p` warm-kexec `stop_ack` + EFS WIP |
| Audio (Speaker / Mic / 3.5 mm) | **?** | Not tested (depends on ADSP) |
| Battery Gauge / Charging | **?** | ADSP `pmic_glink` intermittent due to warm-kexec SMP2P `err_ready` race |
| Bluetooth | **?** | Not tested |
| Fingerprint | **?** | Not tested |
| NFC | **?** | Not tested |
| GPS / GNSS | **?** | Not tested |
| Sensors (Accel / Gyro / Prox / Light) | **?** | Not tested |
| MicroSD Card | **?** | Not tested |
| Hardware Keystore / Widevine DRM | **No** | QSEE masked; PureSoft KeyMint RAM patch used for OS boot |

---

## 5. Key Directories

```text
xper5/
├── exploit/                 # Temporary root exploit source
├── out/                     # One-click root APK & KernelSU LKM
├── scripts/                 # PC ADB root loader & symbol resolver
├── dts/live_pdx214.dtb      # Live stock device tree blob
├── tools/
│   ├── j4nn-kexec-mod/      # ARM64 kexec kernel module & kexec-tools patches
│   ├── kexec-launcher/      # boot_kexec.sh, kexec_dtb_patch.c, init_android.sh, nbd_client.c
│   └── kspatch/             # On-device ELF symbol rebaser
├── kallsyms.gz              # Reference stock kernel symbols
├── kernel_config            # Stock kernel config
├── kheaders.tar.xz          # Live device kernel headers
└── Module.symvers           # Stock symbol versions
```

## Credits & License

- Original `xper5` root & KernelSU-Next LKM pipeline: [Afaqraza12/xper5](https://github.com/Afaqraza12/xper5)
- `kexec_mod` base: `j4nn/kexec-mod` & Fabian Mastenbroek ARM64 port
- License: GPL v2 (see [LICENSE](LICENSE))

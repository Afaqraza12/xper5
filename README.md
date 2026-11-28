# xper5 — Volatile Root & In-Memory `kexec` for Sony Xperia 5 III (`SOG05` / `pdx214`)

Temporary **KernelSU-Next** LKM root and a general-purpose **in-memory `kexec` boot platform** (`kexec_mod` + `boot_kexec.sh`) for bootloader-locked Sony Xperia 5 III (`SM8350` / Android 13 stock kernel `5.4.210-qgki`).

The goal is to make it possible to boot **different kernels and operating systems** (custom or mainline Linux kernels, minimal BusyBox shells, Linux distros, or Android GSIs such as LineageOS 20.0) directly from RAM or isolated pinned images on internal storage. Stock partitions are never modified; holding **Power + Vol Up** (~10 s) always cold-reboots back to Stock Android.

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

## 3. Booting Android 13 (LineageOS 20.0 GSI)

LineageOS 20.0 (`arm64_bvN`, Android 13) can boot **completely standalone from internal UFS storage** (no PC or USB cable needed after one-time image setup) OR over USB-NBD for PC development. Stock `vendor_a` / `odm_a` / `oem_a` are mounted strictly read-only, and every physical UFS partition except `sda84` (accessed strictly inside verified pinned `dm-linear` extents) is kernel-locked `BLKROSET=1`.

### Option A — Untethered Internal UFS Boot (`/data/kexec_gsi/`, Recommended)

Stock `/data` (`/dev/block/dm-41` on `sda84`) uses hardware `dm-default-key` (`aes-xts-plain64`, `wrappedkey_v0`). `kexec_mod_arm64.ko` reads the live per-boot ephemeral HWKM wrapped key from `/proc/kexec_dm_key` into a RAM-only `tmpfs` initrd overlay (never written to disk), and `init_android.sh` recreates `dm-default-key` + `dm-linear` over pinned F2FS extents (`F2FS_IOC_SET_PIN_FILE`) natively via Qualcomm HWKM (no `qseecomd` needed).

**One-time setup (on Stock Android with `su`):**
1. Build and push `initrd_android.img`, `boot_kexec.sh`, `f2fs_pin_check`, `busybox`, and updated `kexec_mod_arm64.ko` to `/data/kexec/`:
   ```bash
   bash tools/kexec-launcher/build_initrd_android.sh
   ```
2. Create a top-level **unencrypted** `/data/kexec_gsi/` directory (do **not** use `/data/local/tmp/`, which is `fscrypt`-encrypted) and stage your 4 ext4 images (`system.img`, `userdata.img`, `metadata.img`, `persist.img`) using `f2fs_pin_check copy` (enforces ≥ 10 GiB free headroom on Stock `/data`, pins before writing, and verifies zero holes/unwritten/`fscrypt` extents):
   ```sh
   su -c 'mkdir -p /data/kexec_gsi'
   # For each of system, userdata, metadata, persist (after pushing to /data/local/tmp/<name>.img):
   su -c '/data/kexec/f2fs_pin_check copy /data/local/tmp/system.img /data/kexec_gsi/system.img 10 > /dev/null && rm -f /data/local/tmp/system.img'
   ```
   *(Never run `mke2fs` directly on a pinned F2FS file — format first in a temp file and copy via `f2fs_pin_check copy`.)*
3. **Dry-run verify (optional):**
   ```sh
   su -c '/data/kexec/boot_kexec.sh --ufs --stage-only'
   ```
4. **Boot LineageOS 20.0 hands-free (works from Termux with no PC/USB cable):**
   ```sh
   su -c '/data/kexec/boot_kexec.sh --ufs --boot'
   ```
   `boot_kexec.sh --ufs` re-verifies all 4 pinned `FIEMAP` tables before every boot, packs the ephemeral key + extents in RAM, and auto-boots straight into LineageOS 20.0 (~70 s to desktop). Pass `--hold` if you want to pause at `telnet 192.168.7.2:2323` before `switch_root`.

### Option B — PC USB-NBD Boot (Development Fallback)

1. Serve `system.img` (RO), `userdata.img`, `metadata.img`, and `persist.img` on PC via NBD on `0.0.0.0:10809`.
2. Boot into `initrd_android`:
   ```sh
   adb shell "su -c '/data/kexec/boot_kexec.sh --android --boot'"
   ```
3. Connect via `telnet 192.168.7.2:2323` (or USB serial) and run `touch /dev/.kexec_go`. Post-boot root shell stays on `telnet 192.168.7.2:2324`.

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
| USB MTP (File Transfer) & USB ADB | **Yes** | Native `ffs.mtp` + `ffs.adb` (`VID_0FCE&PID_520D`) in `--ufs` mode |
| Camera | **No** | Camera HAL & CDSP masked in current baseline |
| Modem / SIM / Cellular | **No** | Masked; `smp2p` warm-kexec `stop_ack` + EFS WIP |
| Audio / Sound (Speaker / Mic / 3.5 mm) | **No** | Not working (depends on ADSP pass-#1 SMP2P fix) |
| Battery Readings / Gauge | **No** | Not working (ADSP `pmic_glink` SMP2P `0x1bb` race WIP) |
| Fingerprint Scanner | **No** | Not working (depends on QSEE / TEE HAL) |
| Bluetooth | **?** | Not tested |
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

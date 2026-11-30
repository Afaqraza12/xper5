# xper5 — Volatile Root & In-Memory `kexec` for Sony Xperia 5 III (`SOG05` / `pdx214`)

[![Build & Publish Rolling Release](https://github.com/Afaqraza12/xper5/actions/workflows/release.yml/badge.svg)](https://github.com/Afaqraza12/xper5/actions/workflows/release.yml)
[![License: GPL v2](https://img.shields.io/badge/License-GPL%20v2-blue.svg)](LICENSE)
[![Device: Xperia 5 III](https://img.shields.io/badge/Device-Xperia%205%20III%20(SOG05%20%2F%20pdx214)-brightgreen.svg)]()
[![Bootloader: Locked](https://img.shields.io/badge/Bootloader-Locked%20(No%20Unlock%20Allowed)-red.svg)]()

> **Temporary KernelSU-Next root** and a full **in-memory ARM64 `kexec` boot platform** for the bootloader-locked **Sony Xperia 5 III (`SOG05` / `pdx214`, Snapdragon 888)** — without modifying stock flash partitions.

---

## What This Project Does

Because carrier Xperia models like the KDDI `SOG05` ship with `Bootloader unlock allowed: No`, you cannot flash `boot`, `dtbo`, `vbmeta`, or `super` through fastboot. `xper5` gives you two capabilities entirely in RAM (plus isolated storage for guest images):

1. **Volatile Root on Stock Android 13 (`root.sh` / 1-Click APK)**
   - Uses the GhostLock CVE to gain temporary `uid=0` root, leaks the live KASLR base, rebases unexported kernel symbols on the fly, and inserts a patched **KernelSU-Next** LKM (`kernelsu.ko`) into the running `5.4.210-qgki` stock kernel.
   - **Recommended for daily driving:** 100% of hardware works (5G/LTE, calls, camera, audio, fingerprint, battery, NFC) with full KernelSU / ReSukiSU module support.
2. **In-Memory `kexec` Custom Kernel & Guest OS Boot (`deploy.sh` + `boot.sh`)**
   - Loads `kexec_mod_arm64.ko` & `kexec_mod.ko` into the stock kernel, carves Gunyah EL2 Stage-2 protected memory holes out of the live Device Tree (`kexec_dtb_patch`), and executes `kexec -e` to boot a custom **`5.4.229-xperia-kexec`** kernel into either a **BusyBox USB serial/network shell** or an **isolated LineageOS 20.0 GSI** (from internal F2FS-pinned UFS images or PC USB-NBD).
   - **Zero permanent flash changes:** Holding **Power + Vol Up** (~10 s) always cold-reboots straight back to untouched Stock Android.

---

## Target Specifications

| Item | Value |
| :--- | :--- |
| **Device** | Sony Xperia 5 III (`SOG05` / `pdx214`, Qualcomm `SM8350` Snapdragon 888) |
| **Stock Firmware** | KDDI `61.2.D.0.153` (Android 13) |
| **Stock Kernel** | `5.4.210-qgki-g55a0c74ba38a` (`aarch64`) |
| **Guest Kernel (`kexec`)** | `5.4.229-xperia-kexec` (warm-kexec patched) |
| **Bootloader** | Locked (`Bootloader unlock allowed: No`) |
| **Hypervisor** | Qualcomm Gunyah (EL2) — guest kernel runs at EL1 with live Stage-2 hole carving |

---

## Safety Rules (Read Before Running)

1. **Back up critical partitions to your PC first** (read-only): `ta`, `modemst1`, `modemst2`, `persist`, `fsc`, `fsg`.
2. **Battery & thermal floor:** `boot_kexec.sh` enforces **battery ≥ 50%** and **temp < 42.0 °C** before `kexec -e`.
3. **Never write to stock UFS partitions from a guest OS:** Guest Android modes kernel-lock physical `/dev/sd*` partitions read-only (`BLKROSET=1`), except verified pinned extents inside `/data/kexec_gsi/` in `--ufs` mode.
4. **Instant recovery:** Hold **Power + Vol Up** (~10 s) at any time to cold-reboot back to Stock Android.

---

## Architecture Overview

```text
                    ┌──────────────────────────────────────────┐
                    │   Stock Boot (5.4.210-qgki, Locked BL)   │
                    └────────────────────┬─────────────────────┘
                                         │
           ┌─────────────────────────────┴─────────────────────────────┐
           ▼                                                           ▼
  On-Device APK (Shizuku)                                     PC ADB: bash root.sh
           │                                                           │
           └─────────────────────────────┬─────────────────────────────┘
                                         ▼
           ┌───────────────────────────────────────────────────────────┐
           │ 1. Temp Root (GhostLock) + KASLR Leak + Symbol Rebase     │
           │ 2. insmod kernelsu.ko  ->  Daily-Driver Root Active       │
           └─────────────────────────────┬─────────────────────────────┘
                                         │ (Optional: kexec custom kernel)
                                         ▼
           ┌───────────────────────────────────────────────────────────┐
           │ 3. bash deploy.sh  ->  /data/kexec/ (LKMs, DTB, Image)    │
           │ 4. kexec_dtb_patch -> Carves Gunyah Stage-2 memory holes  │
           │ 5. kexec -e        -> Boots 5.4.229-xperia-kexec in RAM   │
           └─────────────────────────────┬─────────────────────────────┘
                                         │
                 ┌───────────────────────┴───────────────────────┐
                 ▼                                               ▼
       bash boot.sh --shell                         bash boot.sh --ufs / --android
   Minimal BusyBox Root Shell                      LineageOS 20.0 (Isolated UFS / NBD)
   (USB Serial + NCM Ethernet)                     (PureSoft KeyMint + RO vendor_a/odm_a)
```

---

## Quick Start

### Step 1 — Root Stock Android 13

You need root (`su`) on Stock Android before loading KernelSU modules or `kexec`.

- **Option A: On-Device One-Click APK (No PC needed after setup)**
  1. Install [Shizuku](https://shizuku.rikka.app/), [ReSukiSU](https://github.com/resukisu/resukisu/releases), and `app-arm64-v8a-release.apk` from [GitHub Releases](../../releases/latest).
  2. Start Shizuku via **Wireless Debugging**.
  3. Open **SOG05 Root**, grant Shizuku permission, and tap **One-click root**.

- **Option B: PC over USB ADB**
  ```bash
  bash root.sh
  ```
  *(Automatically downloads `kernelsu.ko` and `exploit_static` from GitHub Releases into `prebuilt/root/` if not built locally. If the race misses or triggers a reboot, let the phone settle ~30 s after boot and run `bash root.sh` again.)*

---

### Step 2 — Boot a Custom Kernel + BusyBox Shell (`kexec`)

Prebuilt binaries (`Image.xperia`, `kexec_mod*.ko`, `kexec`, `redir.so`, `kexec_dtb_patch`, `f2fs_pin_check`, `busybox`, `initrd_android.img`, `initrd_shell.img`) are published automatically to [GitHub Releases (`latest`)](../../releases/latest). `deploy.sh` downloads them on demand (or you can unzip `xper5-prebuilts.zip` at the repo root).

```bash
# 1. Deploy /data/kexec/ files (pass --kernel /path/to/Image to test your own kernel)
bash deploy.sh

# 2. Safe dry-run stage in RAM (verifies DTB carving & SEC_MD5 without rebooting)
bash boot.sh --shell --stage-only

# 3. Boot custom 5.4.229 kernel + BusyBox USB shell
bash boot.sh --shell

# Optional: 22 s diagnostic warm-reset boot (auto-returns to Stock with /sys/fs/pstore/console-ramoops-0)
bash boot.sh --shell --diag
```

Once booted into `initrd_shell.img`, the phone enumerates over USB as:
- **USB Serial (`COMx` / `/dev/ttyACM0` / `/dev/cu.usbmodem*`)** — interactive root shell
- **USB NCM Ethernet (`192.168.7.2`)** — `telnet 192.168.7.2`

---

### Step 3 — Boot LineageOS 20.0 GSI via `kexec` (Experimental)

> [!NOTE]
> `kexec` guest Android is experimental R&D. Because Gunyah EL2 and TrustZone/QSEE remain in their first-boot state across a warm `kexec`, **camera, cellular modem, audio, battery gauge, and fingerprint do not work** in guest Android (see the [Status Matrix](#hardware-status-matrix) below).

#### Option A: Untethered Internal UFS Boot (`--ufs`, Recommended)

Stock `/data` uses hardware `dm-default-key`. `kexec_mod_arm64.ko` reads the per-boot wrapped key into a RAM-only `tmpfs` overlay (never saved to disk), and `init_android.sh` maps pinned ext4 images (`F2FS_IOC_SET_PIN_FILE`) inside `/data/kexec_gsi/` without touching Stock `/data`, `metadata`, or `persist`.

1. Download a **LineageOS 20.0 `arm64_bvN`** GSI (`system.img`, raw ext4) and generate empty `userdata.img` + `metadata.img` (+ `persist.img`):
   ```bash
   bash kexec/launcher/prep_gsi_tools.sh /path/to/gsi
   ```
   *(Optional `system_ext.img` and `product.img` are also supported automatically if placed in `/path/to/gsi`.)*
2. Deploy `/data/kexec/` and F2FS-pin the images into `/data/kexec_gsi/` (requires ≥ 10 GiB free space on Stock `/data`):
   ```bash
   bash deploy.sh --gsi-dir /path/to/gsi --stage-ufs
   ```
3. Boot LineageOS 20.0 hands-free (from PC, or directly from Termux with no USB cable):
   ```bash
   # From PC:
   bash boot.sh --ufs

   # Or untethered from Termux on the phone:
   su -c '/data/kexec/boot_kexec.sh --ufs --boot'
   ```
   *(Pass `--hold` to pause at `telnet 192.168.7.2:2323` / USB serial before `switch_root`.)*

#### Option B: PC USB-NBD Boot (`--android`)

```bash
# Terminal 1 (PC): serve system.img, userdata.img, metadata.img, persist.img (+ optional system_ext/product)
python3 kexec/host/nbd_server.py --dir /path/to/gsi

# Terminal 2 (PC): optional live /dev/kmsg logger
python3 kexec/host/kmsg_receiver.py

# Terminal 3 (PC): boot into initrd_android, then run `touch /dev/.kexec_go` on telnet 192.168.7.2:2323
bash boot.sh --android
```

---

### Step 4 — Rebuilding from Source (Optional)

On Linux / WSL2 with `gcc-aarch64-linux-gnu` and Clang 11:

```bash
bash build.sh                           # Rebuild kexec LKMs, tools & both initrds -> prebuilt/kexec/
bash build.sh --with-kernel             # Also compile 5.4.229 guest kernel (Image.xperia)

# Or build individual components:
bash kexec/mod/build.sh                 # kexec_mod_arm64.ko, kexec_mod.ko, redir.so
bash kexec/launcher/build_dtb_patch.sh  # kexec_dtb_patch
bash kexec/launcher/build_initrd_android.sh
bash kexec/launcher/build_initrd_shell.sh
bash kexec/kernel/build.sh              # Image.xperia
```

---

## Hardware Status Matrix

| Feature | Stock + KernelSU (`root.sh`) | `kexec` LineageOS 20.0 (`boot.sh --ufs`) | Notes |
| :--- | :---: | :---: | :--- |
| **Display (1080×2520, 120 Hz OLED)** | **Yes** | **Yes** | 120 Hz (`modeId=2`) persists in `userdata.img` |
| **Touchscreen (`sec_ts`)** | **Yes** | **Yes** | ~98 ms wake via `gpi.c` teardown patch |
| **Wi-Fi** | **Yes** | **Yes** | `wlan0` connects normally |
| **USB MTP & ADB** | **Yes** | **Yes** | Native `ffs.mtp` + `ffs.adb` in `--ufs` mode |
| **Vibration / Notification LED** | **Yes** | **Yes** | Works |
| **Camera** | **Yes** | **No** | Camera HAL & CDSP masked on warm kexec |
| **Modem / Calls / Mobile Data** | **Yes** | **No** | `smp2p` warm-kexec `stop_ack` + EFS blocked under Gunyah |
| **Audio (Speaker / Mic / Jack)** | **Yes** | **No** | Blocked on ADSP pass-#1 SMP2P handshake |
| **Battery Readings / Gauge** | **Yes** | **No** | Blocked on ADSP `pmic_glink` SMP2P `0x1bb` race |
| **Fingerprint / HW Keystore** | **Yes** | **No** | QSEE masked; PureSoft KeyMint RAM patch used instead |
| **Bluetooth / NFC / GPS / Sensors / SD** | **Yes** | **?** | Untested in guest Android |

---

## Repository Layout

```text
xper5/
├── root.sh                     # [1] Obtain temp root & load KernelSU-Next over ADB
├── build.sh                    # [2] Rebuild kexec LKMs, tools, initrds & guest kernel
├── deploy.sh                   # [3] Deploy /data/kexec/ (+ optional --gsi-dir F2FS pinning)
├── boot.sh                     # [4] Stage or boot guest kernel / OS over ADB
│
├── kexec/
│   ├── mod/                    # ARM64 kexec LKM (j4nn-kexec-mod), build.sh & load_kexec.sh
│   ├── kernel/                 # Guest 5.4 warm-kexec patch, Kconfig helper & build.sh
│   ├── launcher/               # On-device boot_kexec.sh, C helpers (src/), initrds & builders
│   └── host/                   # PC helpers: nbd_server.py, kmsg_receiver.py, telnet_exec.py
├── root/
│   ├── exploit/                # GhostLock exploit C sources, deploy_sog05.sh & post_exploit.sh
│   ├── apk/                    # Standalone One-Click Shizuku Root Android app
│   ├── kspatch/                # On-device ARM64 ELF symbol rebaser
│   └── ksu/                    # KernelSU loader (load_ksu.sh), patch_ksu.py & symbol resolver
├── device/
│   └── sog05-5.4.210/          # Stock DTB, kallsyms.gz, kernel_config, kheaders.tar.xz, Module.symvers
├── prebuilt/                   # [gitignored] Built or downloaded release binaries
└── legacy/
    ├── ghostboot/              # Earlier GhostBoot / GhostDisplay / X11 chroot scripts
    ├── dsu/                    # Earlier DSU deployer & simg2img.py
    └── kexec-v1/               # Initial v1 kexec staging & test initrd scripts
```

---

## Credits & Acknowledgements

Huge thanks to everyone whose work made this possible:

- **[Ultra119](https://github.com/Ultra119/xper5)** — For the major `kexec-debug` overhaul that made `kexec` actually boot cleanly on the Xperia 5 III: Gunyah Stage-2 memory hole carving (`kexec_dtb_patch` & `/proc/kexec_secure_pages`), Gunyah watchdog / `VBAR_EL1` / PMIC warm-reset handover, `5.4.229` guest kernel warm-kexec patches, PureSoft KeyMint RAM patch, USB-NBD & untethered internal-UFS (`dm-default-key` + FIEMAP `f2fs_pin_check` / `dm_setup`) LineageOS 20.0 boot pipeline, unified `root.sh`/`build.sh`/`deploy.sh`/`boot.sh` scripts, and the rolling CI release workflow.
- **[Afaqraza12](https://github.com/Afaqraza12/xper5)** — Original `xper5` project: GhostLock temporary root pipeline, KernelSU-Next LKM loader & symbol resolution (`kspatch` / `resolve_symbols.py`), 1-click Shizuku root APK, GhostBoot/DSU scripts, and initial Xperia 5 III `kexec` bundle.
- **[j4nn](https://github.com/j4nn/kexec-mod) & Fabian Mastenbroek** — `kexec_mod` & ARM64 `kexec` loadable kernel module and `redir.so` syscall interposer.
- **[Skyler1n](https://github.com/Skyler1n/android_kernel_sony_sm8350)** — Sony Xperia SM8350 Android 13 kernel tree base.
- **[KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next)** & **[ReSukiSU](https://github.com/resukisu/resukisu)** — Kernel-level root framework and Android superuser manager.
- **[Andy Yan (`AndyCGYan`)](https://github.com/AndyCGYan)** — LineageOS 20.0 `arm64_bvN` GSI builds.

## License

Released under the **GNU General Public License v2.0** — see [LICENSE](LICENSE).

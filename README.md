<div align="center">

# ⚡ xper5

### **Volatile KernelSU-Next Root & In-Memory `kexec` Boot Platform for Sony Xperia 5 III**

*Run KernelSU root and boot custom ARM64 kernels or guest Android systems directly from RAM — **no unlocked bootloader, no fastboot flashing, zero stock partition changes.***

[![Build & Publish Rolling Release](https://github.com/Afaqraza12/xper5/actions/workflows/release.yml/badge.svg)](https://github.com/Afaqraza12/xper5/actions/workflows/release.yml)
[![Device](https://img.shields.io/badge/Device-Xperia%205%20III%20(SOG05%20%2F%20pdx214)-00C853?style=for-the-badge&logo=sony&logoColor=white)](https://github.com/Afaqraza12/xper5)
[![SoC](https://img.shields.io/badge/Snapdragon%20888-SM8350-E53935?style=for-the-badge&logo=qualcomm&logoColor=white)](#target-device)
[![Android](https://img.shields.io/badge/Android-13%20(5.4.210--qgki)-3DDC84?style=for-the-badge&logo=android&logoColor=white)](#target-device)
[![License](https://img.shields.io/badge/License-GPLv2-1E88E5?style=for-the-badge)](LICENSE)

<br/>

[Quick Start](#-quick-start) • [Architecture](#-how-it-works) • [Custom Kernel & Shell](#-booting-a-custom-kernel-kexec) • [LineageOS 20.0](#-booting-lineageos-200-experimental) • [Hardware Matrix](#-hardware-status) • [Credits](#-credits)

</div>

---

## ✨ Why `xper5`?

Carrier Sony phones like the KDDI **`SOG05`** ship with **`Bootloader unlock allowed: No`**, locking down `boot`, `dtbo`, `vbmeta`, and `super`. **`xper5`** turns that limitation around in memory:

| Mode | What You Get | Best For |
| :--- | :--- | :--- |
| 🛡️ **Stock + KernelSU-Next** | Full `uid=0` root, LSPosed, Zygisk-Next, & 1-Click Shizuku APK on the untouched Stock kernel | **Daily Driver** (100% of hardware works) |
| 🚀 **In-Memory `kexec` (`5.4.229`)** | Live EL1 handover to a custom Linux kernel, BusyBox USB shell, or isolated LineageOS 20.0 | **Kernel Hacking & Guest OS R&D** |

> [!TIP]
> **100% Non-Destructive:** Stock partitions are never modified. Holding **Power + Vol Up (~10 s)** always cold-reboots cleanly back into untouched Stock Android.

---

## 📱 Target Device

| Component | Details |
| :--- | :--- |
| **Model** | Sony Xperia 5 III (`SOG05` / `pdx214` / `SM8350` Snapdragon 888) |
| **Stock Firmware** | KDDI `61.2.D.0.153` — Android 13 (`5.4.210-qgki-g55a0c74ba38a`) |
| **Guest Kernel (`kexec`)** | `5.4.229-xperia-kexec` (warm-kexec patched, `LTO=n`, `CFI=n`) |
| **Hypervisor** | Qualcomm Gunyah (EL2) — `kexec` runs at EL1 with live Stage-2 memory carving |

> [!WARNING]
> **Safety First:**
> - Back up `ta`, `modemst1`, `modemst2`, `persist`, `fsc`, and `fsg` (read-only) to your PC before experimenting.
> - Keep **battery ≥ 50%** and **device temp < 42 °C** before executing `kexec -e` (enforced automatically by `boot_kexec.sh`).

---

## 🧠 How It Works

```mermaid
flowchart TB
    A["📱 Stock Android 13 Boot<br/>(5.4.210-qgki • Locked Bootloader)"] --> B{"Choose Root Method"}
    B -->|"On-Device (No PC)"| C["SOG05 Root APK + Shizuku"]
    B -->|"PC USB ADB"| D["bash root.sh"]
    C --> E["🔓 GhostLock Temp Root + KASLR Leak + Symbol Rebase"]
    D --> E
    E --> F["🛡️ KernelSU-Next LKM Loaded<br/>(Daily-Driver Root Active)"]
    F -->|"Optional: kexec handover"| G["⚙️ deploy.sh + kexec_dtb_patch<br/>(Carves Gunyah Stage-2 Holes)"]
    G --> H["🚀 kexec -e -> 5.4.229-xperia-kexec"]
    H --> I["💻 BusyBox Root Shell<br/>(USB Serial + NCM Ethernet)"]
    H --> J["🤖 LineageOS 20.0 GSI<br/>(Pinned Internal UFS or USB-NBD)"]
```

<details>
<summary><b>🔬 Technical Highlights Under the Hood (Click to Expand)</b></summary>

1. **Dynamic KASLR Symbol Rebasing (`kspatch` / `resolve_symbols.py`):** Leaks the live kernel `text_base` via hardware perf counters and patches 34 unexported symbols (`do_mount`, `selinux_state`, `task_work_add`, etc.) from `SHN_UNDEF` to `SHN_ABS` before `insmod`.
2. **Live Gunyah Stage-2 Carving (`kexec_dtb_patch`):** Snapshots `/proc/kexec_secure_pages` (exposed by `kexec_mod_arm64.ko`), carves 2 MB-aligned hypervisor-locked holes out of `/memory`, disables `qcom,ion-heap@14`, and puts Stock display DMA to sleep before `kexec -e`.
3. **Zero-Write UFS Isolation (`f2fs_pin_check` + `dm_setup`):** Reads the ephemeral `dm-default-key` wrapped key from `/proc/kexec_dm_key` into a RAM-only `tmpfs` overlay and mounts F2FS-pinned images inside `/data/kexec_gsi/`, while kernel-locking physical `/dev/sd*` partitions read-only (`BLKROSET=1`).
4. **PureSoft KeyMint RAM Patch:** Patches `libkm_compat.so` in RAM so KeyMint falls back to software KeyMint without touching TrustZone/QSEE.

</details>

---

## ⚡ Quick Start

Everything is driven by **4 root scripts** — binaries are automatically fetched from [GitHub Releases (`latest`)](../../releases/latest):

| Step | Command | Purpose |
| :---: | :--- | :--- |
| **1** | `bash root.sh` | Obtain temp root & load **KernelSU-Next** over USB ADB |
| **2** | `bash deploy.sh` | Push `kexec` LKMs, tools, DTB, & `Image.xperia` to `/data/kexec/` |
| **3** | `bash boot.sh --shell --stage-only` | Dry-run DTB carving & RAM staging check (no reboot) |
| **4** | `bash boot.sh --shell` | Execute `kexec -e` -> **5.4.229** kernel + BusyBox USB shell |

---

## 🛡️ Root on Stock Android 13

<details open>
<summary><b>Option A — On-Device 1-Click APK (No PC needed after setup)</b></summary>

1. Install **[Shizuku](https://shizuku.rikka.app/)**, **[ReSukiSU](https://github.com/resukisu/resukisu/releases)**, and `app-arm64-v8a-release.apk` from [GitHub Releases](../../releases/latest).
2. Start Shizuku via **Wireless Debugging**.
3. Open **SOG05 Root**, grant Shizuku permission, and tap **One-click root**.

</details>

<details>
<summary><b>Option B — PC over USB ADB</b></summary>

```bash
bash root.sh
```
*If the probabilistic exploit misses or triggers a reboot, wait ~30 s after Stock Android finishes booting and run `bash root.sh` again.*

</details>

---

## 🚀 Booting a Custom Kernel (`kexec`)

```bash
# Deploy release binaries & 5.4.229 Image.xperia (pass --kernel /path/to/Image for your own build)
bash deploy.sh

# Dry-run stage in RAM (verifies DTB holes and SEC_MD5 without rebooting)
bash boot.sh --shell --stage-only

# Boot into BusyBox shell over USB Serial (/dev/ttyACM* / COMx) + NCM Ethernet (192.168.7.2)
bash boot.sh --shell

# Optional: 22s diagnostic boot (auto-resets to Stock with /sys/fs/pstore/console-ramoops-0)
bash boot.sh --shell --diag
```

---

## 🤖 Booting LineageOS 20.0 (Experimental)

<details>
<summary><b>Option A — Untethered Internal UFS Boot (<code>--ufs</code>, No PC needed after setup)</b></summary>

1. Grab a **LineageOS 20.0 `arm64_bvN`** GSI (`system.img`, raw ext4) and generate virtual `userdata.img` + `metadata.img` (+ `persist.img`):
   ```bash
   bash kexec/launcher/prep_gsi_tools.sh /path/to/gsi
   ```
   *(Optional `system_ext.img` and `product.img` are also detected and mounted automatically if present.)*
2. Push & F2FS-pin images into `/data/kexec_gsi/` (requires ≥ 10 GiB free on `/data`):
   ```bash
   bash deploy.sh --gsi-dir /path/to/gsi --stage-ufs
   ```
3. Boot hands-free from PC or directly from Termux on the phone:
   ```bash
   bash boot.sh --ufs
   # Or untethered in Termux:
   su -c '/data/kexec/boot_kexec.sh --ufs --boot'
   ```
   *(Add `--hold` to pause in the USB debug shell before `switch_root`.)*

</details>

<details>
<summary><b>Option B — PC USB-NBD Streaming (<code>--android</code>)</b></summary>

```bash
# 1. Start NBD server on PC
python3 kexec/host/nbd_server.py --dir /path/to/gsi

# 2. Optional live /dev/kmsg capture
python3 kexec/host/kmsg_receiver.py

# 3. Boot guest Android, then run `touch /dev/.kexec_go` on telnet 192.168.7.2:2323
bash boot.sh --android
```

</details>

<details>
<summary><b>🛠️ Rebuilding Components from Source (Linux / WSL2)</b></summary>

```bash
bash build.sh                           # Rebuild kexec LKMs, tools & both initrds
bash build.sh --with-kernel             # Also compile 5.4.229 guest kernel (Image.xperia)

# Individual component builders:
bash kexec/mod/build.sh
bash kexec/launcher/build_dtb_patch.sh
bash kexec/launcher/build_initrd_android.sh
bash kexec/launcher/build_initrd_shell.sh
bash kexec/kernel/build.sh
```

</details>

---

## 📊 Hardware Status

| Subsystem | Stock + KernelSU | `kexec` LineageOS 20.0 | Notes |
| :--- | :---: | :---: | :--- |
| **120 Hz OLED Display (`1080×2520`)** | ✅ | ✅ | `modeId=2` persists across boots |
| **Touchscreen (`sec_ts`)** | ✅ | ✅ | ~98 ms wake (`gpi.c` teardown patch) |
| **Wi-Fi (`wlan0`)** | ✅ | ✅ | Connects normally |
| **USB MTP & ADB** | ✅ | ✅ | Native `ffs.mtp` + `ffs.adb` in `--ufs` |
| **Vibration & Notification LED** | ✅ | ✅ | Working |
| **Camera** | ✅ | ❌ | CDSP & Camera HAL masked on warm kexec |
| **Modem / Calls / Cellular Data** | ✅ | ❌ | `smp2p` warm-kexec `stop_ack` + EFS blocked by Gunyah |
| **Audio (Speaker / Mic / 3.5 mm)** | ✅ | ❌ | Blocked on ADSP pass-#1 SMP2P handshake |
| **Battery Gauge / Readings** | ✅ | ❌ | Blocked on ADSP `pmic_glink` SMP2P race |
| **Fingerprint / HW Keystore** | ✅ | ❌ | QSEE masked; PureSoft KeyMint RAM patch active |
| **Bluetooth / NFC / GPS / Sensors / SD** | ✅ | ❓ | Untested in guest Android |

---

## 📁 Project Layout

```text
xper5/
├── root.sh                     # [1] Temp root + KernelSU-Next loader over ADB
├── build.sh                    # [2] Rebuild kexec LKMs, tools, initrds & guest kernel
├── deploy.sh                   # [3] Deploy /data/kexec/ (+ optional --gsi-dir F2FS pinning)
├── boot.sh                     # [4] Stage or boot guest kernel / OS via kexec -e
│
├── kexec/
│   ├── mod/                    # ARM64 kexec LKM (j4nn-kexec-mod) & loader
│   ├── kernel/                 # Guest 5.4 warm-kexec patch, config helper & builder
│   ├── launcher/               # boot_kexec.sh, C helpers (src/), initrds & builders
│   └── host/                   # PC helpers: nbd_server.py, kmsg_receiver.py, telnet_exec.py
├── root/
│   ├── exploit/                # GhostLock exploit C sources & deploy_sog05.sh
│   ├── apk/                    # Standalone 1-Click Shizuku Root Android app
│   ├── kspatch/                # On-device ARM64 ELF symbol rebaser
│   └── ksu/                    # KernelSU loader, patcher & symbol resolver
├── device/sog05-5.4.210/       # Stock DTB, kallsyms.gz, kernel_config, kheaders, Module.symvers
└── legacy/                     # Original v1 kexec, GhostBoot/GhostDisplay, & DSU scripts
```

---

## 🙏 Credits

This project stands on the shoulders of incredible open-source work:

- **[Ultra119](https://github.com/Ultra119/xper5)** — For the huge `kexec-debug` overhaul that turned `xper5` into a working, boots-to-desktop ARM64 `kexec` platform: Gunyah Stage-2 memory hole carving (`kexec_dtb_patch` & `/proc/kexec_secure_pages`), Gunyah WDT / `VBAR_EL1` / PMIC warm-reset handover, `5.4.229` warm-kexec guest kernel patches, PureSoft KeyMint RAM patch, untethered HWKM `dm-default-key` + FIEMAP (`f2fs_pin_check` / `dm_setup`) internal-UFS boot, USB-NBD streaming, unified 4-script workflow, and the rolling CI release pipeline.
- **[Afaqraza12](https://github.com/Afaqraza12/xper5)** — Original `xper5` creator: GhostLock temporary root pipeline, KernelSU-Next LKM loader & symbol resolution (`kspatch` / `resolve_symbols.py`), 1-Click Shizuku root APK, GhostBoot/DSU scripts, and initial Xperia 5 III `kexec` bundle.
- **[j4nn](https://github.com/j4nn/kexec-mod) & Fabian Mastenbroek** — `kexec_mod` / ARM64 `kexec` loadable kernel module and `redir.so`.
- **[Skyler1n](https://github.com/Skyler1n/android_kernel_sony_sm8350)** — Sony Xperia SM8350 Android 13 kernel tree base.
- **[KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next)** & **[ReSukiSU](https://github.com/resukisu/resukisu)** — Kernel-level root framework and Android superuser manager.
- **[Andy Yan (`AndyCGYan`)](https://github.com/AndyCGYan)** — LineageOS 20.0 `arm64_bvN` GSI builds.

---

<div align="center">

**Released under [GNU GPL v2.0](LICENSE)** • *Built for the locked-bootloader Sony Xperia 5 III community*

</div>

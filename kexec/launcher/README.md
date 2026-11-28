# kexec/launcher

On-device launcher (`boot_kexec.sh`), C helper sources (`src/`), initrd sources (`initrd/`), and component build scripts for the Xperia 5 III `kexec` platform. End-user quick start is in the root [README.md](../../README.md).

## Layout

```text
kexec/launcher/
├── boot_kexec.sh             # On-device kexec launcher (/data/kexec/boot_kexec.sh)
├── build_busybox.sh          # -> prebuilt/kexec/busybox (static ARM64 BusyBox)
├── build_dtb_patch.sh        # -> prebuilt/kexec/kexec_dtb_patch
├── build_initrd_android.sh   # -> prebuilt/kexec/{f2fs_pin_check, initrd_android.img}
├── build_initrd_shell.sh     # -> prebuilt/kexec/initrd_shell.img
├── prep_gsi_tools.sh         # Creates empty ext4 userdata/metadata/persist images on PC
├── src/
│   ├── kexec_dtb_patch.c     # Carves 2 MB-aligned Gunyah Stage-2 secure holes out of /memory
│   ├── f2fs_pin_check.c      # Pins & verifies ext4 images on Stock F2FS (FIEMAP) for --ufs boot
│   ├── dm_setup.c            # Minimal DM ioctl (v4.41.0) tool for HWKM dm-default-key + dm-linear
│   ├── nbd_client.c          # Minimal NBD client for PC USB-NBD (--android) boot
│   └── dm_linear.c           # Early single-extent prototype (superseded by dm_setup.c)
└── initrd/
    ├── init_android.sh       # Guest PID 1 initramfs script for Android GSI boot
    ├── init_shell.sh         # Guest PID 1 initramfs script for minimal USB-serial BusyBox shell
    ├── fstab.ufs             # First-stage fstab for untethered internal-UFS boot
    └── fstab.nbd             # First-stage fstab for PC USB-NBD boot
```

## Rebuilding

Prerequisites (Linux / WSL2): `gcc-aarch64-linux-gnu`, `cpio`, `gzip`, and Clang 11 (for `kexec/mod/` and `kexec/kernel/`).

```bash
# Rebuild all kexec components (runs every component's build script):
bash build.sh [--with-kernel]

# Or rebuild a single launcher component:
bash kexec/launcher/build_dtb_patch.sh
bash kexec/launcher/build_initrd_android.sh
bash kexec/launcher/build_initrd_shell.sh
```

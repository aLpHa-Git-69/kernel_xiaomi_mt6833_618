# Moonstone Kernel (Linux 6.18) — Xiaomi camellia (MT6833)

Linux 6.18 kernel bringup for **Xiaomi Redmi Note 10 5G / POCO M3 Pro 5G** (`camellia` / `camellian`, MediaTek Dimensity 700 / MT6833).

## Overview

- **Kernel version**: Linux 6.18 (`6.18.70-Moonstone`)
- **Platform**: MediaTek MT6833 (`arm64`)
- **Boot layout**: Boot header v2 (`Image.gz` + merged `mt6833.dtb`/`camellia.dtbo` + ramdisk modules) with `system_dlkm` and `vendor_dlkm` (ext4)
- **Based on**: Android 17 Common Kernel / MT6833 6.18 tree (`gilt_kernel_xiaomi_gold`) with `camellia` board support ported from `kernel_xiaomi_mt6833_66`

## Building

```bash
# Compile kernel image and modules
bash camellia/build.sh

# Stage LineageOS DLKM prebuilts, ext4 DLKM images, and AnyKernel3 zip
bash camellia/stage.sh
```

GitHub Actions (`.github/workflows/build-moonstone-618.yml`) runs the same pipeline and publishes:

- `Moonstone-6.18-camellia-AnyKernel3` — flashable zip (patches `boot` + flashes `system_dlkm`/`vendor_dlkm`)
- `Moonstone-6.18-camellia-dlkm-images` — raw ext4 `system_dlkm.img` & `vendor_dlkm.img` for `fastbootd`
- `device_xiaomi_camellia-kernel` — prebuilt tree (`Image.gz`, `dtb/mt6833.dtb`, `ramdisk/`, `system_dlkm/`, `vendor_dlkm/`, `kernel-uapi-headers.tar.gz`)

## License

GNU General Public License v2.0 — see [COPYING](COPYING).

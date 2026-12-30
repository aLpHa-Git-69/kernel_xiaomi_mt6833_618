#!/bin/bash
# Fast single-stage Moonstone 6.18 build script for Xiaomi camellia (MT6833)
set -euo pipefail

R="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$R/out}"
KO="$OUT/build"
LOGS="$OUT/logs"
JOBS="${JOBS:-$(( $(nproc) * 2 ))}"

mkdir -p "$KO" "$LOGS"

MAKE_ARGS=(
  -C "$R"
  O="$KO"
  ARCH=arm64
  LLVM=1
  LLVM_IAS=1
  HOSTCC=clang
  CROSS_COMPILE=aarch64-linux-gnu-
  LOCALVERSION=""
  KCFLAGS="-D__ANDROID_COMMON_KERNEL__"
  SKIP_BTF_MODULES=1
  CONFIG_MODULE_SCMVERSION=
)

if [ "${USE_CCACHE:-1}" = "1" ] && command -v ccache >/dev/null 2>&1; then
  MAKE_ARGS+=("CC=ccache clang")
fi

# 1. Merge GKI base + MTK K66 + MT6833 overlay + camellia Moonstone fragment
cp "$R/arch/arm64/configs/gki_defconfig" "$KO/.config"
for frag in mgk_64_k66.config mt6833_overlay.config camellia.config; do
  (cd "$KO" && ARCH=arm64 SRCARCH=arm64 \
    "$R/scripts/kconfig/merge_config.sh" -m -O "$KO" "$KO/.config" "$R/kernel/configs/$frag") \
    >> "$LOGS/config.log" 2>&1
done

# Trim unrelated SoC clocks, panels, and DEVAPC drivers to minimize compile time
for sym in $(grep -oE '^CONFIG_(DRM_PANEL_[A-Z0-9_]+|COMMON_CLK_MT6(761|768|781|853|877|879|886|893|895|897|899|983|985|989|991)[A-Z0-9_]*|DEVAPC_MT6(761|768|781|853|877|879|886|893|895|897|899|983|985|989|991))=' "$KO/.config" \
    | sed 's/^CONFIG_//; s/=$//' \
    | grep -vE '^DRM_PANEL_(CAMELLIA|BRIDGE|ORIENTATION_QUIRKS)$'); do
  "$R/scripts/config" --file "$KO/.config" -d "$sym"
done

# Re-assert camellia critical flags after trimming
"$R/scripts/config" --file "$KO/.config" \
  -m DRM_PANEL_CAMELLIA \
  -e MACH_CAMERA_MT6833 \
  -m MTK_IMGSENSOR_ISP6S_MON \
  -m MTK_CAM_CAL_ISP6S_MON \
  -m DEVAPC_MT6833 \
  -d DEVAPC_MT6765 \
  -d MTK_MDP_DUMMY \
  -d MTK_LOW_POWER_MODULE \
  -d TRUSTONIC_TEE_SUPPORT \
  -d TRUSTONIC_TRUSTED_UI \
  -m MICROTRUST_TEE_SUPPORT \
  -m MICROTRUST_TZ_DRIVER \
  --set-str MICROTRUST_TEE_VERSION "400" \
  -m NFC_CHIP_SUPPORT \
  -m NFC_ST21NFC \
  -m DEVICE_MODULES_VIDEO_MEDIATEK_VCODEC \
  -m VIDEO_MEDIATEK_VCU \
  -e VIDEO_MEDIATEK_VCODEC_V1 \
  -d VIDEO_MEDIATEK_VCODEC_V2 \
  -d RUST \
  -d WERROR \
  -d DEBUG_INFO \
  -d DEBUG_INFO_DWARF5 \
  -d DEBUG_INFO_COMPRESSED_ZSTD \
  -d DEBUG_INFO_BTF \
  -e DEBUG_INFO_NONE \
  -d LTO_CLANG_THIN \
  -d LTO_CLANG_FULL \
  -e LTO_NONE \
  -d CFI_CLANG \
  -d CFI \
  -d MODVERSIONS \
  -d GENDWARFKSYMS \
  -d KUNIT \
  -d KVM \
  -d PCI \
  -d VIRTIO_MENU \
  -d ETHERNET \
  -d LOCALVERSION_AUTO \
  -d MODULE_SCMVERSION \
  -d MODULE_SIG \
  -d MODULE_SIG_ALL \
  -d MODULE_SIG_FORCE \
  --set-str MODULE_SIG_KEY "certs/signing_key.pem" \
  -e MODULE_FORCE_LOAD \
  --set-str LOCALVERSION "-Moonstone"

make "${MAKE_ARGS[@]}" olddefconfig >> "$LOGS/config.log" 2>&1

KREL="$(make "${MAKE_ARGS[@]}" --no-print-directory -s kernelrelease)"
echo "$KREL" > "$KO/kernel.release.lock"
echo "=== Building Moonstone kernel: $KREL (jobs=$JOBS) ==="

start=$(date +%s)
rc=0
make "${MAKE_ARGS[@]}" -k -j"$JOBS" Image.gz modules 2>&1 | tee "$LOGS/build.log" || rc=$?
elapsed=$(( $(date +%s) - start ))
echo "=== Kernel + modules build finished in ${elapsed}s (rc=$rc) ==="

if [ "${USE_CCACHE:-1}" = "1" ] && command -v ccache >/dev/null 2>&1; then
  ccache -s || true
fi

if [ "$rc" -ne 0 ]; then
  echo "=== Top compiler errors ===" >&2
  grep -m 30 -E '(^| )error:' "$LOGS/build.log" >&2 || true
  exit "$rc"
fi

echo "Kernel Image.gz: $(ls -lh "$KO/arch/arm64/boot/Image.gz")"
echo "Built .ko count: $(find "$KO" -name '*.ko' | wc -l)"

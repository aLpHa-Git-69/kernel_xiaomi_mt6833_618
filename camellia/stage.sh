#!/bin/bash
# Stage Moonstone 6.18 outputs for camellia:
#  1) LineageOS 23.2 DLKM prebuilts (out/camellia-kernel/)
#  2) Flashable ext4 system_dlkm.img & vendor_dlkm.img (out/images/)
#  3) Flashable AnyKernel3 zip (out/Moonstone-6.18-camellia-AnyKernel3.zip)
set -euo pipefail

R="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-$R/out}"
KO="$OUT/build"
STAGE_OUT="${STAGE_OUT:-$OUT/camellia-kernel}"
IMG_OUT="$OUT/images"
W="$OUT/stage-work"
LOGS="$OUT/logs"

REL="$(<"$KO/include/config/kernel.release")"
echo "=== Staging Moonstone release: $REL ==="

rm -rf "$W" "$STAGE_OUT" "$IMG_OUT"
mkdir -p "$W/all/lib/modules/$REL" "$W/dtb" "$LOGS" \
         "$STAGE_OUT/dtb" "$STAGE_OUT/ramdisk" "$STAGE_OUT/system_dlkm" "$STAGE_OUT/vendor_dlkm" \
         "$IMG_OUT"

# 1. Build merged mt6833.dtb + camellia.dtbo
D="$R/arch/arm64/boot/dts/mediatek"
DI=(
  -I "$R/scripts/dtc/include-prefixes"
  -I "$D/mtk"
  -I "$R/include/mtk"
  -I "$R/include"
  -I "$R/arch/arm64/boot/dts"
  -I "$D"
)
clang -E -nostdinc "${DI[@]}" -undef -D__DTS__ -x assembler-with-cpp \
  -o "$W/dtb/mt6833.pre.dts" "$D/mt6833.dts" 2>&1 | tee "$LOGS/dtb.log"
clang -E -nostdinc "${DI[@]}" -undef -D__DTS__ -x assembler-with-cpp \
  -o "$W/dtb/camellia.pre.dts" "$D/camellia.dts" 2>&1 | tee -a "$LOGS/dtb.log"
"$KO/scripts/dtc/dtc" -q -@ -I dts -O dtb -o "$W/dtb/mt6833.dtb" "$W/dtb/mt6833.pre.dts" 2>&1 | tee -a "$LOGS/dtb.log"
"$KO/scripts/dtc/dtc" -q -@ -I dts -O dtb -o "$W/dtb/camellia.dtbo" "$W/dtb/camellia.pre.dts" 2>&1 | tee -a "$LOGS/dtb.log"
fdtoverlay -i "$W/dtb/mt6833.dtb" -o "$STAGE_OUT/dtb/mt6833.dtb" "$W/dtb/camellia.dtbo" 2>&1 | tee -a "$LOGS/dtb.log"
echo "Merged DTB size: $(stat -c%s "$STAGE_OUT/dtb/mt6833.dtb") bytes"

# 2. Copy Image.gz and export UAPI headers
cp "$KO/arch/arm64/boot/Image.gz" "$STAGE_OUT/Image.gz"
make -C "$R" O="$KO" ARCH=arm64 INSTALL_HDR_PATH="$W/uapi/usr" headers_install > /dev/null
tar -czf "$STAGE_OUT/kernel-uapi-headers.tar.gz" -C "$W/uapi" usr

# 3. Collect and strip all built .ko modules
M_ALL="$W/all/lib/modules/$REL"
find -H "$KO" -name '*.ko' -print0 | while IFS= read -r -d '' ko; do
  llvm-strip --strip-debug -o "$M_ALL/$(basename "$ko")" "$ko"
done
# Compatibility alias if timer-mediatek built as timer-mediatek-mtk.ko
if [ -f "$M_ALL/timer-mediatek-mtk.ko" ] && [ ! -f "$M_ALL/timer-mediatek.ko" ]; then
  cp "$M_ALL/timer-mediatek-mtk.ko" "$M_ALL/timer-mediatek.ko"
fi
echo "Total stripped .ko modules: $(ls "$M_ALL"/*.ko | wc -l)"

# 4. Run depmod, check unknown symbols & AArch64 GOT/TLS relocations
cp "$KO/modules.builtin" "$M_ALL/modules.builtin"
touch "$M_ALL/modules.order" "$M_ALL/modules.builtin.modinfo"
depmod -b "$W/all" "$REL"
depmod -e -F "$KO/System.map" -b "$W/all" "$REL" 2> "$LOGS/depmod-check.log" || true
if grep -q 'unknown symbol' "$LOGS/depmod-check.log"; then
  echo "WARNING: depmod reported unknown symbols (checking whether in required camellia set):"
  head -n 40 "$LOGS/depmod-check.log"
fi

# 5. Partition modules into ramdisk, vendor_dlkm, and system_dlkm with dependency-safe ordering
python3 - "$M_ALL" "$KO/modules.builtin" \
          "$R/camellia/ramdisk-modules-boot.txt" \
          "$R/camellia/vendor_dlkm-modules.txt" \
          "$STAGE_OUT" "$W/partition" "$LOGS/depmod-check.log" <<'PY'
import pathlib, shutil, subprocess, sys

m_all = pathlib.Path(sys.argv[1])
builtin_path = pathlib.Path(sys.argv[2])
ramdisk_list_p = pathlib.Path(sys.argv[3])
vendor_list_p = pathlib.Path(sys.argv[4])
stage_out = pathlib.Path(sys.argv[5])
part_work = pathlib.Path(sys.argv[6])
depmod_log = pathlib.Path(sys.argv[7])
part_work.mkdir(parents=True, exist_ok=True)

builtins = {pathlib.Path(l.strip()).name for l in builtin_path.read_text().splitlines() if l.strip()}
present = {p.name for p in m_all.glob('*.ko')}

norm = lambda s: s.replace('-', '_')
dep = {}
for line in (m_all / 'modules.dep').read_text().splitlines():
    k, v = line.split(':', 1)
    k = pathlib.Path(k.strip()).name
    dep[k] = [pathlib.Path(x.strip()).name for x in v.split() if x.strip()]

byname = {norm(pathlib.Path(m).stem): m for m in present}
pre = {}
if (m_all / 'modules.softdep').exists():
    for line in (m_all / 'modules.softdep').read_text().splitlines():
        w = line.split()
        if len(w) > 3 and w[0] == 'softdep' and 'pre:' in w:
            s = w.index('pre:') + 1
            e = w.index('post:') if 'post:' in w else len(w)
            pre.setdefault(norm(w[1]), []).extend(map(norm, w[s:e]))

# Display panels & backlight/bias must load before mediatek-drm
for name in byname:
    if name.startswith(('panel_', 'camellia_')) and name not in ('camellia_aw87559', 'camellia_fs1815', 'camellia_goodix_fp', 'camellia_main_lens', 'camellia_cpumaxfreq'):
        pre.setdefault('mediatek_drm', []).append(name)
# Speaker amps must load before sound card
for spk in ('camellia_aw87559', 'camellia_fs1815'):
    if spk in byname:
        pre.setdefault('mt6833_mt6359p', []).append(spk)
if 'mtk_lpm_plat_v1_legacy' in byname:
    pre.setdefault('timer_mediatek', []).append('mtk_lpm_plat_v1_legacy')

def read_list(p):
    return [l.strip() for l in p.read_text().splitlines() if l.strip() and not l.startswith('#')]

# Map renamed modules between 6.6 and 6.18 if any
ALIASES = {
    'mtk-lpm-dbg-common-v1-legacy.ko': ['mtk-lpm-dbg-common-v1.ko', 'mtk-lpm-dbg-common-v1-legacy.ko'],
    'mtk-lpm-dbg-mt6833-legacy.ko': ['mtk-lpm-dbg-mt6833.ko', 'mtk-lpm-dbg-mt6833-legacy.ko'],
    'mtk-lpm-plat-v1-legacy.ko': ['mtk-lpm-plat-v1.ko', 'mtk-lpm-plat-v1-legacy.ko'],
    'mali_kbase_mt6833_r49.ko': ['mali_kbase_mt6833_r49.ko', 'mali_kbase_mt6833.ko', 'mali_kbase.ko'],
    'gps_drv.ko': ['gps_drv_stp.ko', 'gps_drv.ko'],
}

def resolve_name(ko):
    if ko in present:
        return ko
    for cand in ALIASES.get(ko, []):
        if cand in present:
            return cand
    # Try hyphen/underscore variant
    alt = ko.replace('-', '_') if '-' in ko else ko.replace('_', '-')
    if alt in present:
        return alt
    return None

def collect_seeds(req_list, label):
    seeds, skipped_builtin, missing = [], [], []
    for ko in req_list:
        r = resolve_name(ko)
        if r:
            if r not in seeds:
                seeds.append(r)
        elif ko in builtins or ko.replace('-', '_') in builtins or ko.replace('_', '-') in builtins:
            skipped_builtin.append(ko)
        else:
            missing.append(ko)
    print(f"[{label}] seeds={len(seeds)}, builtin={len(skipped_builtin)}, missing={len(missing)}")
    if skipped_builtin:
        print(f"  built-in ({label}): {skipped_builtin}")
    if missing:
        print(f"  missing ({label}): {missing}")
    return seeds, missing

ram_seeds, ram_missing = collect_seeds(read_list(ramdisk_list_p), "ramdisk")
ven_seeds, ven_missing = collect_seeds(read_list(vendor_list_p), "vendor_dlkm")

# Critical must-have camellia modules (fail build if any of these are missing)
CRITICAL = [
    'camellia-lcm-bias.ko',
    'panel-ft8722-tianma-fhdp-dsi-vdo-90hz.ko',
    'panel-nt36672c-tianma-fhdp-dsi-vdo-90hz.ko',
    'camellia-ft8722-ts.ko',
    'camellia-nt36672c-ts.ko',
    'camellia-xiaomi-touch.ko',
    'camellia-ktd3136.ko',
    'camellia-lm3697-bl.ko',
    'camellia_aw87559.ko',
    'camellia_fs1815.ko',
    'mt6833-mt6359p.ko',
    'snd-soc-mt6359.ko',
    'snd-soc-mt6833-afe.ko',
    'mediatek-drm.ko',
    'ufs-mediatek-mod.ko',
    'mtk-mmc.ko',
    'clk-mt6833.ko',
    'pinctrl-mt6833.ko',
    'mt6360-core.ko',
    'mt6360_pmu_chg.ko',
    'isee.ko',
]
crit_missing = [m for m in CRITICAL if resolve_name(m) is None and m not in builtins]
if crit_missing:
    print(f"ERROR: critical camellia modules missing: {crit_missing}", file=sys.stderr)
    sys.exit(1)

# Close ramdisk set under transitive dependencies
ramdisk_set = set()
q = list(ram_seeds)
while q:
    m = q.pop(0)
    if m in ramdisk_set or m not in present:
        continue
    ramdisk_set.add(m)
    for d in dep.get(m, []):
        if d not in ramdisk_set and d in present:
            q.append(d)

# Close vendor_dlkm set under dependencies not already in ramdisk
vendor_set = set()
q = [m for m in ven_seeds if m not in ramdisk_set]
while q:
    m = q.pop(0)
    if m in vendor_set or m in ramdisk_set or m not in present:
        continue
    vendor_set.add(m)
    for d in dep.get(m, []):
        if d not in vendor_set and d not in ramdisk_set and d in present:
            q.append(d)

# Remaining non-MTK generic modules go to system_dlkm
GKI_AUTOLOAD = {
    'zsmalloc.ko', 'zram.ko', 'rfkill.ko', 'cfg80211.ko',
    'kfifo_buf.ko', 'industrialio-triggered-buffer.ko', 'v4l2-flash-led-class.ko',
}
sys_dlkm_set = set()
for m in present:
    if m in ramdisk_set or m in vendor_set:
        continue
    sys_dlkm_set.add(m)

ON_DEMAND_CONNECTIVITY = {
    'wmt_drv.ko', 'wmt_chrdev_wifi.ko', 'wlan_drv_gen4m_6833.ko',
    'bt_drv_connac1x.ko', 'gps_drv.ko', 'gps_drv_stp.ko', 'fmradio_drv_mt6631_6635.ko',
}

EARLY = '''clk-common clk-mt6833 clk-fmeter-mt6833 clk-mt6833-bus clk-mt6833-i2c
clk-mt6833-mmsys clk-mt6833-img clk-mt6833-cam clk-mt6833-vcodec clk-mt6833-mfgcfg
clk-mt6833-audiosys pinctrl-mtk-v2 pinctrl-mt6833 reset-ti-syscon mtk-scpsys-mt6833
mtk_wdt mtk-pmic-wrap spmi-mtk-pmif mtk-spmi-pmic mt6397 mt6359p-regulator
mt6315-regulator i2c-mt65xx mt6360-core mt6360-regulator mt635x-auxadc
nvmem_mtk-devinfo mtk_tinysys_ipi mtk-mbox mcupm sspm mtk-dvfsrc mtk-dvfsrc-start
ufs-mediatek-mod mtk-mmc'''.split()

def topo_order(subset, exclude_from_load=set()):
    order, seen = [], set()
    def visit(m):
        if m in seen or m not in subset:
            return
        seen.add(m)
        for p in pre.get(norm(pathlib.Path(m).stem), []):
            if p in byname and byname[p] in subset:
                visit(byname[p])
        for d in dep.get(m, []):
            if d in subset:
                visit(d)
        order.append(m)
    for e in EARLY:
        if norm(e) in byname and byname[norm(e)] in subset:
            visit(byname[norm(e)])
    for m in sorted(subset):
        visit(m)
    return [m for m in order if m not in exclude_from_load]

ramdisk_load = topo_order(ramdisk_set)
sys_dlkm_load = topo_order(sys_dlkm_set & GKI_AUTOLOAD)
vendor_load = topo_order(vendor_set, exclude_from_load=ON_DEMAND_CONNECTIVITY)

# Strict speaker-before-soundcard verification
for provider in ('camellia_aw87559.ko', 'camellia_fs1815.ko'):
    if provider in vendor_load and 'mt6833-mt6359p.ko' in vendor_load:
        if vendor_load.index(provider) >= vendor_load.index('mt6833-mt6359p.ko'):
            sys.exit(f'ERROR: {provider} ordered after mt6833-mt6359p.ko')

# Check that NO selected camellia module has unknown symbols
selected_all = ramdisk_set | vendor_set | (sys_dlkm_set & GKI_AUTOLOAD)
if depmod_log.exists():
    bad_syms = []
    for line in depmod_log.read_text().splitlines():
        if 'unknown symbol' in line:
            for m in selected_all:
                if f'/{m}' in line or f' {m}' in line:
                    bad_syms.append(line)
                    break
    if bad_syms:
        print("ERROR: selected modules have unknown symbols:", file=sys.stderr)
        for l in bad_syms[:30]:
            print(" ", l, file=sys.stderr)
        sys.exit(1)

# Check AArch64 unsupported GOT/TLS relocations on all selected modules
bad_relocs = (
    "R_AARCH64_ADR_GOT_PAGE",
    "R_AARCH64_LD64_GOT_LO12_NC",
    "R_AARCH64_LD64_GOT_PAGE_LO15",
    "R_AARCH64_LD64_GOTOFF_LO15",
    "R_AARCH64_TLSGD_",
    "R_AARCH64_TLSLD_",
    "R_AARCH64_TLSIE_",
)
reloc_hits = []
for m in sorted(selected_all):
    out = subprocess.check_output(["readelf", "-r", "-W", str(m_all / m)], text=True)
    for line in out.splitlines():
        if any(b in line for b in bad_relocs):
            reloc_hits.append((m, line.strip()))
            break
if reloc_hits:
    print(f"ERROR: unsupported AArch64 relocations in {len(reloc_hits)} modules:", file=sys.stderr)
    for m, l in reloc_hits[:20]:
        print(f"  {m}: {l}", file=sys.stderr)
    sys.exit(1)

for m in sorted(ramdisk_set):
    shutil.copy2(m_all / m, stage_out / 'ramdisk' / m)
(stage_out / 'modules.load.ramdisk').write_text('\n'.join(ramdisk_load) + '\n')

for m in sorted(sys_dlkm_set):
    shutil.copy2(m_all / m, stage_out / 'system_dlkm' / m)
(stage_out / 'modules.load.system_dlkm').write_text('\n'.join(sys_dlkm_load) + '\n')

for m in sorted(vendor_set):
    shutil.copy2(m_all / m, stage_out / 'vendor_dlkm' / m)
(stage_out / 'modules.load.vendor_dlkm').write_text('\n'.join(vendor_load) + '\n')

print(f"Staged ramdisk:     {len(ramdisk_set)} modules ({len(ramdisk_load)} in modules.load)")
print(f"Staged system_dlkm: {len(sys_dlkm_set)} modules ({len(sys_dlkm_load)} in modules.load)")
print(f"Staged vendor_dlkm: {len(vendor_set)} modules ({len(vendor_load)} in modules.load)")
PY

# Helper to generate depmod metadata & ext4 image for a DLKM partition
build_dlkm_fs() {
  local name="$1" src_dir="$2" load_file="$3" mount_prefix="$4" out_root="$5" out_img="$6" selinux_ctx="${7:-}" extra_dep_dir="${8:-}" extra_prefix="${9:-}"
  local dep_work="$W/dep_$name"
  rm -rf "$dep_work" "$out_root"
  mkdir -p "$dep_work/lib/modules/0.0" "$out_root/lib/modules"
  cp "$src_dir"/*.ko "$dep_work/lib/modules/0.0/" 2>/dev/null || true
  if [ -n "$extra_dep_dir" ]; then
    cp "$extra_dep_dir"/*.ko "$dep_work/lib/modules/0.0/" 2>/dev/null || true
  fi
  cp "$src_dir"/*.ko "$out_root/lib/modules/" 2>/dev/null || true
  cp "$KO/modules.builtin" "$dep_work/lib/modules/0.0/modules.builtin"
  touch "$dep_work/lib/modules/0.0"/modules.{order,builtin.modinfo}
  depmod -b "$dep_work" 0.0
  cp "$load_file" "$out_root/lib/modules/modules.load"
  python3 - "$dep_work/lib/modules/0.0" "$out_root/lib/modules" "$mount_prefix" "$src_dir" "$extra_prefix" <<'PY'
import pathlib, re, sys
dep_dir = pathlib.Path(sys.argv[1])
out_dir = pathlib.Path(sys.argv[2])
prefix = sys.argv[3]
own_mods = {p.name for p in pathlib.Path(sys.argv[4]).glob("*.ko")}
extra_prefix = sys.argv[5] or prefix
def map_mod(tok):
    name = pathlib.Path(tok).name
    pfx = prefix if name in own_mods else extra_prefix
    return f"{pfx}/{name}"
for fname in ("modules.dep", "modules.softdep", "modules.alias", "modules.devname"):
    src = dep_dir / fname
    if not src.exists():
        continue
    txt = src.read_text()
    if fname == "modules.dep":
        lines = []
        for line in txt.splitlines():
            lhs, rhs = line.split(":", 1)
            lhs_b = map_mod(lhs.strip())
            rhs_b = " ".join(map_mod(x.strip()) for x in rhs.split() if x.strip())
            lines.append(f"{lhs_b}: {rhs_b}".rstrip())
        txt = "\n".join(lines) + "\n"
    elif fname == "modules.softdep":
        txt = "\n".join(re.sub(r"\b(pre|post):(\S)", r"\1: \2", l) for l in txt.splitlines()) + "\n"
    (out_dir / fname).write_text(txt)
PY
  if [ -n "$out_img" ]; then
    if [ -n "$selinux_ctx" ]; then
      sudo chown -R 0:0 "$out_root"
      sudo python3 - "$out_root" "$selinux_ctx" <<'PY'
import os, sys
root, ctx = sys.argv[1], sys.argv[2].encode() + b"\x00"
for cur, dirs, files in os.walk(root):
    os.setxattr(cur, b"security.selinux", ctx)
    for f in files:
        os.setxattr(os.path.join(cur, f), b"security.selinux", ctx)
PY
    fi
    local kb size_mb
    kb=$(du -sk "$out_root" | awk '{print $1}')
    # Pad generously (+16MB, min 32MB) for ext4 journal/inodes/alignment before shrinking
    size_mb=$(( (kb / 1024) + 16 ))
    [ "$size_mb" -lt 32 ] && size_mb=32
    truncate -s "${size_mb}M" "$out_img"
    sudo mke2fs -q -t ext4 -L "$name" -b 4096 -O ^metadata_csum,^64bit -d "$out_root" "$out_img"
    sudo chown "$(id -u):$(id -g)" "$out_img"
    resize2fs -M "$out_img" >/dev/null 2>&1 || true
    e2fsck -fy "$out_img" >/dev/null 2>&1 || true
    echo "Built $out_img ($(ls -lh "$out_img" | awk '{print $5}'))"
    if [ -n "$selinux_ctx" ]; then
      debugfs -R "ea_list /lib/modules/modules.load" "$out_img" 2>/dev/null || true
    fi
  fi
}

# Build ramdisk module tree + SELinux-labeled ext4 system_dlkm.img & vendor_dlkm.img
# Live camellia layout: /system/lib/modules -> /system_dlkm/lib/modules, /vendor/lib/modules -> /vendor_dlkm/lib/modules
build_dlkm_fs "ramdisk" "$STAGE_OUT/ramdisk" "$STAGE_OUT/modules.load.ramdisk" "/lib/modules" "$W/ramdisk_fs" ""
build_dlkm_fs "system_dlkm" "$STAGE_OUT/system_dlkm" "$STAGE_OUT/modules.load.system_dlkm" "/system/lib/modules" "$W/system_dlkm_fs" "$IMG_OUT/system_dlkm.img" "u:object_r:system_dlkm_file:s0"
build_dlkm_fs "vendor_dlkm" "$STAGE_OUT/vendor_dlkm" "$STAGE_OUT/modules.load.vendor_dlkm" "/vendor/lib/modules" "$W/vendor_dlkm_fs" "$IMG_OUT/vendor_dlkm.img" "u:object_r:vendor_file:s0" "$STAGE_OUT/system_dlkm" "/system/lib/modules"

# 6. Write build-info.json
python3 - "$STAGE_OUT" "$REL" "$R" <<'PY'
import json, pathlib, subprocess, sys
stage_out, release, root = sys.argv[1:]
info = {
    'kernel_name': 'Moonstone',
    'kernel_release': release,
    'device': 'camellia (MT6833)',
    'source_commit': subprocess.check_output(['git', '-C', root, 'rev-parse', 'HEAD'], text=True).strip(),
    'layout': 'boot-v2 ramdisk + ext4 system_dlkm + ext4 vendor_dlkm',
}
pathlib.Path(stage_out, 'build-info.json').write_text(json.dumps(info, indent=2) + '\n')
print(json.dumps(info, indent=2))
PY

# 7. Package flashable AnyKernel3 zip (boot Image.gz + merged DTB + ramdisk modules + ext4 dlkm images)
AK="$W/AnyKernel3"
ANYKERNEL3_SHA="${ANYKERNEL3_SHA:-41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1}"
rm -rf "$AK"
for attempt in 1 2 3; do
  if git init -q "$AK" && \
     git -C "$AK" remote add origin https://github.com/osm0sis/AnyKernel3.git && \
     git -C "$AK" fetch --depth=1 origin "$ANYKERNEL3_SHA" && \
     git -C "$AK" checkout -q FETCH_HEAD; then
    break
  fi
  rm -rf "$AK"
  [ "$attempt" -lt 3 ] && sleep 5 || exit 1
done
rm -rf "$AK/.git" "$AK/.github" "$AK/README.md" "$AK/modules" "$AK/ramdisk"
cp "$STAGE_OUT/Image.gz" "$AK/Image.gz"
cp "$STAGE_OUT/dtb/mt6833.dtb" "$AK/dtb"
mkdir -p "$AK/ramdisk_modules"
cp "$W/ramdisk_fs/lib/modules/"* "$AK/ramdisk_modules/"
: > "$AK/ramdisk_modules/modules.options"
cp "$IMG_OUT/system_dlkm.img" "$AK/system_dlkm.img"
cp "$IMG_OUT/vendor_dlkm.img" "$AK/vendor_dlkm.img"
cp "$R/camellia/ak3/anykernel.sh" "$AK/anykernel.sh"
chmod 755 "$AK/anykernel.sh"

ZIP_NAME="Moonstone-${REL}-camellia-AnyKernel3.zip"
(cd "$AK" && zip -r9 "$OUT/$ZIP_NAME" . -x '*.git*') >/dev/null
echo "Packaged AnyKernel3 zip: $OUT/$ZIP_NAME ($(ls -lh "$OUT/$ZIP_NAME" | awk '{print $5}'))"

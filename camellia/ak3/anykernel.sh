### AnyKernel3 Ramdisk Mod Script — Moonstone 6.18 for Xiaomi camellia (MT6833)
## osm0sis @ xda-developers

properties() { '
kernel.string=Moonstone Kernel 6.18 (camellia / MT6833)
do.devicecheck=1
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=camellia
device.name2=camellian
supported.versions=15-17
supported.patchlevels=
supported.vendorpatchlevels=
'; }

boot_attributes() {
  set_perm_recursive 0 0 755 644 $RAMDISK/*;
  set_perm_recursive 0 0 750 750 $RAMDISK/init* $RAMDISK/sbin;
}

BLOCK=boot;
IS_SLOT_DEVICE=1;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

. tools/ak3-core.sh;

ui_print " ";
ui_print "   __  __                       _                   ";
ui_print "  |  \/  | ___   ___  _ __  ___| |_ ___  _ __   ___ ";
ui_print "  | |\/| |/ _ \ / _ \| '_ \/ __| __/ _ \| '_ \ / _ \\";
ui_print "  | |  | | (_) | (_) | | | \__ \ || (_) | | | |  __/";
ui_print "  |_|  |_|\___/ \___/|_| |_|___/\__\___/|_| |_|\___|";
ui_print " ";
ui_print "  Moonstone Linux 6.18 for Redmi Note 10 5G / POCO M3 Pro 5G";
ui_print " ";

flash_dlkm_partition() {
  local part="$1" img="$2" blk="" p
  [ -f "$img" ] || return 0;
  for p in \
    /dev/block/mapper/${part}${SLOT} \
    /dev/block/by-name/${part}${SLOT} \
    /dev/block/mapper/${part} \
    /dev/block/by-name/${part}; do
    if [ -e "$p" ]; then
      blk="$p";
      break;
    fi;
  done;
  if [ -z "$blk" ]; then
    ui_print " - Skipping ${part}${SLOT} (partition not mapped; flash ${part}.img in fastbootd)";
    return 0;
  fi;
  if grep -qE "[[:space:]]/${part}[[:space:]]" /proc/mounts 2>/dev/null; then
    umount -lf "/${part}" 2>/dev/null || {
      ui_print " ! /${part} is mounted read-only; flash ${part}.img in recovery or fastbootd";
      return 0;
    };
  fi;
  local img_sz blk_sz
  img_sz=$(wc -c < "$img")
  blk_sz=$(blockdev --getsize64 "$blk" 2>/dev/null || echo 0)
  if [ "$blk_sz" -gt 0 ] && [ "$img_sz" -gt "$blk_sz" ]; then
    ui_print " ! ${part}.img (${img_sz}B) > ${part}${SLOT} (${blk_sz}B); flash ${part}.img in fastbootd to resize";
    return 0;
  fi;
  ui_print " - Flashing ${part}${SLOT} -> $blk...";
  blockdev --setrw "$blk" 2>/dev/null || true;
  dd if="$img" of="$blk" bs=1048576 conv=fsync || \
    ui_print " ! Flashing ${part}${SLOT} failed; flash ${part}.img in fastbootd";
  sync;
}

# 1. Patch boot (header v2): Image.gz + merged DTB + first-stage ramdisk modules
dump_boot;

rm -rf "$RAMDISK/lib/modules";
mkdir -p "$RAMDISK/lib/modules";
cp -af "$AKHOME/ramdisk_modules/"* "$RAMDISK/lib/modules/";

patch_cmdline firmware_class.path firmware_class.path=/vendor/firmware;
patch_cmdline log_buf_len log_buf_len=2M;
patch_cmdline loglevel loglevel=8;
patch_cmdline ignore_loglevel ignore_loglevel;
patch_cmdline initcall_debug initcall_debug=1;
patch_cmdline printk.devkmsg printk.devkmsg=on;

write_boot;

# 2. Flash matching ext4 system_dlkm & vendor_dlkm images when available in recovery
flash_dlkm_partition system_dlkm "$AKHOME/system_dlkm.img";
flash_dlkm_partition vendor_dlkm "$AKHOME/vendor_dlkm.img";

ui_print " ";
ui_print " Moonstone 6.18 flash complete!";

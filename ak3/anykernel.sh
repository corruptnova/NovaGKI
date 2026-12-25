### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers
#
# NovaGKI's installer: AK3-GKID (ahmed-alnassif/AK3-GKID, branch gki-2.0, commit
# 82e7a449, 8 Sep 2026), osm0sis's AnyKernel3 set up for GKI kernels, with
# NovaGKI's banner, messages and KMI check. build.sh fills in the @...@ fields.
# shellcheck shell=sh

# A block of text for file_getprop to read, not code
# shellcheck disable=SC2289
properties() { '
kernel.string=@KERNEL_STRING@
do.devicecheck=0
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=
device.name2=
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; }


block=boot
is_slot_device=auto
ramdisk_compression=auto
patch_vbmeta_flag=auto
no_magisk_check=1

. tools/ak3-core.sh

kernel_supported=false
supported_kernel="@SUPPORTED_KERNEL@"
kernel_version=$(uname -r | awk -F '.' '{print $1"."$2}')
[[ "$kernel_version" == "$supported_kernel" ]] && kernel_supported=true

# The Linux version check above can't tell two KMIs on the same Linux version
# apart (android13-5.15 and android14-5.15, or android12-5.10 and
# android13-5.10). A GKI kernel's release names its KMI's Android number right
# after the version (5.15.149-android14-11-g...), and the phone's vendor modules
# are built for that KMI, so refuse a zip for a different one. The number after
# it is the KMI generation (android16-6 in 6.12.81-android16-6-g...): Google
# raises it when it breaks the KMI (android16-6.12 went from 6 to 7 at 6.12.97,
# changing most symbol CRCs), so refuse a zip for a different generation too.
# A kernel that doesn't report them (a NovaGKI build without STOCK_NAME, for
# example) can't be checked: allow it, and say so only where one Linux version
# has more than one NovaGKI zip (5.10 and 5.15: two KMIs; 6.12: two
# generations). On the others the Linux version check has already settled it.
# build.sh sets supported_kmi and supported_kmi_gen to the zip's KMI and KMI
# generation, or leaves them empty for a line without one.
supported_kmi="@ZIP_KMI@"
supported_kmi_gen="@ZIP_KMI_GEN@"
if $kernel_supported && [ -n "$supported_kmi" ]; then
  running_release=$(uname -r)
  running_kmi=$(echo "$running_release" | sed -n 's/^[0-9][0-9.]*-\(android[0-9][0-9]*\)-.*/\1/p')
  running_kmi_gen=$(echo "$running_release" | sed -n 's/^[0-9][0-9.]*-android[0-9][0-9]*-\([0-9][0-9]*\)-.*/\1/p')
  zip_kmi="$supported_kmi-$supported_kernel"
  [ -n "$supported_kmi_gen" ] && zip_kmi="$zip_kmi, KMI generation $supported_kmi_gen,"
  if [ -z "$running_kmi" ]; then
    case "$supported_kernel" in
      5.10|5.15|6.12)
        ui_print " " "  -> KMI: the running kernel's version ($running_release) doesn't name it," \
          "     so it can't be checked. Make sure this is the $zip_kmi zip for your phone." ;;
    esac
  elif [ "$running_kmi" != "$supported_kmi" ]; then
    kernel_supported=false
    ui_print " " "  -> This zip is for $supported_kmi-$supported_kernel kernels," \
      "     but this phone runs $running_kmi-$kernel_version ($running_release)." \
      "     Its vendor modules need a kernel built for $running_kmi-$kernel_version."
  elif [ -n "$supported_kmi_gen" ] && [ -n "$running_kmi_gen" ] && [ "$running_kmi_gen" != "$supported_kmi_gen" ]; then
    kernel_supported=false
    ui_print " " "  -> This zip is for $supported_kmi-$supported_kernel KMI generation $supported_kmi_gen," \
      "     but this phone runs generation $running_kmi_gen ($running_release)." \
      "     Its vendor modules need a kernel built for generation $running_kmi_gen" \
      "     (which zip that is: the KMI table in @KERNEL_NAME@'s README)."
  fi
fi

ui_print " " "  -> @KERNEL_NAME@ supported: $kernel_supported"
ui_print "Thank you for using @KERNEL_NAME@"
ui_print "Help and bug reports: @ISSUES_URL@"
$kernel_supported || abort "  -> Unsupported device, abort."

# Copy the boot image this replaces to /sdcard/@KERNEL_NAME@ (or next to the zip
# when /sdcard can't be written), named after its kernel, e.g.
# boot_a-5.15.149-android14-11-g...-ab12345.img, so the phone's own boot image
# can be flashed back. One copy per kernel: flashing @KERNEL_NAME@ again later
# keeps the stock copy. @KERNEL_NAME@'s own images aren't copied (its release zips
# have them). A failed backup doesn't stop the install.
backup_boot() {
  local release dir file

  # "Linux version %s" format strings come before the banner, so want a digit
  release=$(strings "$SPLITIMG/kernel" 2>/dev/null | grep -m 1 '^Linux version [0-9]' | cut -d' ' -f3)
  [ -n "$release" ] || release=$(grep -o -m 1 'Linux version [0-9][^ ]*' "$SPLITIMG/kernel" 2>/dev/null | cut -d' ' -f3)
  case "$release" in
    "")
      ui_print " " "  -> Boot backup: can't tell which kernel the boot image has, so it isn't backed up."
      return 0 ;;
    *-@KERNEL_NAME@-*)
      ui_print " " "  -> Boot backup: the boot image has a @KERNEL_NAME@ kernel ($release), not backed up."
      return 0 ;;
  esac
  # A STOCK_NAME build reports a stock release, and a copy named after it would
  # pass for the stock image. @KERNEL_NAME@'s BBRv3 gives it away: every line
  # has it, and no stock GKI kernel does.
  if strings "$SPLITIMG/kernel" 2>/dev/null | grep -qx bbr3; then
    ui_print " " "  -> Boot backup: the boot image has a @KERNEL_NAME@ kernel built with STOCK_NAME ($release), not backed up."
    return 0
  fi

  for dir in /sdcard/@KERNEL_NAME@ "$(dirname "$ZIPFILE")/@KERNEL_NAME@"; do
    case "$dir" in /sideload/*|/tmp/*) dir=""; continue ;; esac
    mkdir -p "$dir" 2>/dev/null && [ -w "$dir" ] && break
    dir=""
  done
  if [ -z "$dir" ]; then
    ui_print " " "  -> Boot backup: no storage to write it to, so it isn't backed up."
    return 0
  fi

  file="$dir/boot$SLOT-$(printf '%s' "$release" | tr -c 'A-Za-z0-9._+-' '_').img"
  if [ -f "$file" ]; then
    ui_print " " "  -> Boot backup: already there, $file"
  elif cp "$BOOTIMG" "$file.tmp" 2>/dev/null && mv "$file.tmp" "$file"; then
    ui_print " " "  -> Backed up the boot image ($release) to" "     $file"
  else
    rm -f "$file.tmp"
    ui_print " " "  -> Boot backup: couldn't write $file (storage full?), so it isn't backed up."
  fi
}

# no_magisk_check skips AnyKernel3's Magisk test, which sets magisk_patched, but
# its core script then still compares it with -eq: empty, that prints "ash: bad
# number". Not checked means not patched. (Don't write that script's file name in
# a comment: update-binary searches this file for it and expects one match.)
magisk_patched=0

split_boot
backup_boot
if [ -f "split_img/ramdisk.cpio" ]; then
    unpack_ramdisk
    write_boot
else
    flash_boot
fi

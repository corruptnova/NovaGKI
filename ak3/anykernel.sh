### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers
#
# NovaGKI's installer: AK3-GKID (ahmed-alnassif/AK3-GKID, branch gki-2.0, commit
# 82e7a449, 8 Sep 2026), osm0sis's AnyKernel3 set up for GKI kernels, with
# NovaGKI's banner, messages and KMI check. build.sh fills in the @...@ fields.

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
# are built for that KMI, so refuse a zip for a different one. A kernel that
# doesn't report it (a NovaGKI build, for example) can't be checked: allow it.
# build.sh sets supported_kmi to the zip's KMI, or leaves it empty for a line
# without one.
supported_kmi="@ZIP_KMI@"
if $kernel_supported && [ -n "$supported_kmi" ]; then
  running_release=$(uname -r)
  running_kmi=$(echo "$running_release" | sed -n 's/^[0-9][0-9.]*-\(android[0-9][0-9]*\)-.*/\1/p')
  if [ -z "$running_kmi" ]; then
    ui_print " " "  -> KMI: can't tell from the running kernel ($running_release)." \
      "     Make sure this is the $supported_kmi-$supported_kernel zip for your phone."
  elif [ "$running_kmi" != "$supported_kmi" ]; then
    kernel_supported=false
    ui_print " " "  -> This zip is for $supported_kmi-$supported_kernel kernels," \
      "     but this phone runs $running_kmi-$kernel_version ($running_release)." \
      "     Its vendor modules need a kernel built for $running_kmi-$kernel_version."
  fi
fi

ui_print " " "  -> @KERNEL_NAME@ supported: $kernel_supported"
ui_print "Thank you for using @KERNEL_NAME@"
ui_print "Help and bug reports: @ISSUES_URL@"
$kernel_supported || abort "  -> Unsupported device, abort."

split_boot
if [ -f "split_img/ramdisk.cpio" ]; then
    unpack_ramdisk
    write_boot
else
    flash_boot
fi

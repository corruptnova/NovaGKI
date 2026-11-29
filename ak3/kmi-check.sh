
# NovaGKI: the Linux version check above can't tell two KMIs on the same Linux
# version apart (android13-5.15 and android14-5.15, or android12-5.10 and
# android13-5.10). A GKI kernel's release names its KMI's Android number right
# after the version (5.15.149-android14-11-g...), and the phone's vendor modules
# are built for that KMI, so refuse a zip for a different one. A kernel that
# doesn't report it (a NovaGKI build, for example) can't be checked: allow it.
# build.sh sets supported_kmi to the zip's KMI and inserts this after the Linux
# version check.
supported_kmi="@ZIP_KMI@"
running_release=$(uname -r)
running_kmi=$(echo "$running_release" | sed -n 's/^[0-9][0-9.]*-\(android[0-9][0-9]*\)-.*/\1/p')
if $kernel_supported; then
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

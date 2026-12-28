#!/usr/bin/env bash

# GKI lines, keyed by the line's ID (GKI_LINE in build.sh): the Linux version
# for the first KMI on it (5.15 is android13-5.15), the KMI name for a later
# KMI on the same Linux version (android14-5.15), or genN-<version> for an
# older KMI generation of a line (gen6-6.12). Google raised android16-6.12 from
# KMI generation 6 to 7 at 6.12.97 and changed most symbol CRCs, so phones
# still on a generation 6 kernel (6.12.92 and older, such as Pixels on 6.12.81)
# need a generation 6 build: gen6-6.12 is built from Google's last generation 6
# GKI release branch. The Linux version is always the part after the last "-".
declare -A ANDROID_RELEASE_FOR_KVER=(
  ["5.10"]="12"
  ["5.15"]="13"
  ["android14-5.15"]="14"
  ["6.1"]="14"
  ["6.6"]="15"
  ["6.12"]="16"
  ["gen6-6.12"]="16"
)

declare -A GKI_BRANCH=(
  ["5.10"]="android12-5.10"
  ["5.15"]="android13-5.15"
  ["android14-5.15"]="android14-5.15"
  ["6.1"]="android14-6.1"
  ["6.6"]="android15-6.6"
  ["6.12"]="android16-6.12"
  ["gen6-6.12"]="android16-6.12"
)

declare -A GKI_AOSP_BRANCH=(
  ["5.10"]="android12-5.10-lts"
  ["5.15"]="android13-5.15-lts"
  ["android14-5.15"]="android14-5.15-lts"
  ["6.1"]="android14-6.1"  # main branch: the one Google builds GKI releases from; gets Android security fixes first
  ["6.6"]="android15-6.6"  # main branch: same 6.6.144 LTS level as -lts, but gets Android security fixes first
  ["6.12"]="android16-6.12-lts"
  # Google's last generation 6 GKI release (6.12.92), which exports every symbol
  # the earlier generation 6 releases did. Its branch still gets fixes; the
  # _rN tags are snapshots of it.
  ["gen6-6.12"]="android16-6.12-2026-09"
)

# The KMI generation each line's phones have. The build stops when the source has
# another one (check_kmi_generation): Google raises it when it breaks the KMI, and
# phones on the old one can't boot the new one.
declare -A GKI_KMI_GENERATION=(
  ["5.10"]="9"
  ["5.15"]="8"
  ["android14-5.15"]="11"
  ["6.1"]="11"
  ["6.6"]="8"
  ["6.12"]="7"
  ["gen6-6.12"]="6"
)

declare -A GKI_SUSFS_BRANCH=(
  ["5.10"]="gki-android12-5.10"
  ["5.15"]="gki-android13-5.15"
  ["android14-5.15"]="gki-android14-5.15"
  ["6.1"]="gki-android14-6.1"
  ["6.6"]="gki-android15-6.6"
  ["6.12"]="gki-android16-6.12"
  ["gen6-6.12"]="gki-android16-6.12"
)

declare -A GKI_SUSFS_COMMIT=(
#  ["6.1"]="153f88df3be2501d2d33364f8fe05247aecb3cef"
#  ["6.6"]="3f0b811b2e105afd8dc858cd71389090e01f404b"
#  ["6.12"]="fb58aef70a9c2aca8f0f85fba14017af94c4e789"
)

android_release_for_version() {
  echo "${ANDROID_RELEASE_FOR_KVER[$1]:-unknown}"
}

# Per-line file: <prefix><GKI_LINE><suffix> if it exists (e.g. a patch rebased
# for android14-5.15), else <prefix><KERNEL_VERSION><suffix>
line_file() {
  local prefix="$1" suffix="$2" id
  for id in "${GKI_LINE:-}" "${KERNEL_VERSION:-}"; do
    if [ -n "$id" ] && [ -f "${prefix}${id}${suffix}" ]; then
      echo "${prefix}${id}${suffix}"
      return 0
    fi
  done
  return 1
}

# The KMI generation of the GKI source in $1 (the 6 in 6.12.81-android16-6-g...):
# KMI_GENERATION, in build.config.constants or build.config.common depending on
# the line. Empty if the source has none.
source_kmi_generation() {
  sed -n 's/^KMI_GENERATION=\([0-9][0-9]*\)$/\1/p' "$1/build.config.constants" "$1/build.config.common" 2>/dev/null | head -n 1
}

# Stop when the GKI source in $1 isn't at the KMI generation this line's phones
# have. android16-6.12 went from 6 to 7 without anyone noticing, and r51's 6.12
# didn't boot on a phone still at 6: the KMI check compares with the source's own
# ABI, so it passes.
check_kmi_generation() {
  local want="${GKI_KMI_GENERATION[$GKI_LINE]:-}" got
  got="$(source_kmi_generation "$1")"
  if [ -z "$got" ]; then
    echo "::error::${GKI_LINE}: no KMI_GENERATION in the kernel source's build.config.constants or build.config.common, so there's no telling which phones this kernel is for. If Google moved it, update source_kmi_generation in functions.sh"
    return 1
  elif [ "$got" != "$want" ]; then
    echo "::error::${GKI_LINE}: the kernel source is at KMI generation $got, but this line is for phones at generation ${want:-(none set)}, which couldn't boot it. Give generation ${want:-?} a line of its own from Google's last release branch for it (as gen6-6.12 has), then set GKI_KMI_GENERATION for $GKI_LINE to $got in functions.sh"
    return 1
  fi
  success "KMI generation $got, as this line's phones have"
}

# Fill in the @...@ fields of the installer script $1 (ak3/anykernel.sh) for the
# zip being made, from the variables of the same names
fill_installer() {
  sed -i \
    -e "s#@KERNEL_STRING@#${KERNEL_NAME} ${RELEASE} ${LINUX_VERSION} ${VARIANT}#" \
    -e "s#@SUPPORTED_KERNEL@#${KERNEL_VERSION}#" \
    -e "s#@ZIP_KMI@#${ZIP_KMI}#" \
    -e "s#@ZIP_KMI_GEN@#${ZIP_KMI_GEN}#" \
    -e "s#@KERNEL_NAME@#${KERNEL_NAME}#g" \
    -e "s#@ISSUES_URL@#${GKI_RELEASES_REPO}/issues#" \
    "$1"
  if grep -q '@[A-Z_]*@' "$1"; then
    error "$1 still has unfilled fields: $(grep -o '@[A-Z_]*@' "$1" | sort -u | tr '\n' ' ')"
    return 1
  fi
}

resolve_kernel_source() {
  local ver="$1"
  local branch="${GKI_AOSP_BRANCH[$ver]:-}"
  local kmi="${GKI_BRANCH[$ver]:-}"

  if [ -z "$branch" ]; then
    error "No AOSP GKI branch mapped for KERNEL_VERSION='$ver' (see GKI_AOSP_BRANCH in functions.sh)"
    exit 1
  fi

  echo "https://android.googlesource.com/kernel/common|$branch|$kmi"
}

resolve_susfs_branch() {
  local ver="$1"
  local branch="${GKI_SUSFS_BRANCH[$ver]:-}"

  if [ -z "$branch" ]; then
    error "No susfs4ksu branch mapped for KERNEL_VERSION='$ver'"
    exit 1
  fi

  echo "$branch"
}

kernel_version_lt() {
  [ "$1" = "$2" ] && return 1
  local IFS=.
  local -a a=($1) b=($2)
  local i max=${#a[@]}
  [ ${#b[@]} -gt "$max" ] && max=${#b[@]}
  for ((i=0; i<max; i++)); do
    local ai="${a[i]:-0}"
    local bi="${b[i]:-0}"
    if ((10#$ai < 10#$bi)); then return 0; fi
    if ((10#$ai > 10#$bi)); then return 1; fi
  done
  return 1
}

kernel_version_eq() {
  [ "$1" = "$2" ] || return 1
  return 0
}

kernel_version_ge() {
  kernel_version_lt "$1" "$2" && return 1
  return 0
}

kernel_version_gt() {
  [ "$1" = "$2" ] && return 1
  kernel_version_lt "$2" "$1"
}

kernel_version_le() {
  kernel_version_gt "$1" "$2" && return 1
  return 0
}

# Memory monitor for the kernel build. Some jobs lose their runner about an
# hour in, with no log, where the build normally takes 20 minutes: a full-LTO
# link outgrowing the runner's RAM and thrashing against the swapfile would do
# that. This samples available RAM, swap in use and the largest process every
# 10 seconds into a CSV in the build artifacts, and stop_memory_monitor prints
# the lowest and highest points, so successful builds show how close they get.
start_memory_monitor() {
  local csv="$1"

  mkdir -p "$(dirname "$csv")"
  # zswap_stored: swapped-out memory zswap holds compressed in RAM (the rest
  # of swap_used is on disk); zswap_pool: the RAM that takes
  echo "time,mem_available_mib,swap_used_mib,largest_rss_mib,largest_process,zswap_stored_mib,zswap_pool_mib" > "$csv"
  # Writes only to the CSV: a background job holding the step's output open
  # could keep the step from finishing
  (
    set +eo pipefail
    while :; do
      top="$(ps -eo rss=,comm= --sort=-rss 2>/dev/null | head -n 1)"
      awk -v t="$(date -u +%H:%M:%S)" -v top="$top" '
        /^MemAvailable:/ { avail = $2 }
        /^SwapTotal:/ { swap_total = $2 }
        /^SwapFree:/ { swap_free = $2 }
        /^Zswapped:/ { zswapped = $2 }
        /^Zswap:/ { zswap_pool = $2 }
        END {
          split(top, p, " ")
          printf "%s,%d,%d,%d,%s,%d,%d\n", t, avail / 1024, (swap_total - swap_free) / 1024, p[1] / 1024, p[2], zswapped / 1024, zswap_pool / 1024
        }' /proc/meminfo >> "$csv"
      sleep 10
    done
  ) </dev/null >/dev/null 2>&1 &
  MEMORY_MONITOR_PID=$!
  info "Memory monitor: sampling every 10 s into $(basename "$csv")"
}

stop_memory_monitor() {
  local csv="$1" summary

  # build.sh runs this under set -e: wait returns the killed monitor's status
  if [ -n "${MEMORY_MONITOR_PID:-}" ]; then
    kill "$MEMORY_MONITOR_PID" 2>/dev/null || true
    wait "$MEMORY_MONITOR_PID" 2>/dev/null || true
    MEMORY_MONITOR_PID=""
  fi
  [ -s "$csv" ] || return 0

  summary=$(awk -F, -v total="$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)" '
    NR > 1 {
      n++
      if (low == "" || $2 < low) { low = $2; low_at = $1; low_proc = $5; low_rss = $4 }
      if ($3 > swap) { swap = $3; swap_at = $1; swap_zs = $6; swap_zp = $7 }
      if ($3 - $6 > disk) disk = $3 - $6
      if ($4 > rss) { rss = $4; rss_proc = $5 }
    }
    END {
      if (!n) exit
      printf "lowest available %.1f of %.1f GiB at %s (largest process then: %s, %.1f GiB); ", low / 1024, total / 1024, low_at, low_proc, low_rss / 1024
      printf "peak swap in use %.1f GiB", swap / 1024
      if (swap > 0) printf " at %s", swap_at
      if (swap_zs > 0) printf " (zswap held %.1f GiB of it compressed into %.1f GiB of RAM)", swap_zs / 1024, swap_zp / 1024
      printf "; largest process overall: %s, %.1f GiB|%d\n", rss_proc, rss / 1024, disk
    }' "$csv")
  [ -n "$summary" ] || return 0
  info "Kernel build memory: ${summary%|*}"
  # What makes swapping slow is the disk: zswap's compressed copies stay in RAM
  if [ "${summary##*|}" -gt 1024 ]; then
    echo "::warning::The kernel build swapped up to ${summary##*|} MiB to disk: it's near this runner's RAM, and heavy swapping can make GitHub lose the runner. Samples: $(basename "$csv") in the build artifacts"
  fi
}

# zswap keeps swapped-out pages compressed in RAM, in a pool of up to
# max_pool_percent of it, and writes the coldest ones to the swapfile when
# the pool fills. A full-LTO link swaps 16-20 GiB on a 16 GB runner; pages
# read back from that pool instead of the disk are what keep it from
# thrashing. The runner's kernel has zswap built in but off.
enable_zswap() {
  local p=/sys/module/zswap/parameters

  if [ ! -e "$p/enabled" ]; then
    warning "zswap: not in this runner's kernel, so swapping goes to disk"
    return 0
  fi
  # zstd packs compiler memory tighter than the default; the default stays
  # if zstd isn't available
  echo zstd | sudo tee "$p/compressor" >/dev/null 2>&1 || true
  if ! echo 1 | sudo tee "$p/enabled" >/dev/null 2>&1; then
    warning "zswap: couldn't turn it on, so swapping goes to disk"
    return 0
  fi
  success "zswap: on, compressing with $(cat "$p/compressor") into up to $(cat "$p/max_pool_percent")% of RAM"
}

# Memory cap for the kernel build. When the full-LTO link outgrows RAM, the
# kernel swaps out whatever memory it finds, the GitHub runner's own process
# included; if that can't answer GitHub in time, the job is lost with no log.
# In a cgroup of its own whose memory.high is KBUILD_RAM_RESERVE_MIB below
# RAM, the build is held there and swapped out itself, and the rest stays
# for the runner. memory.high only reclaims and slows the build down: unlike
# memory.max, it never kills the linker.
KBUILD_CGROUP=/sys/fs/cgroup/kernel-build
KBUILD_RAM_RESERVE_MIB=2048

setup_build_cgroup() {
  local root=/sys/fs/cgroup total_mib cap_mib

  KBUILD_CGROUP_READY=""
  if [ ! -f "$root/cgroup.controllers" ] || ! grep -qw memory "$root/cgroup.controllers"; then
    warning "Memory cap: no cgroup v2 memory controller, so the build runs without one"
    return 0
  fi
  if ! grep -qw memory "$root/cgroup.subtree_control" &&
    ! echo +memory | sudo tee "$root/cgroup.subtree_control" >/dev/null 2>&1; then
    warning "Memory cap: couldn't enable the memory controller, so the build runs without one"
    return 0
  fi
  total_mib=$(awk '/^MemTotal:/ { print int($2 / 1024) }' /proc/meminfo)
  cap_mib=$((total_mib - KBUILD_RAM_RESERVE_MIB))
  if ! sudo mkdir -p "$KBUILD_CGROUP" ||
    ! echo "$((cap_mib * 1024 * 1024))" | sudo tee "$KBUILD_CGROUP/memory.high" >/dev/null 2>&1; then
    warning "Memory cap: couldn't set up $KBUILD_CGROUP, so the build runs without one"
    return 0
  fi
  KBUILD_CGROUP_READY=1
  success "Memory cap: the kernel build keeps up to $(awk -v m="$cap_mib" 'BEGIN { printf "%.1f", m / 1024 }') GiB of RAM and is swapped out past that; $(awk -v m="$KBUILD_RAM_RESERVE_MIB" 'BEGIN { printf "%.1f", m / 1024 }') GiB stay for the runner"
}

# Call in the subshell that then execs the build: it and everything it starts
# go into the cgroup, and the memory monitor stays outside it
enter_build_cgroup() {
  # Taken here: in "echo $BASHPID | ...", echo runs in a subshell of its own
  # and $BASHPID would be that short-lived process
  local pid="$BASHPID"

  [ -n "${KBUILD_CGROUP_READY:-}" ] || return 0
  echo "$pid" | sudo tee "$KBUILD_CGROUP/cgroup.procs" >/dev/null 2>&1 ||
    echo "::warning::Memory cap: couldn't move the build into $KBUILD_CGROUP, so it runs without one"
}

report_build_cgroup() {
  local peak high

  [ -n "${KBUILD_CGROUP_READY:-}" ] || return 0
  peak=$(cat "$KBUILD_CGROUP/memory.peak" 2>/dev/null || echo 0)
  high=$(awk '$1 == "high" { print $2 }' "$KBUILD_CGROUP/memory.events" 2>/dev/null)
  info "Memory cap: the build's RAM peaked at $(awk -v b="$peak" 'BEGIN { printf "%.1f", b / 1073741824 }') GiB; it went over the cap ${high:-0} time(s) and was swapped back under it"
  # Empty now that make has exited
  sudo rmdir "$KBUILD_CGROUP" 2>/dev/null || true
  KBUILD_CGROUP_READY=""
}

# NTSync (/dev/ntsync), which Wine and Proton use in Winlator and GameHub.
# The complete driver landed in Linux 6.14; WildKernels' ntsync_base.patch
# backports its driver and uapi header. Per GKI line:
# - 5.10-6.6 have no driver. The base patch adds it; WildKernels' compat patch
#   for the line adds its Kconfig and Makefile entries (5.10's also backports
#   lockdep helpers). android14-5.15 has no compat patch, so the entries are
#   added here instead: the other 5.15 to 6.6 compat patches are just those.
# - 6.12 has the first upstream version: two ioctls (create a semaphore, post
#   to it) behind "depends on BROKEN", so CONFIG_NTSYNC=y was dropped. Replace
#   it with the backport and drop BROKEN.
# - A tree that already has the complete driver is left alone.
NTSYNC_PATCHES="https://github.com/WildKernels/kernel_patches/raw/main/common/ntsync"

setup_ntsync() {
  local kmi="$1" header=include/uapi/linux/ntsync.h compat

  if grep -q 'NTSYNC_IOC_CREATE_MUTEX' "$header" 2>/dev/null; then
    info "Complete NTSync driver already in the tree"
  else
    if [ -f drivers/misc/ntsync.c ]; then
      info "Replacing the in-tree early NTSync driver with the complete backport"
      rm -f drivers/misc/ntsync.c "$header"
    fi
    curl -LSsf "$NTSYNC_PATCHES/ntsync_base.patch" | apply_patch_file || {
      error "NTSync base patch failed"
      return 1
    }
  fi

  if compat=$(curl -LSsf "$NTSYNC_PATCHES/ntsync_compat_${kmi}.patch" 2>/dev/null) && [ -n "$compat" ]; then
    # Dry run first, and no .rej files: on a second run it's already applied
    if echo "$compat" | patch -p1 --fuzz=3 --forward --batch --dry-run -r - >/dev/null 2>&1; then
      echo "$compat" | patch -p1 --fuzz=3 --forward --batch -r - --no-backup-if-mismatch >/dev/null
      success "NTSync compat patch applied for $kmi"
    else
      info "NTSync compat patch for $kmi already applied or doesn't apply; checking the result below"
    fi
  else
    info "No NTSync compat patch for $kmi"
  fi

  # Kconfig and Makefile entries, where the compat patch didn't add them
  if ! grep -q '^config NTSYNC$' drivers/misc/Kconfig; then
    sed -i '0,/^config /{/^config /i config NTSYNC\n\ttristate "NT synchronization primitive emulation"\n\tdefault m\n\thelp\n\t  This module provides kernel support for emulation of Windows NT\n\t  synchronization primitives. It is not a hardware driver.\n\n\t  To compile this driver as a module, choose M here: the\n\t  module will be called ntsync.\n\n\t  If unsure, say N.\n
}' drivers/misc/Kconfig
  fi
  sed -i '/^config NTSYNC$/,/^config /{/^[[:space:]]*depends on BROKEN$/d}' drivers/misc/Kconfig
  if ! grep -q 'CONFIG_NTSYNC' drivers/misc/Makefile; then
    # Some trees' Makefile has no newline at the end (android14-5.15)
    sed -i '$a\' drivers/misc/Makefile
    echo 'obj-$(CONFIG_NTSYNC)		+= ntsync.o' >> drivers/misc/Makefile
  fi

  if grep -q 'NTSYNC_IOC_CREATE_MUTEX' "$header" && grep -q '^config NTSYNC$' drivers/misc/Kconfig \
    && ! sed -n '/^config NTSYNC$/,/^config /p' drivers/misc/Kconfig | grep -q 'depends on BROKEN' \
    && grep -q 'CONFIG_NTSYNC' drivers/misc/Makefile; then
    success "NTSync: complete driver, enabled in Kconfig"
  else
    error "NTSync isn't set up: CONFIG_NTSYNC would be dropped"
    return 1
  fi
}

install_ksu() {
  local REPO="$1"
  local REF="$2"
  local URL

  if [ -z "$REPO" ] || [ -z "$REF" ]; then
    echo "Usage: install_ksu <user/repo> <ref>"
    exit 1
  fi

  URL="https://raw.githubusercontent.com/$REPO/$REF/kernel/setup.sh"
  log "Installing KernelSU from $REPO | $REF"
  curl -LSs "$URL" | bash -s "$REF"
}

# SukiSU Nova's up-to-date source is only on its self-hosted server (port
# 20003); the GitHub copy is well out of date, so there's no fallback to it: a
# build that can't reach the server fails. Its `builtin` branch carries the
# KernelSU side of SUSFS, its `main` branch none.
SUKISU_NOVA_URL="https://git.nya.shirkneko.top:20003/shirkneko/SukiSU.git"
SUKISU_NOVA_WEB="https://git.nya.shirkneko.top:20003/shirkneko/SukiSU"

# The server's outages can outlast a quick retry: in run 47 it answered every
# clone with HTTP 500 from 19:06 to at least 19:47 UTC (17:13 and 18:03 had
# worked), and android14-5.15-SSU and 6.1-SSU gave up after 25 tries in two
# minutes. So wait longer between tries: 30s, then 1, 2, 3, 4 and 5 minutes,
# 7 tries over about 15 minutes. SUKISU_NOVA_CLONE_WAITS sets the waits
# (seconds, space-separated; empty for a single try).
SUKISU_NOVA_CLONE_WAITS="${SUKISU_NOVA_CLONE_WAITS-30 60 120 180 240 300}"

# Clone SukiSU Nova from $1 to $2, waiting between tries while the server fails
clone_sukisu_nova() {
  local url="$1" dir="$2" attempt=1 total wait waited=0
  local -a waits
  read -ra waits <<< "$SUKISU_NOVA_CLONE_WAITS"
  total=$((${#waits[@]} + 1))

  while :; do
    rm -rf "$dir"
    # command git: the git() wrapper would add 5 tries a few seconds apart.
    # A transfer below 1 KB/s for 2 minutes is a stall: fail it and try again
    # rather than wait for the job to time out.
    if command git -c http.lowSpeedLimit=1024 -c http.lowSpeedTime=120 clone -q "$url" "$dir"; then
      if [ "$attempt" -gt 1 ]; then
        success "SukiSU Nova: cloned on try $attempt/$total, after ${waited}s of waiting"
      fi
      return 0
    fi
    [ "$attempt" -ge "$total" ] && break
    wait="${waits[attempt - 1]}"
    [[ "$wait" =~ ^[0-9]+$ ]] || wait=60
    warning "SukiSU Nova: its server didn't give the clone (try $attempt/$total), trying again in ${wait}s"
    sleep "$wait"
    waited=$((waited + wait))
    attempt=$((attempt + 1))
  done
  rm -rf "$dir"
  error "SukiSU Nova: the clone failed ($total tries, ${waited}s of waiting)"
  return 1
}

# SukiSU Nova (since a73ac1b, 28 Nov 2026) picks avc_has_perm()'s
# signature from whether security.h mentions "struct selinux_state", but GKI
# 6.6 and 6.12 still declare the struct and have the 6.4+ signature without
# it: the build fails with "too many arguments to function call, expected 5,
# have 6" (supercall/perm.c). Its own comment says the state argument ran
# from 4.17 to 6.4, and its other uses of the flag pair it with < 6.4: do the
# same here. Only the exact upstream lines are changed, so once SukiSU Nova
# fixes this, nothing is.
fix_sukisu_nova_avc_has_perm() {
  local util="$1/kernel/include/util.h"
  local old='#if defined(KSU_COMPAT_HAS_SELINUX_STATE)'
  local next='#define ksu_avc_has_perm_compat(...) avc_has_perm(&selinux_state, __VA_ARGS__)'

  [ -f "$util" ] || return 0
  if [ "$(grep -A1 -xF "$old" "$util" | tail -n 1)" != "$next" ]; then
    log "SukiSU Nova: avc_has_perm() signature check left as it is"
    return 0
  fi
  sed -i "/^#if defined(KSU_COMPAT_HAS_SELINUX_STATE)\$/{N;s/^\(#if defined(KSU_COMPAT_HAS_SELINUX_STATE)\)\(\n#define ksu_avc_has_perm_compat\)/\1 \&\& LINUX_VERSION_CODE < KERNEL_VERSION(6, 4, 0)\2/}" "$util"
  if grep -qxF "$old && LINUX_VERSION_CODE < KERNEL_VERSION(6, 4, 0)" "$util"; then
    success "SukiSU Nova: avc_has_perm() takes selinux_state only before 6.4"
  else
    error "SukiSU Nova: couldn't fix the avc_has_perm() signature check in $util"
    return 1
  fi
}

# SukiSU Nova builds all of its code as one object with -g0 (no debug info, so
# its types stay out of DWARF and BTF), and that object always exports its
# KPM helpers (KSU_CAN_USE_KPM is defined on 3.10+, whatever CONFIG_KPM is).
# 6.12+ version exported symbols from DWARF (gendwarfksyms), which fails on an
# object without it: "dwarf_get_units failed: no debugging information?".
# Skip gendwarfksyms for that object, as the kernel does for its own exports
# that can't be versioned (rust/Makefile): its four exports aren't in GKI's
# KMI, and the module loader accepts an export without a version.
fix_sukisu_nova_gendwarfksyms() {
  local kbuild="$1/kernel/Kbuild"

  [ -d scripts/gendwarfksyms ] || return 0
  [ -f "$kbuild" ] || return 0
  grep -q 'skip_gendwarfksyms' "$kbuild" && return 0
  cat >> "$kbuild" <<'EOF'

# NovaGKI: this object is built with -g0, and gendwarfksyms needs DWARF
$(obj)/core/init.o: private skip_gendwarfksyms = 1
EOF
  success "SukiSU Nova: its object's exports aren't versioned from DWARF (built with -g0)"
}

# Does what SukiSU Nova's kernel/setup.sh does, which isn't used: it clones a
# URL that doesn't work (.../src/branch/builtin-new). The clone is a full one:
# its Kbuild works the version out from main's commit count, and would fetch
# the history itself during make from a shallow clone.
install_sukisu_nova() {
  local ref="$1" dir="$PWD/KernelSU" drivers="$PWD/drivers" commit

  log "Installing SukiSU Nova from $SUKISU_NOVA_URL | $ref"
  if ! clone_sukisu_nova "$SUKISU_NOVA_URL" "$dir"; then
    error "Couldn't clone SukiSU Nova from $SUKISU_NOVA_URL (its GitHub copy is out of date, so there's no fallback)"
    return 1
  fi
  if ! git -C "$dir" checkout -q "$ref"; then
    error "SukiSU Nova has no branch, tag or commit '$ref'"
    return 1
  fi
  commit="$(git -C "$dir" rev-parse HEAD)"
  fix_sukisu_nova_avc_has_perm "$dir" || return 1
  fix_sukisu_nova_gendwarfksyms "$dir"

  ln -sf "$(realpath --relative-to="$drivers" "$dir/kernel")" "$drivers/kernelsu"
  grep -q "kernelsu" "$drivers/Makefile" || printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$drivers/Makefile"
  grep -q 'source "drivers/kernelsu/Kconfig"' "$drivers/Kconfig" ||
    sed -i '/endmenu/i\source "drivers/kernelsu/Kconfig"' "$drivers/Kconfig"

  git -C "$dir" log -5 --format="- [%h]($SUKISU_NOVA_WEB/commit/%H) %s" > "$RELEASE_DIR/SukiSU-Nova_changelog.txt"
  success "SukiSU Nova $(git -C "$dir" describe --tags --always 2>/dev/null) ($ref) at $commit"
}

# CONFIG_KPM=y only builds SukiSU Nova's KPM bridge into the kernel. The bridge
# probes for a KernelPatch runtime (a hooked __arm64_sys_truncate that answers
# a magic supercall); without it the manager reports KPM as unsupported. That
# runtime is injected by patching the built Image with KernelPatch.
#
# We use the standalone kptools (the patch tool) with a separate kpimg (the
# runtime) rather than the all-in-one patch_linux: current patch_linux builds
# embed an empty 16-byte, version-0 kpimg (a CMake defect, SukiSU_patch#15), so
# they boot-loop the kernel. kptools + the release's own kpimg carry a real
# runtime (version != 0). Pinned to a SukiSU-Nova release with sha256 checks; the
# kpimg has to match the KPM ABI the manager expects, so each piece is
# overridable: set KPTOOLS_URL / KPIMG_URL (and the matching *_SHA256, or leave a
# sha empty to skip that check) to use another.
KPM_PATCHER_BASE="https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch/releases/download/0.14.0"
KPTOOLS_URL="${KPTOOLS_URL-$KPM_PATCHER_BASE/kptools-linux}"
KPTOOLS_SHA256="${KPTOOLS_SHA256-a6b912ca964d35427d7fbcd87273abac604970e9746fa0613362be971f07259d}"
KPIMG_URL="${KPIMG_URL-$KPM_PATCHER_BASE/kpimg}"
KPIMG_SHA256="${KPIMG_SHA256-ab020f31ca1c058603917e46d8a6691fbce0dd5cdc135a9cd8dc780e89472716}"

# Patch the KPM runtime into the kernel image at $1, in place. A patched image
# is entered by a real Android bootloader, not QEMU's -kernel, so the boot test
# runs on the unpatched image and only the installer's copy is patched.
patch_image_kpm() {
  local image="$1" dir="$WORKDIR/kpm" ver added

  if [ ! -s "$image" ]; then
    error "KPM: no image to patch at $image"
    return 1
  fi
  rm -rf "$dir"
  mkdir -p "$dir"
  log "Patching KPM into the kernel image with $(simplify_gh_url "$KPTOOLS_URL")"
  if ! curl -fsSL "$KPTOOLS_URL" -o "$dir/kptools"; then
    error "KPM: couldn't download kptools from $KPTOOLS_URL"
    return 1
  fi
  if ! curl -fsSL "$KPIMG_URL" -o "$dir/kpimg"; then
    error "KPM: couldn't download kpimg from $KPIMG_URL"
    return 1
  fi
  if [ -n "$KPTOOLS_SHA256" ] && ! printf '%s  %s\n' "$KPTOOLS_SHA256" "$dir/kptools" | sha256sum -c - >/dev/null 2>&1; then
    error "KPM: kptools sha256 is $(sha256sum "$dir/kptools" | cut -d' ' -f1), expected $KPTOOLS_SHA256. Set KPTOOLS_SHA256 to match a custom KPTOOLS_URL, or leave it empty to skip the check."
    return 1
  fi
  if [ -n "$KPIMG_SHA256" ] && ! printf '%s  %s\n' "$KPIMG_SHA256" "$dir/kpimg" | sha256sum -c - >/dev/null 2>&1; then
    error "KPM: kpimg sha256 is $(sha256sum "$dir/kpimg" | cut -d' ' -f1), expected $KPIMG_SHA256. Set KPIMG_SHA256 to match a custom KPIMG_URL, or leave it empty to skip the check."
    return 1
  fi
  chmod +x "$dir/kptools"
  # Guard against the empty-kpimg bug (SukiSU_patch#15): a real kpimg reports a
  # non-zero hex version, an empty or placeholder one errors or reports 0. Refuse
  # to patch with it rather than ship a boot-looping image.
  ver=$( "$dir/kptools" -v -k "$dir/kpimg" 2>/dev/null | tr -d '[:space:]' )
  if ! printf '%s' "$ver" | grep -qiE '^0*[1-9a-f][0-9a-f]*$'; then
    error "KPM: kpimg from $KPIMG_URL has no valid non-zero version (got '${ver:-none}') - it would boot-loop. Refusing to patch. Point KPIMG_URL/KPIMG_SHA256 at a good kpimg."
    return 1
  fi
  log "KPM: kpimg version 0x$ver"
  cp "$image" "$dir/Image"
  if ! ( cd "$dir" && ./kptools -p -i ./Image -k ./kpimg -o ./oImage ); then
    error "KPM: kptools patch failed"
    return 1
  fi
  if [ ! -s "$dir/oImage" ] || cmp -s "$dir/Image" "$dir/oImage"; then
    error "KPM: kptools produced no patched image"
    return 1
  fi
  # A real patch appends the kpimg (~290 KB). A trivial delta means it silently
  # wrote a placeholder - don't ship that.
  added=$(( $(stat -c%s "$dir/oImage") - $(stat -c%s "$dir/Image") ))
  if [ "$added" -lt 102400 ]; then
    error "KPM: patched image only grew by $added bytes (expected the ~290 KB kpimg) - refusing to ship a likely boot-looping image."
    return 1
  fi
  cp "$dir/oImage" "$image"
  rm -rf "$dir"
  success "KPM: patched the installer's kernel image (kpimg 0x$ver, +$((added / 1024)) KB)"
}

# FinaSU's Kbuild defaults to stock KernelSU's manager signature, so the
# FinaSU manager would report the driver as unavailable. Read the signing
# certificate of the latest FinaSU release APK and export it as
# FINASU_CERT_SIZE/FINASU_CERT_HASH for KSU_EXPECTED_SIZE2/KSU_EXPECTED_HASH2.
# Set both variables beforehand to skip the download.
resolve_finasu_manager_cert() {
  local repo="$1"
  local apk_dir="$WORKDIR/finasu-manager"
  local certs

  if [ -n "${FINASU_CERT_SIZE:-}" ] && [ -n "${FINASU_CERT_HASH:-}" ]; then
    log "Using FinaSU manager certificate from environment"
  else
    rm -rf "$apk_dir"
    mkdir -p "$apk_dir"
    log "Downloading latest $repo release manager APK"
    if ! retry gh release download --repo "$repo" --pattern '*-release.apk' --dir "$apk_dir" --clobber; then
      error "Failed to download the $repo release manager APK"
      return 1
    fi

    if ! certs="$(python3 "$WORKDIR/py/extract-manager-cert.py" "$apk_dir"/*.apk)"; then
      error "No signing certificate found in $(ls "$apk_dir")"
      return 1
    fi
    if [ "$(printf '%s\n' "$certs" | wc -l)" -ne 1 ]; then
      error "Expected one signing certificate in the $repo release APKs, found:"
      echo "$certs"
      return 1
    fi
    read -r FINASU_CERT_SIZE FINASU_CERT_HASH <<< "$certs"
    rm -rf "$apk_dir"
  fi

  if ! [[ "$FINASU_CERT_SIZE" =~ ^0x[0-9a-fA-F]+$ && "$FINASU_CERT_HASH" =~ ^[0-9a-f]{64}$ ]]; then
    error "Invalid FinaSU manager certificate: size='$FINASU_CERT_SIZE' sha256='$FINASU_CERT_HASH'"
    return 1
  fi

  export FINASU_CERT_SIZE FINASU_CERT_HASH
  success "FinaSU manager certificate: size=$FINASU_CERT_SIZE sha256=$FINASU_CERT_HASH"
}

susfs_included() {
  [ "$KSU_SUSFS" == "true" ]
  return $?
}

# Work out the identity a stock kernel reports, for STOCK_NAME builds.
# STOCK_VERSION may hold:
#   - the stock kernel's whole version line, as /proc/version prints it or as
#     found in its boot.img (the leading "Linux version " is optional):
#       6.6.127-android15-8-g91d825611104-ab16252310-4k (kleaf@build-host)
#       (<compiler>) #1 SMP PREEMPT Thu Sep  3 03:37:34 UTC 2026
#     Release, builder, compiler and build date are all copied from it.
#   - just a release (6.6.127-android15-8-g...-4k) or only its suffix
#     (-android15-8-g...-4k)
#   - nothing: the suffix is derived from the source tree. That gives a stock
#     shaped name, not the one a given device shipped with (no -ab<build id>).
# Sets STOCK_LOCALVERSION, STOCK_BUILD_USER and STOCK_BUILD_HOST, plus
# STOCK_SUBLEVEL, STOCK_BUILD_TIMESTAMP and STOCK_COMPILER when the input
# carried them (empty = keep the build's own).
# Run from the kernel source root, before CONFIG_LOCALVERSION is overwritten.
resolve_stock_identity() {
  local line="${STOCK_VERSION:-}"
  local release=""

  STOCK_LOCALVERSION=""
  STOCK_SUBLEVEL=""
  STOCK_BUILD_USER=""
  STOCK_BUILD_HOST=""
  STOCK_BUILD_TIMESTAMP=""
  STOCK_COMPILER=""

  # Trim surrounding whitespace and the optional "Linux version " prefix
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  line="${line#Linux version }"

  if [[ "$line" == *" "* ]]; then
    local re='^([^ ]+) \(([A-Za-z0-9._-]+)@([A-Za-z0-9._-]+)\) \((.+)\) #[0-9]+ SMP (PREEMPT[A-Z_]* )?(.+)$'
    if [[ ! "$line" =~ $re ]]; then
      error "STOCK_VERSION is not a kernel version line: expected '<release> (<user>@<host>) (<compiler>) #1 SMP PREEMPT <date>'"
      return 1
    fi
    release="${BASH_REMATCH[1]}"
    STOCK_BUILD_USER="${BASH_REMATCH[2]}"
    STOCK_BUILD_HOST="${BASH_REMATCH[3]}"
    STOCK_COMPILER="${BASH_REMATCH[4]}"
    STOCK_BUILD_TIMESTAMP="${BASH_REMATCH[6]}"

    # Both end up inside C string literals in generated headers
    if [[ ! "$STOCK_COMPILER" =~ ^[A-Za-z0-9\ .,:/+\(\)_-]+$ ]] || [[ ! "$STOCK_BUILD_TIMESTAMP" =~ ^[A-Za-z0-9\ :+-]+$ ]]; then
      error "STOCK_VERSION has unexpected characters in its compiler or build date"
      return 1
    fi
  else
    release="$line"
  fi

  if [[ "$release" =~ ^([0-9]+\.[0-9]+)\.([0-9]+)(-[A-Za-z0-9._+-]+)$ ]]; then
    if [ "${BASH_REMATCH[1]}" != "${LINUX_VERSION%.*}" ]; then
      error "STOCK_VERSION is a ${BASH_REMATCH[1]} kernel, but this build is ${LINUX_VERSION%.*}"
      return 1
    fi
    STOCK_SUBLEVEL="${BASH_REMATCH[2]}"
    STOCK_LOCALVERSION="${BASH_REMATCH[3]}"
  elif [[ "$release" =~ ^-[A-Za-z0-9._+-]+$ ]]; then
    STOCK_LOCALVERSION="$release"
  elif [ -n "$release" ]; then
    error "STOCK_VERSION release '$release' must look like 6.6.127-android15-8-g...-4k or -android15-8-g...-4k"
    return 1
  else
    # BRANCH (android15-6.6) and KMI_GENERATION (8) live in one of these two
    # files depending on the GKI line.
    local branch="" kmi_gen="" f
    for f in build.config.constants build.config.common; do
      [ -f "$f" ] || continue
      [ -n "$branch" ] || branch=$(sed -n 's/^BRANCH=//p' "$f" | head -n1)
      [ -n "$kmi_gen" ] || kmi_gen=$(sed -n 's/^KMI_GENERATION=//p' "$f" | head -n1)
    done
    [ -n "$branch" ] || branch="${GKI_BRANCH[${GKI_LINE:-$KERNEL_VERSION}]:-}"

    local android_release sha
    android_release=$(echo "$branch" | sed -n 's/^\(android[0-9]\{2,\}\)-.*/\1/p')
    sha=$(git rev-parse --short=12 HEAD 2>/dev/null)

    if [ -z "$android_release" ] || [[ ! "$kmi_gen" =~ ^[0-9]+$ ]] || [ -z "$sha" ]; then
      error "Could not derive a stock release (BRANCH='$branch' KMI_GENERATION='$kmi_gen' sha='$sha')"
      return 1
    fi

    # Stock defconfigs may add their own suffix (6.6+: "-4k"), keep it at the end
    local defconfig_suffix
    defconfig_suffix=$(sed -n 's/^CONFIG_LOCALVERSION="\(.*\)"$/\1/p' "$DEFCONFIG_FILE" | tail -n1)

    STOCK_LOCALVERSION="-${android_release}-${kmi_gen}-g${sha}${defconfig_suffix}"
  fi

  if [ -z "$STOCK_BUILD_USER" ]; then
    # Kleaf built kernels report kleaf@build-host (seen on a stock Pixel 10
    # 6.6 kernel); the older build.sh lines report build-user@build-host.
    if kernel_version_ge "$KERNEL_VERSION" "6.6"; then
      STOCK_BUILD_USER="kleaf"
    else
      STOCK_BUILD_USER="build-user"
    fi
    STOCK_BUILD_HOST="build-host"
  fi
}

# Print the path of the AutoFDO profile shipped in the kernel tree, if any
# (android15-6.6: android/gki/..., android16-6.12: gki/...).
find_autofdo_profile() {
  local p
  for p in gki/aarch64/afdo/kernel.afdo android/gki/aarch64/afdo/kernel.afdo; do
    if [ -f "$KSRC/$p" ]; then
      echo "$KSRC/$p"
      return 0
    fi
  done
  return 1
}

# owner/repo[/...] for a GitHub URL (without a trailing .git); other URLs as they are
simplify_gh_url() {
  local URL="$1"
  echo "$URL" | sed -E 's#^https://github\.com/##; s#\.git$##'
}

config() {
  "$KSRC/scripts/config" --file "$DEFCONFIG_FILE" "$@"
}

log() {
  echo -e "[*] $*"
}
info() { log "$@"; }

success() {
  echo -e "[+] $*"
}

warning() {
  echo -e "[!] $*"
}

error() {
  echo -e "[-] $*"
}

retry() {
    local max_attempts=5
    local delay=2
    local attempt=1

    while [ $attempt -le $max_attempts ]; do
        if "$@"; then
            return 0
        fi

        error "Command failed (attempt $attempt/$max_attempts): $*"
        log "Retrying in ${delay}s..."
        sleep $delay
        delay=$((delay + 1))
        attempt=$((attempt + 1))
    done

    error "Command failed after $max_attempts attempts: $*" >&2
    return 1
}

curl() { retry command curl "$@"; }
wget() { retry command wget "$@"; }

bash() {
    case "$*" in

        *curl*|*wget*|*git*clone*|*git*fetch*|*git*pull*|*git*push*|*git*ls-remote*|*git*submodule*)
            retry command bash "$@"
            ;;
        *)
            command bash "$@"
            ;;
    esac
}

git() {
    local cmd="$1"
    shift

    case "$cmd" in
        clone|fetch|pull|push|ls-remote|submodule)
            retry command git "$cmd" "$@"
            ;;
        *)
            command git "$cmd" "$@"
            ;;
    esac
}

export -f retry curl git wget bash

generate_gh_changelog() {
    local repo="$1"
    local branch="$2"
    local count="${3:-5}"
    local output="$4"

    gh api "repos/${repo}/commits?sha=${branch}&per_page=${count}" \
        --jq '.[] | "- [" + .sha[0:7] + "](" + .html_url + ") " + (.commit.message | split("\n")[0])' \
        > "$output"
}

# NovaGKI's own patch steps that didn't apply, for check_patch_failures
FAILED_PATCHES=()

# Record a patch step that failed. The build goes on to the other patch steps
# and stops at check_patch_failures, so one run lists every failure.
patch_failed() {
    FAILED_PATCHES+=("$1")
    error "Patch step failed: $1"
}

# Stop the build if any of NovaGKI's own patch steps failed: the kernel would
# otherwise ship without that change (no BBRv3, no unicode fix, ...), and only
# some of them are caught by the boot test. PATCH_STRICT=false only warns.
check_patch_failures() {
    local list

    [[ ${#FAILED_PATCHES[@]} -eq 0 ]] && return 0
    list="$(printf '%s, ' "${FAILED_PATCHES[@]}")"
    list="${list%, }"
    if [[ "${PATCH_STRICT:-true}" == "false" ]]; then
        echo "::warning::${GKI_LINE:-$KERNEL_VERSION}: ${#FAILED_PATCHES[@]} patch step(s) failed, so the kernel is built without them (PATCH_STRICT=false): $list"
        return 0
    fi
    echo "::error::${GKI_LINE:-$KERNEL_VERSION}: ${#FAILED_PATCHES[@]} patch step(s) failed: $list. The log above says which hunks don't apply; PATCH_STRICT=false builds without them"
    return 1
}

apply_patch_file() {
    local patch="$1"
    local patch_data="" name out fuzzed

    if [[ -n "$patch" && -f "$patch" ]]; then
        patch_data=$(cat "$patch")
        name="$(basename "$patch")"
        info "Applying: $name"
    elif [[ -n "$patch" ]]; then
        patch_data="$patch"
        name="patch from data"
        info "Applying patch from data"
    else
        patch_data=$(cat)
        name="patch from stdin"
        info "Applying patch from stdin"
    fi

    [[ -z "$patch_data" ]] && { error "No patch data"; return 1; }

    if echo "$patch_data" | git apply --check - 2>/dev/null; then
        if echo "$patch_data" | git apply - 2>/dev/null; then
            success "Applied patch successfully"
            return 0
        fi
    fi

    warning "git apply failed, trying patch with fuzz"

    # Dry run first, so a patch that doesn't apply leaves no half-applied
    # files; its output says which hunks fail
    if ! out=$(echo "$patch_data" | patch -p1 --fuzz=3 --dry-run 2>&1); then
        echo "$out"
        warning "Skipping: patch does not apply"
        return 1
    fi

    if out=$(echo "$patch_data" | patch -p1 --fuzz=3 2>&1); then
        echo "$out"
        # Fuzz means patch ignored some of a hunk's context lines to place it,
        # so the hunk may not be where it belongs: say so in the run's summary
        fuzzed=$(echo "$out" | awk '/^patching file /{ f = $3 } /with fuzz/{ print f }' | sort -u | xargs)
        if [[ -n "$fuzzed" ]]; then
            echo "::warning::${GKI_LINE:-$KERNEL_VERSION}: $name only applied with fuzz ($fuzzed). Check those hunks landed where they belong, or add a copy rebased for this line"
            success "Applied patch with fuzz"
        else
            success "Applied patch (at shifted line numbers)"
        fi
        return 0
    else
        echo "$out"
        error "Failed to apply patch"
        return 1
    fi
}

apply_kernel_patches() {
    local patch_dir="${1:-$KERNEL_PATCHES/common}"
    local failed=0

    [[ ! -d "$patch_dir" ]] && { error "$patch_dir not found"; return 1; }

    local patches=()
    while IFS= read -r -d '' patch; do
        patches+=("$patch")
    done < <(find "$patch_dir" -maxdepth 1 -type f \( -name "*.patch" -o -name "*.diff" \) -print0 | sort -z -V)

    [[ ${#patches[@]} -eq 0 ]] && { warning "No patches found in $patch_dir"; return 0; }

    info "Found ${#patches[@]} patches in $patch_dir"

    # Per-GKI-line overrides live in $patch_dir/$GKI_LINE/ (e.g. android14-5.15),
    # then $patch_dir/$KERNEL_VERSION/ (e.g. 5.15); the first match wins:
    #   <name>.patch  replaces the generic <name>.patch for this kernel
    #   <name>.skip   skips <name>.patch for this kernel (file holds the reason)
    local ver_dirs=() dir
    [[ -n "${GKI_LINE:-}" && "$GKI_LINE" != "${KERNEL_VERSION:-}" ]] && ver_dirs+=("$patch_dir/$GKI_LINE")
    ver_dirs+=("$patch_dir/${KERNEL_VERSION:-none}")
    local skipped=0

    for patch in "${patches[@]}"; do
        local name base override=""
        name=$(basename "$patch")
        base="${name%.*}"

        for dir in "${ver_dirs[@]}"; do
            if [[ -f "$dir/$base.skip" ]]; then
                override="$dir/$base.skip"
                break
            elif [[ -f "$dir/$name" ]]; then
                override="$dir/$name"
                break
            fi
        done

        if [[ "$override" == *.skip ]]; then
            info "Skipping $name on ${GKI_LINE:-$KERNEL_VERSION}: $(head -n1 "$override")"
            skipped=$((skipped + 1))
            continue
        fi

        if [[ -n "$override" ]]; then
            info "Using $(basename "$(dirname "$override")") variant of $name"
            patch="$override"
        fi

        if ! apply_patch_file "$patch"; then
            failed=$((failed + 1))
            patch_failed "$(basename "$patch")"
        fi
    done

    local total=$((${#patches[@]} - skipped))
    [[ $failed -eq 0 ]] && success "All patches applied successfully" || warning "Applied $((total - failed))/$total patches, $failed failed"
    return $failed
}

# Vendor modules carry a checksum (CRC) of every kernel symbol they use, and stock
# GKI refuses a module whose checksums don't match. So does this kernel, unless
# FORCE_LOAD=true: then a mismatch is only logged and the module runs against
# kernel structures that may have changed under it. Within a KMI generation
# nothing should mismatch (stock kernels back to January 2022 and r54 agree on
# every line), and across generations a refused module is easier to recognize than
# a crash. It's for phones whose maker changed the KMI.
setup_module_version_check() {
    if [ "${FORCE_LOAD:-false}" != "true" ]; then
        info "Modules with mismatched symbol versions are refused, as on stock GKI (FORCE_LOAD=true loads them)"
        return 0
    fi

    local file
    for file in kernel/module/version.c kernel/module.c; do
        [ -f "$file" ] && break
    done

    python3 - "$file" <<'PYEOF'
import re
import sys

path = sys.argv[1]

with open(path, "r") as f:
    content = f.read()

# The pr_warn(...) + return 0; pair at check_version()'s bad_version label. The
# message is unique to that function in both 5.10 (kernel/module.c) and 6.1+
# (kernel/module/version.c).
pattern = re.compile(
    r'(pr_warn\("%s: disagrees about version of symbol %s)(\\n",\s*'
    r'info->name, symname\);\s*)return 0;'
)
new_content, n = pattern.subn(r'\1, but ignore...\2return 1;', content, count=1)

if n == 0:
    print("PATCH_PATTERN_NOT_FOUND", file=sys.stderr)
    sys.exit(1)

with open(path, "w") as f:
    f.write(new_content)
PYEOF

    if [[ $? -eq 0 ]]; then
        success "Modules with mismatched symbol versions are loaded anyway ($file)"
    else
        warning "FORCE_LOAD: check_version() in $file is not in the expected shape"
        return 1
    fi
}

# Same change as 0019-wakeup-Avoid-excessive-s2idle-wake-attempts-in.patch,
# done by matching pm_system_wakeup()'s statements instead of diff context,
# so vendor/Android lines around them (e.g. suspend_abort_fs_sync()) don't
# break it. Only call s2idle_wake() on the first pending abort.
apply_s2idle_wake_gate() {
    local file="drivers/base/power/wakeup.c"

    if [[ ! -f "$file" ]]; then
        warning "$file not found - skipping s2idle wake gate"
        return 0
    fi

    python3 - "$file" <<'PYEOF'
import re
import sys

path = sys.argv[1]
src = open(path).read()

m = re.search(r'^void pm_system_wakeup\(void\)\n\{\n(.*?)^\}\n', src, re.M | re.S)
if not m:
    print("FUNC_NOT_FOUND", file=sys.stderr)
    sys.exit(1)

body = m.group(1)
if "atomic_inc_return_relaxed(&pm_abort_suspend)" in body:
    sys.exit(2)

inc = "\tatomic_inc(&pm_abort_suspend);\n"
wake = "\ts2idle_wake();\n"
if body.count(inc) != 1 or body.count(wake) != 1 or body.index(inc) > body.index(wake):
    sys.stderr.write("UNEXPECTED_BODY\n" + m.group(0))
    sys.exit(1)

new_body = ("\tunsigned int abort_count;\n\n"
            + body.replace(inc, "\tabort_count = atomic_inc_return_relaxed(&pm_abort_suspend);\n")
                  .replace(wake, "\tif (abort_count == 1)\n\t\ts2idle_wake();\n"))
src = src[:m.start(1)] + new_body + src[m.end(1):]
open(path, "w").write(src)
PYEOF

    local rc=$?
    if [[ $rc -eq 2 ]]; then
        success "s2idle wake gate already present in $file"
    elif [[ $rc -eq 0 ]]; then
        success "s2idle wake gate applied to $file"
        sed -n '/^void pm_system_wakeup(void)/,/^}/p' "$file"
    else
        warning "s2idle wake gate not applied: pm_system_wakeup() in $file is not in the expected shape (see above)"
        return 1
    fi
}

apply_extract_cert_key_pass_patch() {
    local file="certs/extract-cert.c"

    if [[ ! -f "$file" ]]; then
        warning "extract-cert.c not found - skipping key_pass patch"
        return 0
    fi

    if grep -q "ifdef USE_PKCS11_ENGINE" "$file" && grep -qB2 "static const char \*key_pass;" "$file" | grep -q "ifdef USE_PKCS11_ENGINE"; then
        success "extract-cert key_pass patch already applied"
        return 0
    fi

    sed -i '/^static const char \*key_pass;/i #ifdef USE_PKCS11_ENGINE' "$file"
    sed -i '/^static const char \*key_pass;/a #endif' "$file"

    sed -i 's/^\([[:space:]]*\)if (key_pass)$/\1#ifdef USE_PKCS11_ENGINE\n\1if (key_pass)/' "$file"
    sed -i '/ERR(!ENGINE_ctrl_cmd_string(e, "PIN", key_pass, 0), "Set PKCS#11 PIN");/a #endif' "$file"

    success "extract-cert key_pass patch applied via sed"
}

# nethunter.config turns on CONFIG_MAC80211_MESH (802.11s mesh for USB Wi-Fi
# adapters), which raises LL_MAX_HEADER from 96 to 128. That sizes the header
# cache in every neighbour entry (struct hh_cache), so it changes the layout of
# struct neighbour and the symbol CRCs (KMI) of most networking, device, crypto
# and perf exports. mac80211 asks for its mesh headroom through
# dev->needed_headroom and grows a short buffer itself, so keep stock GKI's 96
# and leave mesh support on.
keep_gki_ll_max_header() {
    local file="include/linux/netdevice.h"
    local mesh_check='^# if defined(CONFIG_MAC80211_MESH)$'

    if grep -q "NovaGKI: GKI's LL_MAX_HEADER" "$file"; then
        success "LL_MAX_HEADER already kept at GKI's value"
        return 0
    fi

    if ! grep -q "$mesh_check" "$file"; then
        warning "MAC80211_MESH check for LL_MAX_HEADER not found in $file - skipping"
        return 0
    fi

    sed -i "s|$mesh_check|# if 0 /* NovaGKI: GKI's LL_MAX_HEADER even with CONFIG_MAC80211_MESH */|" "$file"
    success "LL_MAX_HEADER kept at GKI's value with mesh enabled"
}

# CONFIG_CC_HAS_COUNTED_BY needs clang 19.1.3+, so it is off in Google's GKI
# builds (clang 18) and on with this build's newer clang. Then __counted_by()
# expands to an attribute that genksyms includes in type signatures, which
# changes the CRCs of every export whose types reach an annotated struct (on
# 6.6: icc_set_bw, icc_put, of_icc_get and the other struct icc_path users).
# The attribute doesn't change layout, so hide it from genksyms only: the CRCs
# match GKI's and the compiler keeps the bounds checks. 6.12 computes CRCs from
# DWARF (gendwarfksyms), where this has no effect; 5.10-6.1 have no such macro.
hide_counted_by_from_genksyms() {
    local file="include/linux/compiler_types.h"

    if grep -q "NovaGKI: __counted_by hidden from genksyms" "$file" 2>/dev/null; then
        success "__counted_by already hidden from genksyms"
        return 0
    fi

    if ! grep -A1 '^#ifdef CONFIG_CC_HAS_COUNTED_BY$' "$file" 2>/dev/null | grep -q '^# define __counted_by(member)'; then
        info "No CONFIG_CC_HAS_COUNTED_BY __counted_by in $file - nothing to hide"
        return 0
    fi

    sed -i '/^#ifdef CONFIG_CC_HAS_COUNTED_BY$/{N;s|^#ifdef CONFIG_CC_HAS_COUNTED_BY\n\(# define __counted_by(member)\)|#if defined(CONFIG_CC_HAS_COUNTED_BY) \&\& !defined(__GENKSYMS__) /* NovaGKI: __counted_by hidden from genksyms, GKI CRCs */\n\1|}' "$file"
    if grep -q "NovaGKI: __counted_by hidden from genksyms" "$file"; then
        success "__counted_by hidden from genksyms (GKI's KMI CRCs)"
    else
        warning "Could not hide __counted_by from genksyms in $file"
    fi
}

# Use the stack protector mode GKI's own build uses. arm64 switches to per-task
# canaries (STACKPROTECTOR_PER_TASK) whenever the compiler supports
# -mstack-protector-guard=sysreg. Google builds 5.10 with clang 12, which
# doesn't, so GKI 5.10 has one global canary, __stack_chk_guard, that every
# stack-protected vendor module links against. With this build's newer clang
# the symbol disappears and those modules fail to load ("Unknown symbol"),
# which force-loading can't help. When the GKI ABI lists __stack_chk_guard,
# keep the global canary.
keep_gki_stack_protector() {
    local file="arch/arm64/Kconfig" abi=""
    local candidate

    for candidate in android/abi_gki_aarch64.xml android/abi_gki_aarch64.stg gki/aarch64/abi.stg; do
        [[ -f "$candidate" ]] && { abi="$candidate"; break; }
    done
    if [[ -z "$abi" ]] || ! grep -qE "name: \"__stack_chk_guard\"|name='__stack_chk_guard'" "$abi"; then
        info "GKI uses per-task stack canaries on this line - keeping them"
        return 0
    fi

    if grep -q "NovaGKI: GKI's global stack canary" "$file"; then
        success "Global stack canary already kept"
        return 0
    fi

    sed -i "/^config STACKPROTECTOR_PER_TASK$/{n;s|^\tdef_bool y$|\t# NovaGKI: GKI's global stack canary (exports __stack_chk_guard)\n\tdef_bool n|}" "$file"
    if grep -q "NovaGKI: GKI's global stack canary" "$file"; then
        success "Global stack canary kept: __stack_chk_guard exported as in GKI"
    else
        warning "Could not keep the global stack canary in $file"
    fi
}

# 6.12 sizes its LSM hook tables at compile time from the LSMs it knows
# (MAX_LSM_COUNT in include/linux/lsm_count.h), one static call slot per LSM
# for each hook. Baseband Guard isn't one of them, so at boot the kernel runs
# out of slots ("out of LSM static calls!?") and drops the LSM after it in
# CONFIG_LSM's order, the BPF LSM. KernelSU (BakaSU) adds its "ksu" hooks after
# boot, which on 6.12 need a free slot too, or the kernel panics ("Ran out of
# static slots"). Count both. The tables aren't part of the KMI, and an unused
# slot costs a few bytes. Older lines keep LSM hooks in lists, with no limit.
count_extra_lsms() {
    local file=include/linux/lsm_count.h lsm cfg

    [[ -f "$file" ]] || return 0
    for lsm in BBG:BBG KSU:KSU; do
        cfg="${lsm#*:}"; lsm="${lsm%%:*}"
        if ! grep -q "${lsm}_LSM_ENABLED" "$file"; then
            sed -i \
                -e "/^#define __COUNT_LSMS(/i #if IS_ENABLED(CONFIG_$cfg) /* NovaGKI */\n#define ${lsm}_LSM_ENABLED 1,\n#else\n#define ${lsm}_LSM_ENABLED\n#endif\n" \
                -e "s/^\([[:space:]]*\)CAPABILITIES_ENABLED\([[:space:]]*\)\\\\\$/&\n\1${lsm}_LSM_ENABLED\2\\\\/" \
                "$file"
        fi
        # Both the definition and its use in MAX_LSM_COUNT
        if ! grep -q "^#define ${lsm}_LSM_ENABLED 1,$" "$file" \
            || ! grep -qE "^[[:space:]]+${lsm}_LSM_ENABLED[[:space:]]*\\\\$" "$file"; then
            error "Couldn't add $lsm to MAX_LSM_COUNT in $file: the kernel would drop an LSM at boot"
            return 1
        fi
    done
    success "Baseband Guard and KernelSU counted in MAX_LSM_COUNT"
}

# DroidSpaces and NetHunter turn on System V IPC, and with it IPC namespaces
# (CONFIG_IPC_NS). Rust binder's binderfs (rust_binder.ko, a GKI module on
# 6.12+) then calls put_ipc_ns() and compares with &init_ipc_ns, which the
# kernel doesn't export (the C binderfs is built in), so modpost stops the
# build. Export both, GPL-only. Stock GKI has no System V IPC, so neither file
# is built there; and new exports don't change any existing symbol's CRC.
export_ipc_ns_for_rust_binder() {
    local file

    if [[ ! -f drivers/android/binder/rust_binderfs.c ]]; then
        info "No Rust binderfs on this line - IPC namespace exports not needed"
        return 0
    fi

    for file in ipc/msgutil.c ipc/namespace.c; do
        grep -q "NovaGKI: for rust_binder.ko" "$file" && continue
        sed -i '/^#include <linux\/ipc_namespace.h>$/a #include <linux/export.h>' "$file"
    done
    if ! grep -q "NovaGKI: for rust_binder.ko" ipc/msgutil.c; then
        sed -i '/^struct ipc_namespace init_ipc_ns = {$/,/^};$/{/^};$/a EXPORT_SYMBOL_GPL(init_ipc_ns); /* NovaGKI: for rust_binder.ko with IPC namespaces */
}' ipc/msgutil.c
    fi
    if ! grep -q "NovaGKI: for rust_binder.ko" ipc/namespace.c; then
        sed -i '/^void put_ipc_ns(struct ipc_namespace \*ns)$/,/^}$/{/^}$/a EXPORT_SYMBOL_GPL(put_ipc_ns); /* NovaGKI: for rust_binder.ko with IPC namespaces */
}' ipc/namespace.c
    fi

    if grep -q "^EXPORT_SYMBOL_GPL(init_ipc_ns);" ipc/msgutil.c && grep -q "^EXPORT_SYMBOL_GPL(put_ipc_ns);" ipc/namespace.c; then
        success "init_ipc_ns and put_ipc_ns exported for rust_binder.ko"
    else
        warning "Could not export init_ipc_ns/put_ipc_ns: rust_binder.ko may fail modpost with System V IPC on"
    fi
}

# NetHunter's rtw88 driver: lwfinger/rtw88 (our fork of it), which is laid
# out to be built outside a kernel tree (modules rtw_*, one Makefile that
# forces every option on). In the tree it replaces the kernel's own rtw88,
# with the in-tree Kconfig and Makefile from kernel-patches/nethunter/rtw88
# (modules rtw88_*, as the kernel names them, so WirelessKSU finds them). A
# source the fork gains that the Makefile doesn't list is warned about.
install_rtw88() {
  local repo="$1" ref="$2" dir="drivers/net/wireless/realtek/rtw88"
  local intree="$KERNEL_PATCHES/nethunter/rtw88" src missing=""

  log "Installing rtw88 from $(simplify_gh_url "$repo") | $ref"
  rm -rf rtw88-src
  if ! retry git clone -q --depth=1 -b "$ref" "$repo" rtw88-src 2>/dev/null; then
    # A commit can't be cloned at depth 1 by name: fetch it instead
    rm -rf rtw88-src
    git init -q rtw88-src && git -C rtw88-src remote add origin "$repo" &&
      retry git -C rtw88-src fetch -q --depth=1 origin "$ref" &&
      git -C rtw88-src -c advice.detachedHead=false checkout -q FETCH_HEAD || {
      error "Couldn't get rtw88 '$ref' from $repo"
      return 1
    }
  fi
  success "rtw88 at $(git -C rtw88-src rev-parse --short HEAD) ($(git -C rtw88-src log -1 --format=%cs))"

  rm -rf "$dir"
  mkdir -p "$dir"
  # The driver and its firmware; not the out-of-tree build's keys, scripts and tools
  cp rtw88-src/*.c rtw88-src/*.h "$dir/"
  [ -d rtw88-src/firmware ] && cp -r rtw88-src/firmware "$dir/"
  rm -f "$dir/convert_firmware.c" "$dir/convert_firmware.h"
  rm -rf rtw88-src
  cp "$intree/Kconfig" "$intree/Makefile" "$dir/"

  for src in "$dir"/rtw8*.c "$dir"/rtw88xxa.c; do
    src="$(basename "$src" .c)"
    grep -qE "\b${src}\.o\b" "$dir/Makefile" || missing+=" $src.c"
  done
  if [ -n "$missing" ]; then
    echo "::warning::rtw88: the fork has sources that kernel-patches/nethunter/rtw88/Makefile doesn't build:$missing"
  fi
}

# The NetHunter rtw88 driver picks mac80211 APIs by Linux version. Linux 5.19
# moved a station's HT/VHT capabilities, rates and bandwidth into sta->deflink
# (per-link data for Wi-Fi 7), and android14-5.15 has that backported, so on
# it the driver's "before 5.19" paths don't compile. Where the kernel has
# sta->deflink but reports an older version, take the driver's 5.19 paths.
# Every 5.19 check in the driver is about this one change.
adapt_rtw88_to_deflink() {
    local dir="drivers/net/wireless/realtek/rtw88"

    if ! grep -q 'struct ieee80211_link_sta deflink;' include/net/mac80211.h 2>/dev/null \
        || ! kernel_version_lt "$KERNEL_VERSION" "5.19"; then
        return 0
    fi

    sed -i -E \
        -e 's#LINUX_VERSION_CODE >= KERNEL_VERSION\(5, ?19, ?0\)#1 /* NovaGKI: this kernel has sta->deflink */#' \
        -e 's#LINUX_VERSION_CODE < KERNEL_VERSION\(5, ?19, ?0\)#0 /* NovaGKI: this kernel has sta->deflink */#' \
        "$dir"/*.c "$dir"/*.h
    success "rtw88: using the sta->deflink API backported to this $KERNEL_VERSION kernel ($(grep -l 'NovaGKI: this kernel has sta->deflink' "$dir"/*.c "$dir"/*.h | wc -l) files)"
}

# lwfinger's rtw88 uses two newer kernel APIs without a version check, and the
# 5.10 and 5.15 lines have neither:
# - usb.c calls ieee80211_purge_tx_queue(). The 6.1+ lines' mac80211 exports
#   it; 5.10's and 5.15's keep it internal, so modpost fails ("undefined!").
#   Call a copy of its body instead, on the ieee80211_free_txskb() they export.
# - main.c calls the 2-argument device_get_mac_address() of Linux 5.16+, which
#   returns 0 on success. The older one also takes the buffer length and
#   returns the buffer, or NULL without an address. 5.15 builds as C11, where
#   the call is an error. 5.10 builds as C89 with KCFLAGS=-w, which compiled it
#   silently as an implicit int function: a garbage length, and the success
#   check backwards. Call a wrapper with the new behaviour instead.
# Each is detected from the tree, not the version, so a backport is used as is.
adapt_rtw88_to_old_kernels() {
    local dir="drivers/net/wireless/realtek/rtw88" compat="" applied=() n

    if ! grep -qE 'EXPORT_SYMBOL(_GPL)?\(ieee80211_purge_tx_queue\)' net/mac80211/*.c 2>/dev/null; then
        sed -i -E 's/\bieee80211_purge_tx_queue\(/rtw_compat_purge_tx_queue(/g' "$dir"/*.c
        compat+='
/* NovaGKI: this mac80211 doesn'"'"'t export ieee80211_purge_tx_queue(); its body */
static inline void rtw_compat_purge_tx_queue(struct ieee80211_hw *hw,
					     struct sk_buff_head *skbs)
{
	struct sk_buff *skb;

	while ((skb = __skb_dequeue(skbs)))
		ieee80211_free_txskb(hw, skb);
}
'
        applied+=("ieee80211_purge_tx_queue")
    fi

    if grep -qE 'void \*device_get_mac_address\(struct device \*dev, char \*addr, int alen\)' include/linux/property.h 2>/dev/null; then
        sed -i -E 's/\bdevice_get_mac_address\(/rtw_compat_device_get_mac_address(/g' "$dir"/*.c
        compat+='
/* NovaGKI: this kernel has the pre-5.16 device_get_mac_address(), which takes
 * the buffer length and returns the buffer, or NULL without an address
 */
#include <linux/property.h>
static inline int rtw_compat_device_get_mac_address(struct device *dev, char *addr)
{
	return device_get_mac_address(dev, addr, ETH_ALEN) ? 0 : -ENOENT;
}
'
        applied+=("device_get_mac_address")
    fi

    [ -z "$compat" ] && return 0
    # Before main.h's closing include guard; every rtw88 source includes it
    n=$(grep -n '^#endif' "$dir/main.h" | tail -1 | cut -d: -f1)
    if [ -z "$n" ]; then
        error "rtw88: no include guard at the end of $dir/main.h to add the compat helpers before"
        return 1
    fi
    printf '%s' "$compat" | sed -i "$((n - 1))r /dev/stdin" "$dir/main.h"
    success "rtw88: using compat helpers for ${applied[*]} on this $KERNEL_VERSION kernel"
}

# Download a +archive tarball from Gitiles (android.googlesource.com) to $2.
# Gitiles builds the tarball while it sends it and can end the transfer early
# without an error, so curl succeeds with a cut-off file: r41's 6.12 BSU job
# failed on "gzip: stdin: unexpected end of file" extracting clang that way.
# Check the whole gzip stream and download again until it's complete. A
# transfer stalled below 100 KB/s for 2 minutes fails (and is retried)
# instead of hanging until the job times out.
download_gitiles_archive() {
    local url="$1" out="$2" attempt max=4

    for ((attempt = 1; attempt <= max; attempt++)); do
        rm -f "$out"
        if ! command curl -fsSL --speed-limit 102400 --speed-time 120 -o "$out" "$url"; then
            warning "Download of $(basename "$out") failed (attempt $attempt/$max)"
        elif ! gzip -t "$out" 2>/dev/null; then
            warning "Download of $(basename "$out") was cut off at $(du -h "$out" | cut -f1) (attempt $attempt/$max)"
        else
            return 0
        fi
        [[ $attempt -lt $max ]] && sleep $((attempt * 10))
    done
    rm -f "$out"
    return 1
}

# Google's prebuilt clang releases (AOSP platform/prebuilts/clang/host/linux-x86),
# pinned to a commit so versions later pruned from the branch stay downloadable
GKI_CLANG_REPO="https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86"
GKI_CLANG_COMMIT="70a12c4fe88940ab2b0e6d763492dffa2f07e15a"

# Lines whose stock config computes symbol CRCs from DWARF (gendwarfksyms, 6.12+)
uses_gendwarfksyms() {
    grep -q '^CONFIG_GENDWARFKSYMS=y' "$1/arch/arm64/configs/gki_defconfig" 2>/dev/null
}

# Build gendwarfksyms lines with the clang Google builds GKI with. Their
# symbol CRCs hash the type strings gendwarfksyms prints from the compiler's
# DWARF, and those depend on how the compiler lays the DWARF out, not just on
# the types: whether gendwarfksyms puts " ," between two function-pointer
# parameters depends on what it processed just before. A newer clang (Neutron,
# clang 23) lays it out differently, which changed the CRCs of
# net_ns_type_operations and the rproc_mem_entry exports from GKI's although
# the types are the same. Installs the CLANG_VERSION pinned in
# build.config.constants (e.g. r536225) into $2.
setup_gki_clang() {
    local ksrc="$1" dest="$2" ver archive

    ver=$(sed -n 's/^CLANG_VERSION=//p' "$ksrc/build.config.constants" 2>/dev/null)
    if [[ -z "$ver" ]]; then
        error "CLANG_VERSION not found in build.config.constants"
        return 1
    fi

    if [[ -x "$dest/bin/clang" ]] && "$dest/bin/clang" --version | grep -q "based on $ver)"; then
        success "Google clang $ver already installed"
        return 0
    fi

    log "Downloading Google's clang-$ver (the compiler GKI is built with)"
    archive="$(dirname "$dest")/clang-$ver.tar.gz"
    rm -rf "$dest" && mkdir -p "$dest"
    download_gitiles_archive "$GKI_CLANG_REPO/+archive/$GKI_CLANG_COMMIT/clang-$ver.tar.gz" "$archive" || {
        error "Failed to download clang-$ver from $GKI_CLANG_REPO at $GKI_CLANG_COMMIT (if this line now pins a newer clang, update GKI_CLANG_COMMIT)"
        rm -rf "$dest"
        return 1
    }
    # The Android userspace runtimes and Python are ~1.2 GB the kernel doesn't use
    tar -xzf "$archive" -C "$dest" --anchored \
        --exclude=android_libc++ --exclude=runtimes_ndk_cxx --exclude=musl --exclude=python3 || {
        error "Failed to extract clang-$ver"
        # A partial install could pass the "already installed" check next time
        rm -rf "$archive" "$dest"
        return 1
    }
    rm -f "$archive"

    if ! "$dest/bin/clang" --version | grep -q "based on $ver)"; then
        error "clang-$ver archive doesn't contain clang $ver"
        return 1
    fi
    success "Google clang: $("$dest/bin/clang" --version | head -n1)"
}

# Google's prebuilt Rust toolchains (AOSP platform/prebuilts/rust), pinned to
# a commit like the clang above. GKI's Rust code has to be built with these:
# CONFIG_RUST_INLINE_HELPERS links clang-compiled C helpers into the Rust code
# as LLVM bitcode, so rustc must be on the same LLVM as GKI's clang. Upstream
# rustc 1.82.0 (LLVM 19.1.1) with clang r536225 (LLVM 19.0.1) compiled 6.12's
# Rust ashmem init into a trap right after its first lock, and every boot
# panicked (r32); Android's 1.82.0 (LLVM 19.0.1) compiles it correctly.
# Take the exact build the source names, patch level (.pN) included: 1.82.0.p2
# fixes incorrect unwind tables. main-kernel-2025 is the branch that has them.
GKI_RUST_REPO="https://android.googlesource.com/platform/prebuilts/rust"
GKI_RUST_COMMIT="5c78b1e636b2bf68d46a6980437590fddca64147"  # main-kernel-2025

# This doesn't make a phone's own rust_binder.ko load, and nothing here can.
# Google names Rust symbols its own way (RUSTC_FORCE_RUSTC_VERSION=rustc-android
# in kernel/build), but the names and CRCs also change with the kernel's Rust
# source and config, so that module only fits the kernel it was built with. Of
# the 71 Rust symbols a Pixel 10's 6.12.81 module needs, Google's unmodified
# 6.12.92 lacks 4 and has other CRCs for 24. A phone that boots with
# binder.impl=rust falls back to C binder, as Google designed. Don't set that
# variable: a FORCE_LOAD kernel would then load the mismatched binder driver.

# 6.12+ GKI builds parts of the kernel in Rust: ashmem (CONFIG_ASHMEM depends
# on RUST), the Rust binder module and its vendor hooks. Without a Rust
# toolchain Kconfig quietly drops CONFIG_RUST, so those go missing: no
# /dev/ashmem, and vendor modules using RUST_BINDER_LAYOUT, the Rust binder
# hooks or the ashmem exports can't load. Install Google's rustc for the
# version the branch pins in build.config.constants (with the library sources
# the kernel builds core/alloc from) and bindgen (generates the C bindings).
# Fails rather than fall back to another rustc, which can build a kernel that
# doesn't boot.
setup_rust_toolchain() {
    local ksrc="$1" bindgen_ver="0.69.5" ver rustc_ver dest archive libdir

    if ! grep -q '^CONFIG_RUST=y' "$ksrc/arch/arm64/configs/gki_defconfig" 2>/dev/null; then
        info "No Rust in this line's GKI config - skipping the Rust toolchain"
        return 0
    fi

    # rustc --version doesn't name Android's patch level (1.82.0.p2 says
    # 1.82.0-dev), so the install directory does
    ver=$(sed -n 's/^RUSTC_VERSION=//p' "$ksrc/build.config.constants" 2>/dev/null)
    rustc_ver="${ver%.p[0-9]*}"
    if [[ -z "$ver" ]]; then
        error "RUSTC_VERSION not found in build.config.constants"
        return 1
    fi

    # Keep the toolchain inside the work dir: build.sh's disk cleanup before the
    # kernel build deletes ~/.cargo and ~/.rustup, and Kconfig re-checks Rust then
    dest="${WORKDIR:-$PWD}/.rust/android-$ver"
    export CARGO_HOME="${WORKDIR:-$PWD}/.rust/cargo"
    if [[ -x "$dest/bin/rustc" ]] && "$dest/bin/rustc" --version | grep -q "^rustc $rustc_ver"; then
        success "Google Rust $ver already installed"
    else
        log "Downloading Google's Rust $ver (the toolchain GKI's Rust code is built with)"
        archive="${WORKDIR:-$PWD}/.rust/rust-$ver.tar.gz"
        rm -rf "$dest" && mkdir -p "$dest"
        if ! download_gitiles_archive "$GKI_RUST_REPO/+archive/$GKI_RUST_COMMIT/linux-x86/$ver.tar.gz" "$archive"; then
            error "Failed to download Rust $ver from $GKI_RUST_REPO at $GKI_RUST_COMMIT (if this line now pins a newer Rust, update GKI_RUST_COMMIT)"
            rm -rf "$archive" "$dest"
            return 1
        fi
        # Only the host compiler and its libraries, the host std (proc macros)
        # and the library sources: the other targets' std are most of the archive
        if ! tar -xzf "$archive" -C "$dest" --wildcards bin/rustc bin/rustdoc bin/rustfmt bin/cargo \
            lib64 'lib/lib*.so' lib/rustlib/src lib/rustlib/x86_64-unknown-linux-gnu lib/rustlib/etc; then
            error "Failed to extract Rust $ver"
            # A partial install could pass the "already installed" check next time
            rm -rf "$archive" "$dest"
            return 1
        fi
        rm -f "$archive"
        if ! "$dest/bin/rustc" --version | grep -q "^rustc $rustc_ver"; then
            error "Rust $ver archive doesn't contain rustc $rustc_ver: $("$dest/bin/rustc" --version 2>&1)"
            return 1
        fi
    fi
    export PATH="$dest/bin:$CARGO_HOME/bin:$PATH"
    unset RUSTUP_TOOLCHAIN

    if ! bindgen --version 2>/dev/null | grep -q " $bindgen_ver$"; then
        if ! RUSTC="$dest/bin/rustc" cargo install bindgen-cli --version "$bindgen_ver" --locked; then
            error "bindgen $bindgen_ver install failed"
            return 1
        fi
    fi

    # bindgen loads libclang at runtime; use the compiler's own when it ships one
    libdir="$(dirname "$(command -v clang)")/../lib"
    if compgen -G "$libdir/libclang.so*" >/dev/null; then
        export LIBCLANG_PATH="$(cd "$libdir" && pwd)"
    fi

    success "Rust toolchain: $ver, $(rustc --version), $(bindgen --version), libclang from ${LIBCLANG_PATH:-the system}"
}

# Zero heap memory on free by default without CONFIG_INIT_ON_FREE_DEFAULT_ON.
# That option declares the exported init_on_free static key as
# static_key_true instead of GKI's static_key_false, which changes its KMI
# CRC, and a stock-built module calling want_init_on_free() reads it as off.
# The kernel turns the key on or off at boot from _init_on_free_enabled_early,
# which defaults to that option; default it to true instead. Same behavior
# (init_on_free=0 still turns it off) with GKI's symbol.
default_init_on_free_on() {
    local decl='^static bool _init_on_free_enabled_early __read_mostly$'
    local file

    for file in mm/mm_init.c mm/page_alloc.c; do
        [[ -f "$file" ]] && grep -q "$decl" "$file" || continue
        if ! grep -q "NovaGKI: init_on_free on by default" "$file"; then
            # The initializer is on the line after the declaration
            sed -i "/$decl/{n;s|= IS_ENABLED(CONFIG_INIT_ON_FREE_DEFAULT_ON);|= true; /* NovaGKI: init_on_free on by default, GKI's KMI */|}" "$file"
        fi
        if grep -q "NovaGKI: init_on_free on by default" "$file"; then
            success "init_on_free on by default ($file)"
            return 0
        fi
    done

    warning "init_on_free default not found - init_on_free stays off by default"
}

fix_task_mmu_corruption() {
    local file="fs/proc/task_mmu.c"
    local patch="$KERNEL_PATCHES/susfs/0001-fix-sync-task_mmu.c-SuSFS-patch-with-upstream.patch"

    if [[ ! -f "$file" ]]; then
        warning "task_mmu.c not found, skipping fix"
        return 0
    fi

    git checkout -- "$file"
    apply_patch_file "$patch"
}

fix_namespace_susfs_mount() {
    local file="fs/namespace.c"

    if [[ ! -f "$file" ]]; then
        warning "namespace.c not found - skipping fix"
        return 0
    fi

    if grep -q "#define CL_COPY_MNT_NS" "$file" && grep -q "extern struct static_key_true susfs_is_sdcard_android_data_not_decrypted" "$file"; then
        success "namespace.c SuSFS mount definitions already applied"
        return 0
    fi

    sed -i '/#include <linux\/mnt_idmapping.h>/a #ifdef CONFIG_KSU_SUSFS_SUS_MOUNT\n#include <linux/susfs_def.h>\n#endif' "$file"

    sed -i '/#include "internal.h"/a \\n#ifdef CONFIG_KSU_SUSFS_SUS_MOUNT\nextern bool susfs_is_current_ksu_domain(void);\nextern struct static_key_true susfs_is_sdcard_android_data_not_decrypted;\n\n#define CL_COPY_MNT_NS BIT(25)\n\n#endif' "$file"

    success "namespace.c SuSFS mount definitions added via sed"
}

cleanup_abi_gki_protected_exports() {
    local files_found=0

    for path in "android" "."; do
        if [[ -d "$path" ]] && compgen -G "$path/*protected_exports*" > /dev/null; then
            # The KMI check still needs to know which symbols those modules export
            mkdir -p "$KMI_REF_DIR"
            cp "$path"/*protected_exports* "$KMI_REF_DIR/"
            rm -rf "$path"/*protected_exports*
            files_found=1
        fi
    done

    if [[ $files_found -eq 0 ]]; then
        success "No ABI GKI protected exports files found to remove"
    else
        success "Removed ABI GKI protected exports file(s)"
    fi
}

# pahole's source: kernel.org, then its GitHub mirror (Arnaldo Carvalho de
# Melo's acmel/dwarves, the same history, a few commits behind). GitHub's
# runners sometimes can't reach git.kernel.org for a while (run 51's clones
# timed out there), and a build that only tried kernel.org went on without
# pahole.
PAHOLE_REPOS="${PAHOLE_REPOS-https://git.kernel.org/pub/scm/devel/pahole/pahole.git https://github.com/acmel/dwarves.git}"
# Tries per source, and seconds a try may take before it counts as failed
PAHOLE_CLONE_TRIES="${PAHOLE_CLONE_TRIES:-2}"
PAHOLE_CLONE_TIMEOUT="${PAHOLE_CLONE_TIMEOUT:-180}"

# Shallow-clone pahole's master into $1 from the first of PAHOLE_REPOS that
# gives it. A try that hangs (no connection, or below 1 KB/s for a minute) is
# stopped and counted as failed, instead of waiting out TCP's timeouts.
clone_pahole() {
    local dir="$1" repo try

    for repo in $PAHOLE_REPOS; do
        for ((try = 1; try <= PAHOLE_CLONE_TRIES; try++)); do
            rm -rf "$dir"
            # timeout runs the git binary, not the git() wrapper with its 5 tries
            if timeout "$PAHOLE_CLONE_TIMEOUT" git -c http.lowSpeedLimit=1024 -c http.lowSpeedTime=60 \
                clone -q --depth=1 "$repo" "$dir"; then
                success "pahole: cloned $(git -C "$dir" log -1 --format='%h (%cs)') from $repo"
                if [[ "$repo" != "${PAHOLE_REPOS%% *}" ]]; then
                    echo "::warning::pahole: ${PAHOLE_REPOS%% *} didn't give the clone, so pahole comes from $repo"
                fi
                return 0
            fi
            warning "pahole: clone from $repo failed (try $try/$PAHOLE_CLONE_TRIES)"
            [[ $try -lt $PAHOLE_CLONE_TRIES ]] && sleep 15
        done
    done
    rm -rf "$dir"
    error "pahole: couldn't clone it from any of $PAHOLE_REPOS"
    return 1
}

build_and_install_pahole() {
    local pahole_dir="$HOME/.local/src/pahole"
    local install_prefix="$HOME/.local"
    local bin_dir="$install_prefix/bin"
    local lib_dir="$install_prefix/lib"
    local start_dir
    start_dir="$(pwd)"

    export CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache}"
    export PATH="$bin_dir:$PATH"
    export LD_LIBRARY_PATH="$lib_dir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

    mkdir -p "$bin_dir" "$CCACHE_DIR"

    if command -v apt-get >/dev/null 2>&1; then
        sudo apt-get remove -y --purge dwarves pahole 2>/dev/null || true
        sudo apt-get autoremove -y 2>/dev/null || true
        hash -r
    fi

    local missing=()
    for pkg in cmake libdw-dev libelf-dev zlib1g-dev; do
        if ! dpkg -s "$pkg" &>/dev/null; then
            missing+=("$pkg")
        fi
    done
    if (( ${#missing[@]} )); then
        sudo apt-get update -qq
        sudo apt-get install -y -qq "${missing[@]}" || {
            error "failed to install build deps: ${missing[*]}"
            return 1
        }
    fi

    clone_pahole "$pahole_dir" || return 1

    local build_dir="$pahole_dir/build"
    rm -rf "$build_dir"
    mkdir -p "$build_dir"
    cd "$build_dir" || return 1

    cmake \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$install_prefix" \
        -DCMAKE_C_COMPILER_LAUNCHER=ccache \
        -DCMAKE_CXX_COMPILER_LAUNCHER=ccache \
        -DCMAKE_INSTALL_RPATH="$lib_dir" \
        -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON \
        -D__LIB=lib \
        .. || {
        error "cmake failed"
        cd "$start_dir"
        return 1
    }

    make -j"$(nproc)" || {
        error "pahole build failed"
        cd "$start_dir"
        return 1
    }

    make install || {
        error "pahole install failed"
        cd "$start_dir"
        return 1
    }

    cd "$start_dir"

    hash -r
    if ! command -v pahole >/dev/null 2>&1; then
        error "pahole not found in PATH after install"
        return 1
    fi
    if ! pahole --version >/dev/null 2>&1; then
        error "pahole found but fails to run (check LD_LIBRARY_PATH/rpath)"
        return 1
    fi

    success "pahole $(pahole --version | head -1) installed to $bin_dir"
    return 0
}

# Upstream 5.10.276 and 5.15.227 made vfs_statx() check vfs_getattr()'s error
# before using its result ("if (error) goto out_path;"). SuSFS's vfs_statx hunk
# (KernelSU's su-compat stat hook, and the sus_kstat check right after
# vfs_getattr) still has the old context, so it's rejected and those hooks were
# left out of the kernel. Rebase SuSFS's own rejected hunk onto the new
# context, so it stays whatever SuSFS ships, and apply it: its sus_kstat check
# then runs after the error check, where the result is valid. Hunks it can't
# place stay in the .rej for apply_susfs_patches to report.
fix_susfs_vfs_statx_getattr_check() {
    local rej="fs/stat.c.rej" fix="fs/stat.c.statx-fix" keep="fs/stat.c.rej-keep" n

    [ -f "$rej" ] || return 0
    n=$(python3 - "$rej" "$fix" "$keep" <<'PY'
import re, sys
rej, fix, keep = sys.argv[1:4]
lines = open(rej).read().split("\n")
if lines and lines[-1] == "":
    lines.pop()
head, hunks = lines[:2], []
for l in lines[2:]:
    if l.startswith("@@ "):
        hunks.append([l])
    elif hunks:
        hunks[-1].append(l)
getattr_line = " \terror = vfs_getattr(&path, stat, request_mask, flags);"
moved, kept = [], []
for h in hunks:
    if getattr_line not in h:
        kept.append(h)
        continue
    i = h.index(getattr_line)
    h[i + 1:i + 1] = [" \tif (error)", " \t\tgoto out_path;"]
    m = re.match(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@(.*)$", h[0])
    old, new = int(m.group(2) or 1) + 2, int(m.group(4) or 1) + 2
    h[0] = f"@@ -{m.group(1)},{old} +{m.group(3)},{new} @@{m.group(5)}"
    moved.append(h)
for path, hs in ((fix, moved), (keep, kept)):
    if hs:
        open(path, "w").write("\n".join(head + [l for h in hs for l in h]) + "\n")
print(len(moved))
PY
) || { warning "SuSFS: couldn't read $rej to rebase its vfs_statx hunk"; return 0; }

    if [ "${n:-0}" -eq 0 ]; then
        rm -f "$fix" "$keep"
        return 0
    fi
    if patch -p0 --fuzz=0 --dry-run --no-backup-if-mismatch -s < "$fix" >/dev/null 2>&1 &&
        patch -p0 --fuzz=0 --no-backup-if-mismatch -s < "$fix"; then
        if [ -f "$keep" ]; then mv "$keep" "$rej"; else rm -f "$rej"; fi
        success "SuSFS: applied its vfs_statx hook on this kernel's vfs_getattr() error check"
    else
        warning "SuSFS: its vfs_statx hunk doesn't apply on this kernel's vfs_statx() either"
        rm -f "$keep"
    fi
    rm -f "$fix"
    return 0
}

apply_susfs_patches() {
    local rej_before rej_left

    log "Applying SUSFS patches"

    cp -R $SUSFS_PATCHES/fs/* ./fs
    cp -R $SUSFS_PATCHES/include/linux/* ./include/linux/

    rej_before="$(find . -name '*.rej' -not -path './.git/*' | sort)"
    if ! patch -p1 --fuzz=3 < "$SUSFS_PATCHES/50_add_susfs_in_${SUSFS_PATCH}.patch"; then
        if [ "$KERNEL_KMI" = "android13-5.15" ]; then
            fix_namespace_susfs_mount
        fi
        fix_susfs_vfs_statx_getattr_check
    fi

    # Whatever's still rejected is a SuSFS hook this kernel is built without:
    # say so in the run's summary instead of only in the patch output
    rej_left="$(comm -13 <(printf '%s\n' "$rej_before") <(find . -name '*.rej' -not -path './.git/*' | sort) | sed 's#^\./##' | xargs)"
    if [ -n "$rej_left" ]; then
        warning "SuSFS: patch hunks still rejected, so missing from this kernel: $rej_left"
        echo "::warning::SuSFS: patch hunks didn't apply on $GKI_LINE and are missing from the kernel ($rej_left)"
    fi

    if [ "$KERNEL_VERSION" = "6.12" ]; then
      fix_task_mmu_corruption
    fi

    SUSFS_VERSION=$(grep -E '^#define SUSFS_VERSION' ./include/linux/susfs.h | cut -d' ' -f3 | sed 's/"//g')
    echo "SUSFS_VERSION=$SUSFS_VERSION" >> $GITHUB_ENV
}

# FinaSU's path hiding (d98db12, 24 Dec 2026) calls two SuSFS functions
# in feature/path_hide.c that no SuSFS branch has in that form:
# - susfs_is_fuse_dirent_sus_path() doesn't exist, so the kernel doesn't link
#   (6.1-FSU in run 55)
# - susfs_is_inode_sus_path() takes only the inode, but on 6.6+ FinaSU declares
#   it with a mnt_idmap first. C links that without a word, and SuSFS would read
#   the mnt_idmap as an inode
# Both are asked about a directory entry: the first one when its inode isn't in
# memory, which SuSFS's own readdir hooks show as it is, so do the same. FinaSU's
# manager refuses to turn path hiding on while SuSFS runs, so nothing is lost.
# Each is only changed while this kernel's SuSFS doesn't match it, so once FinaSU
# or SuSFS fixes it, nothing is. Run after apply_susfs_patches.
fix_finasu_path_hide_susfs() {
  local src="drivers/kernelsu/feature/path_hide.c"
  local fuse='extern bool susfs_is_fuse_dirent_sus_path(struct super_block *sb, u64 ino);'
  local idmap='extern bool susfs_is_inode_sus_path(struct mnt_idmap *idmap, struct inode *inode);'

  [ -f "$src" ] || return 0

  if grep -q 'susfs_is_fuse_dirent_sus_path(' "$src" && ! grep -q 'NovaGKI: not in SuSFS' "$src" &&
    ! grep -rq 'susfs_is_fuse_dirent_sus_path(' fs include/linux/susfs*.h; then
    if ! grep -qxF "$fuse" "$src"; then
      error "FinaSU: $src calls susfs_is_fuse_dirent_sus_path(), which SuSFS doesn't have, and declares it in a way this fix doesn't know"
      return 1
    fi
    sed -i 's/^extern bool susfs_is_fuse_dirent_sus_path(struct super_block \*sb, u64 ino);$/static inline bool susfs_is_fuse_dirent_sus_path(struct super_block *sb, u64 ino)\n{\n    return false; \/* NovaGKI: not in SuSFS *\/\n}/' "$src"
    success "FinaSU: path hiding does without susfs_is_fuse_dirent_sus_path(), which SuSFS doesn't have"
  fi

  if grep -qF "$idmap" "$src" && grep -q 'susfs_is_inode_sus_path(struct inode \*inode)' fs/susfs.c; then
    sed -i -e 's/susfs_is_inode_sus_path(struct mnt_idmap \*idmap, struct inode \*inode)/susfs_is_inode_sus_path(struct inode *inode)/' \
      -e 's/susfs_is_inode_sus_path(file_mnt_idmap(dir), inode)/susfs_is_inode_sus_path(inode)/' "$src"
    success "FinaSU: path hiding calls susfs_is_inode_sus_path() with only the inode, as SuSFS has it"
  fi
}

# BakaSU injects its own SELinux types ("ksu"/"ksu_file") and every module
# sepolicy.rule type (e.g. "xposed_file"/"xposed_data") through add_type()/
# add_rule_raw() in kernel/selinux/sepolicy.c, but — unlike stock KernelSU via
# 10_enable_susfs_for_ksu.patch — it never registers them with SuSFS. Without
# that registration SuSFS's selinuxfs context/access hooks have nothing to hide,
# so the DirtySepolicy oracle still validates u:r:ksu:s0 etc. even with
# selinux_hide enabled. Wire the two injection chokepoints to SuSFS. No-op when
# BakaSU already does this upstream (grep guard) or on non-SuSFS builds.
register_bakasu_susfs_types() {
    local ksu_dir="KernelSU"
    local sepolicy="$ksu_dir/kernel/selinux/sepolicy.c"
    local patch="$PATCHES_DIR/0001-feat-susfs-register-injected-sepolicy-types.patch"
    local start="$PWD"

    if [ ! -f "$sepolicy" ]; then
        error "BakaSU sepolicy.c not found at $sepolicy"
        return 1
    fi

    if grep -q "susfs_add_sus_type" "$sepolicy"; then
        success "BakaSU already registers injected sepolicy types with SuSFS, skipping"
        return 0
    fi

    log "Wiring BakaSU sepolicy injection into SuSFS (sus_type + avd spoof)"
    cd "$ksu_dir"
    if ! apply_patch_file "$patch"; then
        cd "$start"
        error "Failed to register BakaSU injected sepolicy types with SuSFS"
        return 1
    fi
    cd "$start"
    success "BakaSU sepolicy types registered with SuSFS"
}

clone_susfs() {
    DEPTH=${1:-1}
    local pin="${GKI_SUSFS_COMMIT[${GKI_LINE:-$KERNEL_VERSION}]:-}"

    if [ ! -d "$SUSFS_DIR" ]; then
        if [ -n "$pin" ]; then
            log "Cloning $SUSFS_URL (branch $SUSFS_BRANCH) to pin commit $pin"
            git clone -q --single-branch -b "$SUSFS_BRANCH" "$SUSFS_URL" "$SUSFS_DIR"
        else
            log "Cloning $SUSFS_URL (branch $SUSFS_BRANCH, depth $DEPTH, no pin)"
            git clone --depth=$DEPTH -q "$SUSFS_URL" -b "$SUSFS_BRANCH" "$SUSFS_DIR"
        fi
    else
        log "$SUSFS_DIR already exists, reusing existing clone"
    fi

    if [ -n "$pin" ]; then
        git -C "$SUSFS_DIR" fetch -q origin "$pin" 2>/dev/null || true
        if ! git -C "$SUSFS_DIR" checkout -q "$pin"; then
            error "Failed to checkout pinned commit $pin for ${GKI_LINE:-$KERNEL_VERSION} on branch $SUSFS_BRANCH"
            exit 1
        fi
        success "Commit pin $pin applied for ${GKI_LINE:-$KERNEL_VERSION} (branch $SUSFS_BRANCH)"
    else
        log "No commit pin configured for ${GKI_LINE:-$KERNEL_VERSION}, using branch $SUSFS_BRANCH tip"
    fi

    log "susfs4ksu HEAD is now $(git -C "$SUSFS_DIR" rev-parse HEAD)"
}

#!/usr/bin/env bash

# Define target defconfig location
DEFCONFIG="arch/arm64/configs/gki_defconfig"

function apply_config(){
  cat "$1" >> "$2"
}

case "$KSU" in
  no|vnlto) ;;  # Vanilla builds have no root
  *)
    echo "⚙️ Added KSU configuration"
    echo "CONFIG_KSU=y" >> $DEFCONFIG
    if [ "$KSU" = "FSU" ]; then
      apply_config "$WORKDIR/configs/finasu.config" "$DEFCONFIG"
    fi
    ;;
esac

echo "🧩 Adding Built-in Features"
if [ "$KSU" = "FSU" ]; then
  # FinaSU loads its own NoMount driver, so keep the built-in one out
  grep -v '^CONFIG_NOMOUNT=' "$WORKDIR/configs/features.config" >> "$DEFCONFIG"
else
  apply_config "$WORKDIR/configs/features.config" "$DEFCONFIG"
fi

if [ "$KSU_SUSFS" = "true" ]; then
  echo "🔧 Mode: SuSFS Hook Enabled"
  apply_config "$WORKDIR/configs/susfs.config" "$DEFCONFIG"

  if [ "$KSU" = "FSU" ]; then
    # FinaSU defaults to the Tracepoint backend; use the direct ksu_handle_*
    # calls added by the SUSFS kernel patch instead
    echo "🔧 FinaSU: SUSFS Inline hook backend"
    echo "CONFIG_KSU_HOOK_SUSFS_INLINE=y" >> "$DEFCONFIG"
  elif [ "$KSU" = "SSU" ]; then
    # SukiSU Nova's default with SUSFS, set so a change of default shows up
    # in build.sh's check instead of silently changing the hooks
    echo "🔧 SukiSU Nova: SUSFS Inline hooks"
    echo "CONFIG_KSU_SUSFS_INLINE_HOOK=y" >> "$DEFCONFIG"
  fi
fi

echo "⚙️ Adding Compatibility GKI Networking and Filesystem configs"
if grep -q '^CONFIG_IPV6_MROUTE=y' "$DEFCONFIG"; then
  apply_config "$WORKDIR/configs/compat.config" "$DEFCONFIG"
else
  # IPv6 multicast routing adds fields to struct netns_ipv6 inside struct net,
  # which changes the KMI CRCs of most networking, device, scheduler, cgroup
  # and vendor hook exports. Keep it off where stock GKI does (5.10, 5.15).
  echo "ℹ️ IPv6 multicast routing left off, as in this line's stock GKI (KMI)"
  grep -vE '^CONFIG_IPV6_(MROUTE|MROUTE_MULTIPLE_TABLES|PIMSM_V2)=' \
    "$WORKDIR/configs/compat.config" >> "$DEFCONFIG"
fi

echo "⚙️ Adding Universal Performance Tuning"
apply_config "$WORKDIR/configs/custom.config" "$DEFCONFIG"

if [ "${HARDENING:-true}" = "true" ]; then
  echo "🛡️ Adding KMI-safe security hardening"
  apply_config "$WORKDIR/configs/hardening.config" "$DEFCONFIG"
fi

# The BBRv3 backports add BBRv3 as a separate "bbr3" module (tcp_bbr3.c)
# next to stock BBR instead of replacing tcp_bbr.c, so build it and make it the
# default. Must come after custom.config so DEFAULT_BBR3 overrides DEFAULT_BBR.
if grep -q "^config TCP_CONG_BBR3" net/ipv4/Kconfig; then
  echo "🚀 BBRv3 (bbr3) enabled as default TCP congestion control"
  cat >> "$DEFCONFIG" <<EOF
CONFIG_TCP_CONG_BBR3=y
CONFIG_DEFAULT_BBR3=y
EOF
fi

if [ "$C_LTO" != "true" ]; then
  if [ "$KSU_COMPAT" = "true" ] || [ "$KSU" = "vnlto" ]; then
    LTO="noneLTO"
  fi
fi

# 6.12+ GKI computes symbol CRCs from DWARF (gendwarfksyms), which needs
# non-LTO objects: with LTO, Kconfig silently falls back to genksyms and every
# CRC differs from GKI's. Stock GKI builds these lines without LTO.
if grep -q '^CONFIG_GENDWARFKSYMS=y' "$DEFCONFIG" && [ "${LTO:-noneLTO}" != "noneLTO" ]; then
  echo "ℹ️ LTO off: this line's GKI computes symbol CRCs with gendwarfksyms, which LTO can't use"
  LTO="noneLTO"
fi

case "$LTO" in
  thinLTO)
    echo "🔥 ThinLTO optimizations enabled"
    cat >> "$DEFCONFIG" <<EOF
CONFIG_LTO_NONE=n
CONFIG_LTO_CLANG_THIN=y
EOF
    ;;
  fullLTO)
    echo "🔥 Full LTO optimizations enabled"
    cat >> "$DEFCONFIG" <<EOF
CONFIG_LTO_NONE=n
CONFIG_LTO_CLANG_FULL=y
EOF
    ;;
  *)
    echo "ℹ️ LTO disabled or not specified"
    ;;
esac

if [ "$No_DS" = "true" ]; then
  export DROIDSPACES="false"
  export NH="false"
fi

if [ "$DROIDSPACES" = "true" ]; then
  echo "🐳 DroidSpaces support enabled"
  apply_config "$WORKDIR/configs/droidspaces.config" "$DEFCONFIG"
fi

if [ "$NH" = "true" ]; then
  echo "🐉 NetHunter support enabled"
  apply_config "$WORKDIR/configs/nethunter.config" "$DEFCONFIG"
fi

# Adds the parameters in configs/bootspoof.cmdline to the end of GKI's own
# built-in command line. Setting CONFIG_CMDLINE to them alone would drop GKI's
# (bootconfig among them, without which Android can't boot). build.sh checks
# the result in .config against BOOT_SPOOF_CMDLINE.
if [ "${BOOT_SPOOF:-false}" = "true" ]; then
  spoof_params=$(grep -v '^[[:space:]]*\(#\|$\)' "$WORKDIR/configs/bootspoof.cmdline" | xargs)
  gki_cmdline=$(sed -n 's/^CONFIG_CMDLINE="\(.*\)"$/\1/p' "$DEFCONFIG" | tail -n 1)
  BOOT_SPOOF_CMDLINE="${gki_cmdline:+$gki_cmdline }$spoof_params"
  echo "🫥 Adding verified-boot parameters to the built-in command line: $spoof_params"
  cat >> "$DEFCONFIG" <<EOF
CONFIG_CMDLINE="$BOOT_SPOOF_CMDLINE"
CONFIG_CMDLINE_EXTEND=y
EOF
fi

if [ "$KSU_COMPAT" != "true" ]; then
  echo "🔧 Disable useless debugging configs for performance and resources"
  cat >> $DEFCONFIG <<EOF
# Disable useless debugging configs for performance and resources
CONFIG_RCU_TRACE=n
EOF
fi

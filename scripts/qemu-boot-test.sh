#!/usr/bin/env bash
# NovaGKI QEMU boot test: boot a freshly built kernel in an emulated arm64
# machine with a tiny busybox ramdisk and check that it reaches userspace
# cleanly with this build's features present. A smoke test for kernels that
# panic at boot or lost a feature, not for device-specific problems: those
# stay with the KMI check and post-flash-check.sh on a phone.
#
#   scripts/qemu-boot-test.sh [--outdir out] [--name 6.6-FinaSU+SuSFS]
#                             [--log-dir artifacts] [--mode strict|warn|off]
#
# Reads <outdir>/arch/arm64/boot/Image, <outdir>/.config,
# <outdir>/include/config/kernel.release and the build's modules. Writes the
# serial log to <log-dir>/boot-test-<name>.log. HARDENING=false (the
# workflow input) skips the init_on_free check.
#
# Exit status: 0 when the test passed, or failed in warn mode; 1 when it
# failed in strict mode; 2 when it couldn't run (bad arguments, no QEMU or
# busybox). The VM side is scripts/qemu-init.sh.

set -uo pipefail

OUTDIR=out
NAME=""
LOG_DIR=artifacts
MODE="${BOOT_TEST:-strict}"
TIMEOUT=300

while [ $# -gt 0 ]; do
	case "$1" in
		--outdir) OUTDIR="$2"; shift 2 ;;
		--name) NAME="$2"; shift 2 ;;
		--log-dir) LOG_DIR="$2"; shift 2 ;;
		--mode) MODE="$2"; shift 2 ;;
		--timeout) TIMEOUT="$2"; shift 2 ;;
		*) echo "Unknown argument: $1" >&2; exit 2 ;;
	esac
done

case "$MODE" in
	off) echo "Boot test off (BOOT_TEST=off)"; exit 0 ;;
	warn|strict) ;;
	*) echo "BOOT_TEST must be warn, strict or off, not '$MODE'" >&2; exit 2 ;;
esac

HERE="$(cd "$(dirname "$0")" && pwd)"
IMAGE="$OUTDIR/arch/arm64/boot/Image"
CONFIG="$OUTDIR/.config"
NAME="${NAME:-$(cat "$OUTDIR/include/config/kernel.release" 2>/dev/null || echo kernel)}"
LOG="$LOG_DIR/boot-test-$NAME.log"

# Debian's static arm64 busybox, pinned. The pool drops old versions, so fall
# back to snapshot.debian.org, which serves every file Debian shipped by SHA-1.
BUSYBOX_DEB="busybox-static_1.37.0-6+b9_arm64.deb"
BUSYBOX_SHA256="c833be48abfa16bc19c4966ec93e289ff1ce5d2f1476cad3a57bd105378cd15c"
BUSYBOX_URLS=(
	"https://deb.debian.org/debian/pool/main/b/busybox/$BUSYBOX_DEB"
	"https://snapshot.debian.org/file/6d31276d7d9ae8fd1fd27b9b368bef89e7677d62"
)

# Modules with no dependencies that are safe to load in a VM, best first
MODULE_CANDIDATES=(libarc4 rfkill)

for f in "$IMAGE" "$CONFIG"; do
	[ -f "$f" ] || { echo "Boot test: $f not found (did the build finish?)" >&2; exit 2; }
done
mkdir -p "$LOG_DIR"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# --- Tools --------------------------------------------------------------------
if ! command -v qemu-system-aarch64 >/dev/null; then
	echo "[*] Installing QEMU"
	SUDO=""; [ "$(id -u)" = 0 ] || SUDO=sudo
	# Refresh the package lists first: the build's disk cleanup can leave
	# them without QEMU
	for i in 1 2 3; do
		$SUDO apt-get update -q >/dev/null 2>&1
		$SUDO apt-get install -y -q --no-install-recommends qemu-system-arm >/dev/null && break
		sleep 5
	done
	command -v qemu-system-aarch64 >/dev/null || { echo "Boot test: couldn't install QEMU" >&2; exit 2; }
fi

for url in "${BUSYBOX_URLS[@]}"; do
	curl -fsSL --retry 3 -o "$WORK/busybox.deb" "$url" \
		&& echo "$BUSYBOX_SHA256  $WORK/busybox.deb" | sha256sum -c --quiet - 2>/dev/null && break
	rm -f "$WORK/busybox.deb"
done
[ -f "$WORK/busybox.deb" ] || { echo "Boot test: couldn't download $BUSYBOX_DEB" >&2; exit 2; }
dpkg-deb -x "$WORK/busybox.deb" "$WORK/busybox"

# --- Ramdisk --------------------------------------------------------------------
cfg() { sed -n "s/^CONFIG_$1=//p" "$CONFIG" | tr -d '"'; }
on() { [ "$(cfg "$1")" = y ] && echo 1 || echo 0; }
# Options configs/features.config turns on for every build: expected even when
# Kconfig dropped them from .config (an unmet dependency), so that fails the
# test instead of skipping the check
requested() { grep -q "^CONFIG_$1=y" "$HERE/../configs/features.config" 2>/dev/null; }
want() { { [ "$(on "$1")" = 1 ] || requested "$1"; } && echo 1 || echo 0; }

# BBRv3 is expected wherever the line has a BBRv3 patch (kernel-patches/bbrv3,
# per GKI line or Linux version), not only when .config has it: if the patch
# didn't apply, Kconfig has no TCP_CONG_BBR3 and .config silently keeps stock BBR
KVER="$(sed -nE 's/^([0-9]+\.[0-9]+)\..*/\1/p' "$OUTDIR/include/config/kernel.release" 2>/dev/null)"
bbr3_patched() {
	local id
	for id in "${KERNEL_VERSION:-}" "$KVER"; do
		[ -n "$id" ] && [ -f "$HERE/../kernel-patches/bbrv3/bbrv3-$id.patch" ] && return 0
	done
	return 1
}
EXPECT_BBR3=$(on TCP_CONG_BBR3)
EXPECT_TCP_CC="$(cfg DEFAULT_TCP_CONG)"
if bbr3_patched; then
	EXPECT_BBR3=1
	EXPECT_TCP_CC=bbr3
fi

# Root and hiding options the kernel reports as not set in /proc/config.gz
# (CONFIG_FAKE_DISABLE in build.sh)
hidden="$(grep -oE '^CONFIG_(KSU|KPM|NOMOUNT|BBG)(_[A-Za-z0-9_]*)?=y' "$CONFIG" | sed 's/=y$//' | tr '\n' ' ')"

# LSMs this build enables, by the name /sys/kernel/security/lsm shows
lsms=""
for pair in selinux:SECURITY_SELINUX bpf:BPF_LSM landlock:SECURITY_LANDLOCK \
	safesetid:SECURITY_SAFESETID baseband_guard:BBG; do
	name="${pair%%:*}"
	case ",$(cfg LSM)," in *",$name,"*) [ "$(on "${pair#*:}")" = 1 ] && lsms="$lsms $name" ;; esac
done

# A module's .modinfo holds NUL-separated key=value strings, "depends=..."
# among them; read it directly (grep -z) so no modinfo is needed
module_depends() { grep -a -z -m 1 '^depends=' "$1" | tr -d '\0' | sed 's/^depends=//'; }
module=""
if [ "$(on MODULES)" = 1 ]; then
	for m in "${MODULE_CANDIDATES[@]}"; do
		ko="$(find "$OUTDIR" -name "$m.ko" -print -quit 2>/dev/null)"
		if [ -n "$ko" ] && grep -q -a -z '^depends=' "$ko" && [ -z "$(module_depends "$ko")" ]; then
			module="$m.ko"
			mkdir -p "$WORK/rd/modules"
			cp "$ko" "$WORK/rd/modules/"
			break
		fi
	done
fi

mkdir -p "$WORK/rd/bin" "$WORK/rd/proc" "$WORK/rd/sys" "$WORK/rd/dev" "$WORK/rd/tmp"
cp "$WORK/busybox/usr/bin/busybox" "$WORK/rd/bin/busybox"

# NTSync test program (scripts/ntsync-test.c): freestanding, built with the
# build's own clang (it targets arm64 and ships lld), else the runner's
if [ "$(want NTSYNC)" = 1 ]; then
	for cc in "$HERE/../gki-clang/bin/clang" "$HERE/../neutron-clang/bin/clang" "$(command -v clang)"; do
		[ -x "$cc" ] || continue
		"$cc" --target=aarch64-linux-gnu -O2 -static -nostdlib -ffreestanding -fno-builtin \
			-fno-stack-protector -fno-pic -fuse-ld=lld -Wl,-e,_start \
			-o "$WORK/rd/bin/ntsync-test" "$HERE/ntsync-test.c" 2>/dev/null && break
		rm -f "$WORK/rd/bin/ntsync-test"
	done
	[ -f "$WORK/rd/bin/ntsync-test" ] || echo "[!] Couldn't build the NTSync test program: only /dev/ntsync will be checked"
fi
# Unicode bypass fix (scripts/casefold-test.c): an empty casefolded ext4 image
# the VM loop-mounts, and the test program, built like ntsync-test. Every GKI
# line has ext4, loop devices and unicode built in. Features cut to what 5.10
# mounts; no journal, so 1 MiB is enough.
EXPECT_UNICODE_FIX=0
if [ "$(on UNICODE)" = 1 ] && [ "$(on EXT4_FS)" = 1 ] && [ "$(on BLK_DEV_LOOP)" = 1 ]; then
	EXPECT_UNICODE_FIX=1
	for cc in "$HERE/../gki-clang/bin/clang" "$HERE/../neutron-clang/bin/clang" "$(command -v clang)"; do
		[ -x "$cc" ] || continue
		"$cc" --target=aarch64-linux-gnu -O2 -static -nostdlib -ffreestanding -fno-builtin \
			-fno-stack-protector -fno-pic -fuse-ld=lld -Wl,-e,_start \
			-o "$WORK/rd/bin/casefold-test" "$HERE/casefold-test.c" 2>/dev/null && break
		rm -f "$WORK/rd/bin/casefold-test"
	done
	[ -f "$WORK/rd/bin/casefold-test" ] || echo "[!] Couldn't build the casefold test program: the unicode fix won't be checked"
	if ! mkfs.ext4 -q -F -O none,filetype,extent,sparse_super,large_file,casefold -E encoding=utf8 \
		-b 1024 -N 32 "$WORK/rd/casefold.img" 1M >/dev/null 2>&1; then
		rm -f "$WORK/rd/casefold.img"
		echo "[!] Couldn't make a casefolded ext4 image (mkfs.ext4 from e2fsprogs 1.45+): the unicode fix won't be checked"
	fi
fi

cp "$HERE/qemu-init.sh" "$WORK/rd/init"
chmod 755 "$WORK/rd/init" "$WORK/rd/bin/busybox"
cat > "$WORK/rd/expect" <<EOF
EXPECT_RELEASE='$(tr -d '[:space:]' < "$OUTDIR/include/config/kernel.release" 2>/dev/null)'
EXPECT_HIDDEN='$hidden'
EXPECT_LSMS='$lsms'
EXPECT_KSU=$(on KSU)
EXPECT_SUSFS=$(on KSU_SUSFS)
EXPECT_NOMOUNT=$(on NOMOUNT)
EXPECT_BBG=$(want BBG)
EXPECT_BBR3=$EXPECT_BBR3
EXPECT_TCP_CC='$EXPECT_TCP_CC'
EXPECT_NTSYNC=$(want NTSYNC)
EXPECT_ASHMEM=$(on ASHMEM)
EXPECT_SYSVIPC=$(on SYSVIPC)
EXPECT_INIT_ON_FREE=$([ "${HARDENING:-true}" = true ] && echo 1 || echo 0)
EXPECT_WAKELOCK_CAP=$(on PM_WAKELOCKS)
EXPECT_UNICODE_FIX=$EXPECT_UNICODE_FIX
EXPECT_MODULE='$module'
EOF
# Uncompressed: every GKI kernel can unpack it, and it's only ~2 MB
(cd "$WORK/rd" && find . | cpio -o -H newc -R 0:0 --quiet) > "$WORK/ramdisk.cpio"

# --- Boot -----------------------------------------------------------------------
# panic=-1 and -no-reboot end QEMU on a panic instead of rebooting; oops=panic
# turns any oops into one. pauth-impdef=on makes pointer authentication cheap
# to emulate. GKI has the PL011 console built in. No network card: the test
# doesn't need one, and the default one wants a boot ROM from another package.
# QEMU's virt machine has no secure firmware, so an SMC instruction is
# undefined there. Gunyah's guest check in android16-6.12 at KMI generation 6
# (gen6-6.12) makes one directly (arm_smccc_1_1_smc; generation 7 goes through
# the PSCI conduit), from two built-in initcalls, and the kernel panics before
# the console starts. On a phone the SMC reaches the firmware, as it does for
# stock GKI. Skip those two initcalls in the VM only; QEMU isn't a Gunyah guest,
# and kernels without them ignore the option.
QEMU_ONLY_ARGS="initcall_blacklist=gunyah_init,gunyah_rm_init"

echo "[*] Booting $NAME in QEMU (timeout ${TIMEOUT}s)"
start=$(date +%s)
timeout -k 10 "$TIMEOUT" qemu-system-aarch64 \
	-M virt -cpu max,pauth-impdef=on -smp 2 -m 2G \
	-kernel "$IMAGE" -initrd "$WORK/ramdisk.cpio" \
	-nographic -no-reboot -nic none \
	-append "console=ttyAMA0 rdinit=/init panic=-1 oops=panic loglevel=7 $QEMU_ONLY_ARGS" \
	</dev/null >"$LOG" 2>&1
qemu_rc=$?
elapsed=$(( $(date +%s) - start ))
# Serial output uses CRLF line ends
sed -i 's/\r$//' "$LOG"

# --- Result ---------------------------------------------------------------------
problems=()
grep -q 'NOVAGKI-BOOT: START' "$LOG" || problems+=("never reached userspace (/init didn't run)")
crash="$(grep -m1 -E 'Kernel panic - not syncing|Internal error: Oops|Unable to handle kernel|kernel BUG at|BUG: |rcu: INFO: rcu_.* detected stalls' "$LOG")"
[ -n "$crash" ] && problems+=("crash: ${crash#*] }")
[ "$qemu_rc" = 124 ] || [ "$qemu_rc" = 137 ] && problems+=("timed out after ${TIMEOUT}s")
grep -q 'NOVAGKI-BOOT: START' "$LOG" && ! grep -q 'NOVAGKI-BOOT: END' "$LOG" && [ -z "$crash" ] \
	&& problems+=("checks didn't finish")
while IFS= read -r line; do
	problems+=("${line#*NOVAGKI-BOOT: FAIL }")
done < <(grep -o 'NOVAGKI-BOOT: FAIL .*' "$LOG")

passed=$(grep -c 'NOVAGKI-BOOT: PASS' "$LOG")
skipped=$(grep -c 'NOVAGKI-BOOT: SKIP' "$LOG")
userspace="$(grep -o 'NOVAGKI-BOOT: START uptime=[0-9.]*' "$LOG" | sed 's/.*uptime=//')"
# WARNING splats don't fail the test (yet), but are listed: where, and the
# message WARN() prints on the line before ("cut here" when there's none)
warn_at=(); warnings=()
while IFS= read -r line; do
	warn_at+=("${line#* at }")
	msg="$(grep -B1 -F -- "$line" "$LOG" | head -n 1 | sed 's/^\[[^]]*\]\(\[[^]]*\]\)\? *//')"
	case "$msg" in *"cut here"*|"$line") msg="" ;; esac
	warnings+=("$msg")
done < <(grep -oE 'WARNING: CPU: [0-9]+ PID: [0-9]+ at .*' "$LOG" | head -n 5)

status=PASS
[ ${#problems[@]} -gt 0 ] && status=FAIL
if [ -n "$userspace" ]; then reached="userspace at ${userspace}s"; else reached="userspace never reached"; fi
summary="Boot test $NAME: $status in ${elapsed}s ($reached): $passed passed, ${#problems[@]} failed, $skipped skipped, ${#warn_at[@]} kernel warning(s)"

echo
grep -o 'NOVAGKI-BOOT: \(PASS\|FAIL\|SKIP\) .*' "$LOG" | sed 's/^NOVAGKI-BOOT: /  /'
for i in "${!warn_at[@]}"; do echo "  WARN kernel warning at ${warn_at[$i]}: ${warnings[$i]:-}"; done
for p in "${problems[@]}"; do echo "  PROBLEM $p"; done
echo "$summary"
echo "Serial log: $LOG"

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
	{
		echo "### $summary"
		[ ${#problems[@]} -gt 0 ] && printf -- '- %s\n' "${problems[@]}"
		for i in "${!warn_at[@]}"; do echo "- kernel warning at \`${warn_at[$i]}\`: ${warnings[$i]:-}"; done
	} >> "$GITHUB_STEP_SUMMARY"
fi

if [ "$status" = FAIL ]; then
	if [ "$MODE" = strict ]; then
		echo "::error::$summary. ${problems[0]}. Serial log: $(basename "$LOG") in the build artifacts"
		exit 1
	fi
	echo "::warning::$summary. ${problems[0]}. Serial log: $(basename "$LOG") in the build artifacts"
elif [ ${#warn_at[@]} -gt 0 ]; then
	echo "::warning::$NAME: kernel warning at ${warn_at[0]} during the boot test (doesn't fail it). Serial log: $(basename "$LOG") in the build artifacts"
fi
exit 0

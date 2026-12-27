#!/system/bin/sh
# NovaGKI post-flash checks: run on the device after flashing a build.
#
#   adb push scripts/post-flash-check.sh /data/local/tmp/
#   adb shell sh /data/local/tmp/post-flash-check.sh
#
# The script re-runs itself through su when it is not root, so no su
# wrapper is needed (and "su -c sh <file>" does NOT work: su only takes
# the word after -c as the command). From a root shell, or Termux after
# running su, use: sh /data/local/tmp/post-flash-check.sh
#
# Add --suspend [seconds] to also check that the device still suspends and
# resumes (default wait 300 seconds). A phone on USB usually doesn't suspend,
# and unplugging ends an adb shell, so start it in the background, lock the
# screen and unplug until the wait is over, then read the log:
#
#   adb shell "su -c 'nohup sh /data/local/tmp/post-flash-check.sh --suspend > /data/local/tmp/suspend-check.log 2>&1 &'"
#   adb shell "su -c 'cat /data/local/tmp/suspend-check.log'"
#
# Suspend attempts that a wakeup event calls off (network traffic, an alarm
# about to go off) are listed, not counted as failures.
#
# Exit status is the number of FAIL results (0 means everything passed or
# was skipped). Uses only toybox tools that ship with Android.

PASS=0
FAIL=0
SKIP=0

pass() { PASS=$((PASS + 1)); echo "  [PASS] $*"; }
fail() { FAIL=$((FAIL + 1)); echo "  [FAIL] $*"; }
skip() { SKIP=$((SKIP + 1)); echo "  [SKIP] $*"; }
info() { echo "  [INFO] $*"; }
section() { echo; echo "== $*"; }

SUSPEND_WAIT=""
if [ "$1" = "--suspend" ]; then
	SUSPEND_WAIT="${2:-300}"
fi

if [ "$(id -u)" != "0" ]; then
	if [ -z "$NOVAGKI_CHECK_ELEVATED" ] && command -v su >/dev/null 2>&1; then
		echo "Not root, re-running through su (approve the prompt in your root manager)..."
		exec su -c "NOVAGKI_CHECK_ELEVATED=1 sh '$0' $*"
	fi
	echo "This needs root. Grant Shell root access in your root manager, then run:"
	echo "  su -c 'sh $0'"
	exit 1
fi

# Zero-width space (U+200B) and zero-width joiner (U+200D) as UTF-8
ZWSP="$(printf '\342\200\213')"
ZWJ="$(printf '\342\200\215')"

# --------------------------------------------------------------------------
section "Kernel"
info "$(cat /proc/version)"
# STOCK_NAME builds report a stock version line, so fall back to the kernel
# config, which only root can read: NovaGKI's BBRv3 (CONFIG_TCP_CONG_BBR3) is in
# every line's build and in no stock GKI kernel. Not the compiler: 6.12 is
# built with Google's clang, as stock is.
if grep -q NovaGKI /proc/version; then
	pass "running a NovaGKI kernel"
elif zcat /proc/config.gz 2>/dev/null | grep -qx 'CONFIG_TCP_CONG_BBR3=y'; then
	pass "running a NovaGKI kernel built with STOCK_NAME (BBRv3 in its config)"
else
	fail "kernel is not a NovaGKI build (flashed the right image?)"
fi

# --------------------------------------------------------------------------
section "SELinux"
# Permissive SELinux lets any app read /proc/version, netlink link data and
# other surfaces that are normally denied, which undoes most of the hiding.
enforce="$(getenforce 2>/dev/null)"
if [ "$enforce" = "Enforcing" ]; then
	pass "SELinux is enforcing"
else
	fail "SELinux is ${enforce:-unknown}: something with root switched it off after boot"
fi
if dmesg >/dev/null 2>&1; then
	# The kernel logs every switch with the time since boot
	dmesg | grep "enforcing=" | while read -r line; do info "$line"; done
fi

# --------------------------------------------------------------------------
section "Vendor modules (KMI)"
if dmesg >/dev/null 2>&1; then
	# "<module>: disagrees about version of symbol <name>", with ", but ignore..."
	# in a FORCE_LOAD build, which loads the module all the same
	mismatched=$(dmesg | grep "disagrees about version of symbol")
	unknown=$(dmesg | grep -i "unknown symbol")
	if [ -n "$mismatched" ]; then
		fail "modules built for another KMI or KMI generation: their symbol versions don't match this kernel's"
		echo "$mismatched" | sed -e 's/^\[[^]]*\] *//' -e 's/: disagrees about version of symbol.*but ignore.*/ (loaded anyway)/' \
			-e 's/: disagrees about version of symbol.*/ (refused)/' | sort | uniq -c | sort -rn | head -n 10 | while read -r n module; do
				echo "         $module: $n symbol(s)"
			done
	else
		pass "every module's symbol versions match"
	fi
	if [ -n "$unknown" ]; then
		fail "modules failed to load with unknown symbols:"
		echo "$unknown" | head -n 10 | sed 's/^/         /'
	else
		pass "no 'Unknown symbol' module load failures in dmesg"
	fi
	info "dmesg only holds recent messages; run this soon after boot for a full check"
else
	skip "dmesg not readable"
fi

# --------------------------------------------------------------------------
section "Wakelock cap (add_timeout_wakelocks_globally)"
WL=/sys/power/wake_lock
if [ -w "$WL" ]; then
	name="novagki_check_$$"
	echo "$name" > "$WL"
	if grep -qw "$name" "$WL"; then
		sleep 1
		if grep -qw "$name" "$WL"; then
			fail "wakelock without a timeout is still held after 1s (cap not active)"
		else
			pass "wakelock without a timeout expired within 1s"
		fi
	else
		fail "could not take a test wakelock via $WL"
	fi
	echo "$name" > /sys/power/wake_unlock 2>/dev/null
	info "since Android 12 most wakelocks go through the SystemSuspend service, not $WL"
else
	skip "$WL not available"
fi

# --------------------------------------------------------------------------
section "Unicode bypass fix (zero-width names on casefolded storage)"
MEDIA=/data/media/0
if [ ! -d "$MEDIA/Android/data" ]; then
	skip "$MEDIA/Android/data not found"
else
	flags=$(lsattr -d "$MEDIA" 2>/dev/null)
	flags=${flags%% *}
	casefold=no
	case "$flags" in
		*F*) casefold=yes; info "$MEDIA is casefolded (flags $flags)" ;;
		*) info "$MEDIA does not show the casefold flag (flags ${flags:-unknown}); the bypass needs casefolding, so it cannot occur here" ;;
	esac

	for base in "$MEDIA" /sdcard; do
		if [ -e "$base/Android${ZWSP}/data" ]; then
			fail "$base/Android<U+200B>/data resolves (zero-width bypass still works)"
		else
			pass "$base/Android<U+200B>/data does not resolve"
		fi
	done

	# Ordinary case-insensitive lookups must keep working
	if [ "$casefold" != "yes" ]; then
		skip "case-insensitive lookup check (storage is not casefolded)"
	elif [ -d "$MEDIA/Download" ]; then
		if [ -d "$MEDIA/download" ] && [ -d "$MEDIA/DOWNLOAD" ]; then
			pass "case-insensitive lookup still works (download -> Download)"
		else
			fail "case-insensitive lookup broken: $MEDIA/download not found"
		fi
	else
		skip "no $MEDIA/Download folder to test case-insensitive lookup"
	fi

	# Names that contain zero-width characters must still be usable
	zw="/sdcard/novagki${ZWJ}check_$$.txt"
	plain="/sdcard/novagkicheck_$$.txt"
	if echo test > "$zw" 2>/dev/null; then
		if [ -e "$zw" ] && [ "$(cat "$zw")" = "test" ]; then
			pass "file with a zero-width joiner in its name can be created and read"
		else
			fail "file with a zero-width joiner in its name cannot be read back"
		fi
		if [ -e "$plain" ]; then
			fail "zero-width name also matches the plain name (ignorable code point still stripped)"
		else
			pass "zero-width name is distinct from the plain name"
		fi
		rm -f -- "$zw"
	else
		skip "could not create a test file in /sdcard"
	fi
fi

# --------------------------------------------------------------------------
section "Fake /proc/config.gz (fake_config)"
if [ -r /proc/config.gz ]; then
	visible=$(zcat /proc/config.gz | grep -E '^CONFIG_(KSU|KPM|NOMOUNT|BBG)(_[A-Za-z0-9_]*)?=')
	hidden=$(zcat /proc/config.gz | grep -cE '^# CONFIG_(KSU|KPM|NOMOUNT|BBG)(_[A-Za-z0-9_]*)? is not set')
	if [ -n "$visible" ]; then
		fail "root/hiding options still visible in /proc/config.gz:"
		echo "$visible" | head -n 10 | sed 's/^/         /'
	elif [ "$hidden" -gt 0 ]; then
		pass "$hidden KSU/SuSFS/NoMount/BBG options reported as not set"
	else
		info "no KSU/SuSFS/NoMount/BBG options at all (expected on Vanilla builds)"
	fi
	if zcat /proc/config.gz | grep -q '^CONFIG_LSM=.*baseband_guard'; then
		info "CONFIG_LSM still lists baseband_guard (also visible in /sys/kernel/security/lsm)"
	fi
	info "open the root manager and confirm root still shows as working"
else
	skip "/proc/config.gz not available"
fi

# --------------------------------------------------------------------------
section "s2idle wake gate (0019)"
if [ -r /sys/power/mem_sleep ]; then
	ms=$(cat /sys/power/mem_sleep)
	case "$ms" in
		*"[s2idle]"*) info "suspend mode is s2idle ($ms): the change is active" ;;
		*) info "suspend mode is not s2idle ($ms): the change has no effect on this device" ;;
	esac
else
	skip "/sys/power/mem_sleep not available"
fi

STATS=/sys/power/suspend_stats
# Sum of suspend_stats counters (a missing one counts as 0)
stat_sum() {
	sum=0
	for counter in "$@"; do
		value=$(cat "$STATS/$counter" 2>/dev/null)
		sum=$((sum + ${value:-0}))
	done
	echo "$sum"
}
# "fail" counts suspend attempts that stopped before the device slept
# (freezing tasks or suspending devices), usually called off by a wakeup
# event: a network packet, an alarm about to go off. That is normal. A device
# that fails to resume is not; the kernel counts those per step only.
RESUME_STEPS="failed_resume failed_resume_early failed_resume_noirq"
if [ -n "$SUSPEND_WAIT" ]; then
	if [ -r "$STATS/success" ]; then
		s0=$(cat "$STATS/success"); f0=$(cat "$STATS/fail")
		r0=$(stat_sum $RESUME_STEPS)
		d0=$(dmesg 2>/dev/null | wc -l)
		info "lock the screen now; waiting ${SUSPEND_WAIT}s (success=$s0 fail=$f0)"
		sleep "$SUSPEND_WAIT"
		s1=$(cat "$STATS/success"); f1=$(cat "$STATS/fail")
		r1=$(stat_sum $RESUME_STEPS)
		info "after wait: success=$s1 fail=$f1"
		suspended=$((s1 - s0)); aborted=$((f1 - f0)); resume_failed=$((r1 - r0))
		last="$(cat "$STATS/last_failed_dev" 2>/dev/null | head -n 1), errno $(cat "$STATS/last_failed_errno" 2>/dev/null | head -n 1), step $(cat "$STATS/last_failed_step" 2>/dev/null | head -n 1)"
		if [ "$aborted" -gt 0 ]; then
			info "$aborted suspend attempt(s) called off before sleeping (last: $last)"
			# Which wakeup sources called them off, from the kernel log of the wait
			dmesg 2>/dev/null | tail -n +$((d0 + 1)) | grep 'Abort: Pending Wakeup Sources:' \
				| sed 's/.*Pending Wakeup Sources: *//' | tr ' ' '\n' | grep . \
				| sort | uniq -c | sort -rn | head -n 5 | while read -r n source; do
					info "  $source: $n time(s)"
				done
		fi
		if [ "$resume_failed" -gt 0 ]; then
			fail "$resume_failed resume failure(s) (last: $last)"
		elif [ "$suspended" -gt 0 ]; then
			pass "device suspended and resumed $suspended time(s)"
		elif [ "$aborted" -gt 0 ]; then
			fail "device never suspended: every attempt was called off (see above)"
		else
			fail "device never suspended (screen on, charging, or a wakelock held?)"
		fi
	else
		skip "$STATS not available"
	fi
else
	info "run with --suspend to check that the device still suspends"
fi

# --------------------------------------------------------------------------
section "SysV IPC for DroidSpaces/NetHunter (sysvipc KABI patch)"
if [ -r /proc/config.gz ] && zcat /proc/config.gz | grep -q '^CONFIG_SYSVIPC=y'; then
	if [ -r /proc/sysvipc/shm ] && [ -r /proc/sysvipc/sem ]; then
		pass "SysV IPC is enabled (/proc/sysvipc present)"
		info "inside a container, 'ipcmk -M 4096 && ipcs -m' should list the segment"
	else
		fail "CONFIG_SYSVIPC=y but /proc/sysvipc is missing"
	fi
else
	skip "SysV IPC not enabled in this build (only DroidSpaces/NetHunter builds have it)"
fi

# --------------------------------------------------------------------------
echo
echo "== Result: $PASS passed, $FAIL failed, $SKIP skipped"
exit "$FAIL"

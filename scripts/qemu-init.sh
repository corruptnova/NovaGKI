#!/bin/busybox sh
# NovaGKI QEMU boot test: /init of the test ramdisk.
#
# scripts/qemu-boot-test.sh builds a ramdisk with a static busybox, this
# script as /init and /expect (what this build should have, from its .config),
# boots the kernel in QEMU and reads the "NOVAGKI-BOOT:" lines this prints on
# the serial console. Runs under busybox sh; no Android userspace.

# The kernel has no /dev/console in this ramdisk to give /init, so mount
# devtmpfs first and point stdio at the console ourselves. Stock 6.12 GKI has
# no devtmpfs (NovaGKI gets it with DroidSpaces): then make the node by hand.
/bin/busybox mount -t devtmpfs devtmpfs /dev 2>/dev/null \
	|| [ -c /dev/console ] || /bin/busybox mknod /dev/console c 5 1
exec </dev/console >/dev/console 2>&1
/bin/busybox --install -s /bin
export PATH=/bin

mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t tmpfs tmpfs /tmp
mount -t securityfs securityfs /sys/kernel/security 2>/dev/null

M="NOVAGKI-BOOT:"
echo "$M START uptime=$(cut -d' ' -f1 /proc/uptime)s"

pass() { echo "$M PASS $1: $2"; }
fail() { echo "$M FAIL $1: $2"; }
skip() { echo "$M SKIP $1: $2"; }

# Defaults, then what the host expects from this build
EXPECT_RELEASE=""
EXPECT_HIDDEN=""
EXPECT_LSMS=""
EXPECT_KSU=0
EXPECT_SUSFS=0
EXPECT_NOMOUNT=0
EXPECT_BBG=0
EXPECT_BBR3=0
EXPECT_TCP_CC=""
EXPECT_NTSYNC=0
EXPECT_ASHMEM=0
EXPECT_SYSVIPC=0
EXPECT_INIT_ON_FREE=0
EXPECT_WAKELOCK_CAP=0
EXPECT_UNICODE_FIX=0
EXPECT_MODULE=""
. /expect

dmesg > /tmp/dmesg
in_log() { grep -qE -- "$1" /tmp/dmesg; }

# Kernel release
release="$(uname -r)"
if [ -z "$EXPECT_RELEASE" ]; then
	skip release "no expected release given"
elif [ "$release" = "$EXPECT_RELEASE" ]; then
	pass release "$release"
else
	fail release "running $release, built $EXPECT_RELEASE"
fi

# /proc/config.gz reports the root and hiding options as not set (fake_config)
if [ -z "$EXPECT_HIDDEN" ]; then
	skip config_hiding "no root or hiding options in this build"
elif [ ! -r /proc/config.gz ]; then
	fail config_hiding "/proc/config.gz missing"
else
	zcat /proc/config.gz > /tmp/config
	visible=""
	for opt in $EXPECT_HIDDEN; do
		grep -qx "# $opt is not set" /tmp/config || visible="$visible $opt"
	done
	if [ -n "$visible" ]; then
		fail config_hiding "not reported as 'not set':$visible"
	else
		pass config_hiding "$(echo $EXPECT_HIDDEN | wc -w) options reported as not set"
	fi
fi

# Root and hiding features started
check_log() { # name expected extended-regex description
	if [ "$2" != 1 ]; then
		skip "$1" "not in this build"
	elif in_log "$3"; then
		pass "$1" "$(grep -m1 -E -- "$3" /tmp/dmesg | sed 's/^\[[^]]*\]\(\[[^]]*\]\)\? *//')"
	else
		fail "$1" "no '$3' in dmesg ($4)"
	fi
}
# FinaSU logs "KernelSU version: ...", BakaSU "Initialized with driver version: ...",
# SukiSU Nova "welcome to KernelSU version N, package name ..."
check_log kernelsu "$EXPECT_KSU" "KernelSU: (KernelSU version:|Initialized with driver version:|welcome to KernelSU version )" "KernelSU didn't start"
check_log susfs "$EXPECT_SUSFS" "susfs is initialized" "SuSFS didn't start"
check_log nomount "$EXPECT_NOMOUNT" "NoMount: Loaded successfully" "NoMount didn't start"
check_log baseband_guard "$EXPECT_BBG" "baseband_guard version:" "Baseband Guard didn't start"

# Every LSM this build enables is active. 6.12 sizes its LSM tables at build
# time, and an LSM it doesn't count pushes the last one out at boot.
if [ -z "$EXPECT_LSMS" ]; then
	skip lsms "no LSMs to check"
elif [ ! -r /sys/kernel/security/lsm ]; then
	fail lsms "/sys/kernel/security/lsm missing"
else
	active="$(cat /sys/kernel/security/lsm)"
	missing=""
	for lsm in $EXPECT_LSMS; do
		case ",$active," in *",$lsm,"*) ;; *) missing="$missing $lsm" ;; esac
	done
	if [ -n "$missing" ]; then
		fail lsms "not active:$missing (active: $active)"
	else
		pass lsms "$active"
	fi
fi

# TCP congestion control: BBRv3 available, and the default
if [ "$EXPECT_BBR3" = 1 ]; then
	avail="$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null)"
	case " $avail " in
		*" bbr3 "*) pass bbr3 "available: $avail" ;;
		*) fail bbr3 "bbr3 not available: $avail" ;;
	esac
else
	skip bbr3 "not in this build"
fi
if [ -n "$EXPECT_TCP_CC" ]; then
	cc="$(cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null)"
	if [ "$cc" = "$EXPECT_TCP_CC" ]; then
		pass tcp_default "$cc"
	else
		fail tcp_default "default is ${cc:-unknown}, built for $EXPECT_TCP_CC"
	fi
fi

# Misc devices: the node, or without devtmpfs the device's sysfs entry
check_dev() { # name expected node
	if [ "$2" != 1 ]; then
		skip "$1" "not in this build"
	elif [ -c "$3" ]; then
		pass "$1" "$3"
	elif [ -e "/sys/class/misc/${3#/dev/}" ]; then
		pass "$1" "/sys/class/misc/${3#/dev/} (no devtmpfs for $3)"
	else
		fail "$1" "$3 missing (not in /sys/class/misc either)"
	fi
}
check_dev ntsync "$EXPECT_NTSYNC" /dev/ntsync
check_dev ashmem "$EXPECT_ASHMEM" /dev/ashmem

# NTSync works, not just exists: an early driver version also makes the node
if [ "$EXPECT_NTSYNC" != 1 ]; then
	skip ntsync_ioctls "not in this build"
elif [ ! -x /bin/ntsync-test ]; then
	skip ntsync_ioctls "no test program in the ramdisk"
else
	# Without devtmpfs, make the node from the misc device's numbers
	if [ ! -c /dev/ntsync ] && [ -r /sys/class/misc/ntsync/dev ]; then
		dev="$(cat /sys/class/misc/ntsync/dev)"
		mknod /dev/ntsync c "${dev%%:*}" "${dev##*:}"
	fi
	result="$(/bin/ntsync-test 2>&1)"
	case "$result" in
		"NTSYNC-TEST: PASS "*) pass ntsync_ioctls "${result#NTSYNC-TEST: PASS }" ;;
		*) fail ntsync_ioctls "${result#NTSYNC-TEST: FAIL }" ;;
	esac
fi

# Heap zeroed on free (hardening)
if [ "$EXPECT_INIT_ON_FREE" != 1 ]; then
	skip init_on_free "hardening off"
elif grep -q 'mem auto-init:.*heap free:on' /tmp/dmesg; then
	pass init_on_free "$(grep -m1 -o 'mem auto-init: .*' /tmp/dmesg)"
else
	fail init_on_free "$(grep -m1 -o 'mem auto-init: .*' /tmp/dmesg || echo 'no mem auto-init line')"
fi

# Wakelock cap: a wakelock taken without a timeout expires (500 ms)
WL=/sys/power/wake_lock
if [ "$EXPECT_WAKELOCK_CAP" != 1 ]; then
	skip wakelock_cap "not in this build"
elif [ ! -w "$WL" ]; then
	fail wakelock_cap "$WL not writable"
else
	name="novagki_boot_test"
	echo "$name" > "$WL"
	if ! grep -qw "$name" "$WL"; then
		fail wakelock_cap "could not take a wakelock through $WL"
	else
		sleep 1
		if grep -qw "$name" "$WL"; then
			fail wakelock_cap "wakelock without a timeout still held after 1 s"
		else
			pass wakelock_cap "wakelock without a timeout expired within 1 s"
		fi
	fi
	echo "$name" > /sys/power/wake_unlock 2>/dev/null
fi

# SysV IPC (DroidSpaces, NetHunter)
if [ "$EXPECT_SYSVIPC" != 1 ]; then
	skip sysvipc "not in this build"
elif [ -r /proc/sysvipc/shm ] && [ -r /proc/sysvipc/sem ] && [ -r /proc/sysvipc/msg ]; then
	pass sysvipc "/proc/sysvipc/{shm,sem,msg} present"
else
	fail sysvipc "/proc/sysvipc missing: $(ls /proc/sysvipc 2>&1)"
fi

# Unicode bypass fix: zero-width code points aren't dropped from names on
# casefolded storage (scripts/casefold-test.c), on an ext4 image loop-mounted
if [ "$EXPECT_UNICODE_FIX" != 1 ]; then
	skip unicode_fix "no casefolding (unicode, ext4 or loop devices) in this build"
elif [ ! -x /bin/casefold-test ] || [ ! -f /casefold.img ]; then
	skip unicode_fix "no test program or casefolded image in the ramdisk"
else
	# GKI makes 16 loop devices at boot; without devtmpfs, make the node
	if [ ! -b /dev/loop0 ] && [ -r /sys/class/block/loop0/dev ]; then
		dev="$(cat /sys/class/block/loop0/dev)"
		mknod /dev/loop0 b "${dev%%:*}" "${dev##*:}"
	fi
	mkdir -p /mnt
	if ! out="$(losetup /dev/loop0 /casefold.img 2>&1 && mount -t ext4 /dev/loop0 /mnt 2>&1)"; then
		fail unicode_fix "couldn't mount the casefolded ext4 image: ${out:-no error message} ($(dmesg | grep -m1 -E 'EXT4-fs \(loop0\)' | sed 's/^\[[^]]*\] *//'))"
	else
		result="$(/bin/casefold-test 2>&1)"
		case "$result" in
			"CASEFOLD-TEST: PASS "*) pass unicode_fix "${result#CASEFOLD-TEST: PASS }" ;;
			*) fail unicode_fix "${result#CASEFOLD-TEST: FAIL }" ;;
		esac
		umount /mnt
	fi
	losetup -d /dev/loop0 2>/dev/null
fi

# Module loading: a module from this build, with no dependencies
if [ -z "$EXPECT_MODULE" ]; then
	skip module_load "no dependency-free module from this build"
else
	mod="$(basename "$EXPECT_MODULE" .ko)"
	if out="$(insmod "/modules/$EXPECT_MODULE" 2>&1)" && grep -q "^$mod " /proc/modules; then
		pass module_load "$EXPECT_MODULE loaded"
		rmmod "$mod" 2>/dev/null
	else
		fail module_load "$EXPECT_MODULE: ${out:-not listed in /proc/modules}"
	fi
fi

echo "$M END uptime=$(cut -d' ' -f1 /proc/uptime)s"
poweroff -f

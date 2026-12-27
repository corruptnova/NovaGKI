#!/usr/bin/env python3
"""Run scripts/post-flash-check.sh in a chroot with made-up phone state.

The script reads /proc, /sys and the kernel log, so each case gets its own copies
of those, with busybox for the shell and stand-ins for dmesg, getenforce and the wait.

Needs root, unshare and a static busybox (package busybox-static):

    sudo python3 tests/test_post_flash_check.py
"""

import gzip
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest

REPO = pathlib.Path(__file__).resolve().parent.parent
COUNTERS = (
	"success", "fail", "failed_freeze", "failed_prepare", "failed_suspend", "failed_suspend_late", "failed_suspend_noirq",
	"failed_resume", "failed_resume_early", "failed_resume_noirq",
)


class PostFlashCheck(unittest.TestCase):
	def run_check(self, log="", suspend=None, wait_log=""):
		"""Run the script; suspend: the counters after the wait. Returns its output."""
		tmp = tempfile.TemporaryDirectory()
		self.addCleanup(tmp.cleanup)
		root = pathlib.Path(tmp.name)
		for d in ("bin", "system/bin", "proc", "sys/power/suspend_stats", "tmp", "after", "dev"):
			(root / d).mkdir(parents=True)
		shutil.copy(shutil.which("busybox"), root / "bin/busybox")
		applets = subprocess.run(["busybox", "--list"], capture_output=True, text=True, check=True).stdout.split()
		for a in applets:
			if a != "busybox":
				os.symlink("busybox", root / "bin" / a)
		os.mknod(root / "dev/null", 0o666 | 0o020000, os.makedev(1, 3))
		(root / "proc/version").write_text("Linux version 6.12.92-android16-6-g500fcddf492f-4k (kleaf@build-host)\n")
		(root / "proc/config.gz").write_bytes(gzip.compress(b"CONFIG_TCP_CONG_BBR3=y\n# CONFIG_KSU is not set\n"))
		(root / "sys/power/mem_sleep").write_text("s2idle [deep]\n")
		(root / "log").write_text(log)
		(root / "wait_log").write_text(wait_log)
		stats = root / "sys/power/suspend_stats"
		for c in COUNTERS:
			(stats / c).write_text("0\n")
			(root / "after" / c).write_text(f"{(suspend or {}).get(c, 0)}\n")
		for name, value in (("last_failed_dev", "alarmtimer.5.auto"), ("last_failed_errno", "-16"), ("last_failed_step", "freeze")):
			(stats / name).write_text(value + "\n")
		# Functions, as busybox's shell prefers its own applets to files in PATH
		(root / "phone.sh").write_text(
			"dmesg() { cat /log; }\n"
			"getenforce() { echo Enforcing; }\n"
			# The wait: what happened to the phone in the meantime
			'sleep() { [ "$1" = 77 ] || return 0; cp /after/* /sys/power/suspend_stats/; cat /wait_log >> /log; }\n'
			'. /check.sh "$@"\n')
		shutil.copy(REPO / "scripts/post-flash-check.sh", root / "check.sh")
		args = ["--suspend", "77"] if suspend is not None else []
		p = subprocess.run(
			[shutil.which("chroot"), root, "/bin/busybox", "ash", "/phone.sh", *args], env={"PATH": "/bin"},
			stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60)
		self.assertNotRegex(p.stdout, r"syntax error|: not found|unexpected operator|bad number")
		return p.stdout

	def test_matching_modules_pass(self):
		out = self.run_check(log="[1.0] zram: Added device\n")
		self.assertIn("[PASS] every module's symbol versions match", out)

	def test_refused_modules_fail(self):
		out = self.run_check(log="[1.0] bcmdhd: disagrees about version of symbol __alloc_skb\n[1.0] bcmdhd: Unknown symbol __alloc_skb (err -22)\n")
		self.assertRegex(out, r"\[FAIL\].*symbol version.*\n(.*\n)*.*bcmdhd")

	def test_force_loaded_modules_fail(self):
		out = self.run_check(log="[1.0] bcmdhd: disagrees about version of symbol __alloc_skb, but ignore...\n")
		self.assertRegex(out, r"\[FAIL\].*symbol version.*\n(.*\n)*.*bcmdhd")

	def test_called_off_suspends_are_notes(self):
		out = self.run_check(
			suspend={"success": 53, "fail": 22, "failed_freeze": 15, "failed_suspend": 6},
			wait_log="[9.0] Abort: Pending Wakeup Sources: wlan_rx_wake \n")
		self.assertIn("[PASS] device suspended and resumed 53 time(s)", out)
		self.assertIn("22 suspend attempt(s) called off", out)
		self.assertIn("wlan_rx_wake: 1 time(s)", out)
		self.assertNotIn("[FAIL]", out)

	def test_never_suspending_fails(self):
		self.assertIn("[FAIL] device never suspended (", self.run_check(suspend={}))

	def test_only_called_off_suspends_fail(self):
		self.assertIn("[FAIL] device never suspended: every attempt was called off", self.run_check(suspend={"fail": 5, "failed_freeze": 5}))

	def test_a_failed_resume_fails(self):
		self.assertIn("[FAIL] 1 resume failure(s)", self.run_check(suspend={"success": 10, "failed_resume": 1}))


if __name__ == "__main__":
	if os.geteuid() != 0:
		sys.exit("Needs root (chroot): sudo python3 tests/test_post_flash_check.py")
	unittest.main()

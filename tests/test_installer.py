#!/usr/bin/env python3
"""Install the AnyKernel3 zip onto fake phones and check what ends up in boot.

Runs the real installer: update-binary, anykernel.sh (filled in by the same
function build.sh uses) and the bundled arm64 busybox and magiskboot, through
qemu-user, in a chroot that looks enough like a booted Android. The only stand-ins
are getprop, the zygote process, and the kernels: small files with a kernel's
version string in them.

Needs root, unshare and a static qemu-aarch64 (package qemu-user-static, or
qemu-user on newer systems):

    sudo python3 tests/test_installer.py
"""

import concurrent.futures
import os
import pathlib
import random
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile

REPO = pathlib.Path(__file__).resolve().parent.parent
AK3 = REPO / "ak3"
WORK = pathlib.Path(os.environ.get("INSTALLER_TEST_DIR", "/nonexistent"))
PARTITION = 8 * 1024 * 1024
PAGE = 4096

# Shell noise that reads like a failure on the phone's screen
SHELL_ERRORS = re.compile(
	r"bad number|unexpected operator|syntax error|not found|File exists|No such file|"
	r"can't open|applet not found|Permission denied|unary operator|missing \]",
)

STOCK_66 = "6.6.98-android15-8-gabcdef012345-ab13900000-4k"
STOCK_612_GEN6 = "6.12.81-android16-6-ge0dafbce8d5c-ab16588451-4k"
STOCK_612_GEN7 = "6.12.97-android16-7-gfd16b21e2b97-ab17094856-4k"
STOCK_515_A14 = "5.15.149-android14-11-gabcdef012345-ab12000000"
STOCK_515_A13 = "5.15.149-android13-8-gabcdef012345-ab12000000"

# What the build fills into each line's installer: Linux version, KMI, generation
ZIPS = {
	"5.10": ("5.10", "android12", "9"),
	"android14-5.15": ("5.15", "android14", "11"),
	"6.6": ("6.6", "android15", "8"),
	"6.12": ("6.12", "android16", "7"),
	"gen6-6.12": ("6.12", "android16", "6"),
}


def kernel(release, novagki=False):
	"""A stand-in arm64 Image: its header, noise, and the strings a kernel has."""
	rng = random.Random(f"{release}{novagki}")
	head = bytearray(64)
	struct.pack_into("<QQQ", head, 8, 0, 1 << 20, 0xA)
	head[56:60] = b"ARM\x64"
	text = [b"Linux version %s (%s)"]
	if release:
		text.append(f"Linux version {release} (kleaf@build-host) (clang) #1 SMP PREEMPT".encode())
	if novagki:
		text.append(b"bbr3")
	noise = rng.randbytes(400_000)
	return bytes(head) + noise + b"\0" + b"\0".join(text) + b"\0" + rng.randbytes(400_000)


def boot_image(kernel_data, ramdisk=b""):
	"""A boot image with header version 4, padded to the partition's size."""
	header = struct.pack(
		"<8sIIII4II1536sI", b"ANDROID!", len(kernel_data), len(ramdisk), 0, 1584, 0, 0, 0, 0, 4, b"", 0)
	pad = lambda d: d + b"\0" * (-len(d) % PAGE)
	image = pad(header) + pad(kernel_data) + pad(ramdisk)
	return image + b"\0" * (PARTITION - len(image))


def run(cmd, **kw):
	return subprocess.run(cmd, check=True, capture_output=True, **kw)


def initramfs(files):
	"""A cpio archive (newc) with these files."""
	out = b""
	for ino, (name, data) in enumerate([*files.items(), ("TRAILER!!!", b"")], 1):
		path = name.encode() + b"\0"
		fields = [ino, 0o100755 if data else 0, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(path), 0]
		out += b"070701" + b"".join(b"%08X" % f for f in fields) + path
		out += b"\0" * (-len(out) % 4) + data
		out += b"\0" * (-len(out) % 4)
	return out + b"\0" * (-len(out) % 512)


def lz4(data):
	"""Compressed the way GKI boot images are, with the installer's own magiskboot."""
	return subprocess.run(
		[AK3 / "tools/magiskboot", "compress=lz4_legacy", "-", "-"], input=data, capture_output=True, check=True).stdout


def make_zip(path, line, image):
	"""ak3/ as build.sh packs it, filled in by its fill_installer."""
	linux, kmi, gen = ZIPS[line]
	stage = path.with_suffix(".d")
	shutil.copytree(AK3, stage)
	env = dict(
		os.environ, KERNEL_NAME="NovaGKI", RELEASE="v26.01.01-r1", LINUX_VERSION=f"{linux}.999", VARIANT="Test",
		KERNEL_VERSION=linux, ZIP_KMI=kmi, ZIP_KMI_GEN=gen, GKI_RELEASES_REPO="https://example.com/NovaGKI")
	run(["bash", "-c", f"source '{REPO}/functions.sh'; fill_installer '{stage}/anykernel.sh'"], env=env, cwd=path.parent)
	(stage / "Image").write_bytes(image)
	with zipfile.ZipFile(path, "w", zipfile.ZIP_STORED) as z:
		for f in sorted(stage.rglob("*")):
			if f.is_file():
				z.write(f, f.relative_to(stage))
	shutil.rmtree(stage)


class Phone:
	"""A chroot with boot_a and boot_b, running a kernel from one of them."""

	def __init__(self, name, running, boot_a, boot_b, slot="_a"):
		self.root = WORK / name
		self.running, self.slot = running, slot
		r = self.root
		for d in ("system/bin", "sbin", "dev/block/by-name", "proc", "sdcard/Download", "data/ak/tmp", "tmp"):
			(r / d).mkdir(parents=True)
		busybox = AK3 / "tools/busybox"
		shutil.copy(busybox, r / "system/bin/busybox")
		for applet in run([busybox, "--list"], text=True).stdout.split():
			if applet not in ("busybox", "getprop"):
				os.symlink("busybox", r / "system/bin" / applet)
		os.symlink("/system/bin/sh", r / "sbin/sh")
		getprop = r / "system/bin/getprop"
		getprop.write_text(f'#!/system/bin/sh\n[ "$1" = ro.boot.slot_suffix ] && echo {slot}\nexit 0\n')
		getprop.chmod(0o755)
		run(["mount", "-t", "proc", "proc", r / "proc"])
		for dev in ("null", "zero"):
			(r / "dev" / dev).touch()
			run(["mount", "--bind", f"/dev/{dev}", r / "dev" / dev])
		self.before = {"_a": boot_a, "_b": boot_b}
		for s, image in self.before.items():
			# AnyKernel3 zeroes the partition until it's full, so each one is a
			# file system with exactly its size
			d = r / f"dev/block/slot{s}"
			d.mkdir()
			run(["mount", "-t", "tmpfs", "-o", f"size={PARTITION}", "tmpfs", d])
			(d / "boot").write_bytes(image)
			os.symlink(f"/dev/block/slot{s}/boot", r / f"dev/block/by-name/boot{s}")

	def boot(self, slot):
		return (self.root / f"dev/block/slot{slot}/boot").read_bytes()

	def unpacked(self, slot, part):
		"""The kernel or ramdisk.cpio in a slot's boot image, decompressed."""
		d = self.root / f"tmp/unpack{slot}"
		shutil.rmtree(d, ignore_errors=True)
		d.mkdir()
		(d / "boot.img").write_bytes(self.boot(slot))
		run([AK3 / "tools/magiskboot", "unpack", "boot.img"], cwd=d)
		return (d / part).read_bytes()

	def backups(self):
		d = self.root / "sdcard/NovaGKI"
		return {f.name: f.read_bytes() for f in d.iterdir()} if d.is_dir() else {}

	def install(self, line, image, inactive_slot=False):
		zip_path = self.root / "sdcard/Download/NovaGKI.zip"
		make_zip(zip_path, line, image)
		shutil.copy(AK3 / "META-INF/com/google/android/update-binary", self.root / "data/ak/update-binary")
		env = {"PATH": "/system/bin", "POSTINSTALL": "/data/ak", "QEMU_UNAME": self.running}
		if inactive_slot:
			env["SLOT_SELECT"] = "inactive"
		# Apps run the installer while Android is up, which it tells by zygote
		zygote = subprocess.Popen(["zygote64", "-c", "read wait"], executable=shutil.which("bash"), stdin=subprocess.PIPE)
		try:
			p = subprocess.run(
				[shutil.which("chroot"), self.root, "/system/bin/busybox", "ash", "-c",
				 "exec 3>&1; busybox ash /data/ak/update-binary 3 3 /sdcard/Download/NovaGKI.zip"],
				env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=240)
		finally:
			zygote.communicate()
		# What the app shows: the text of the ui_print commands, and the log
		lines = (re.sub(r"^\s*ui_print ?", "", l) for l in p.stdout.decode("utf-8", "replace").splitlines())
		self.output = "\n".join(l for l in lines if l.strip())
		self.ok = p.returncode == 0 and "Done!" in self.output
		return self


NEW = kernel("0.0.0-new-kernel", novagki=True)
INIT = b"the phone's own init"

# name: phone, then what to install
SCENARIOS = {
	"stock": lambda n: Phone(
		n, STOCK_515_A14, boot_image(lz4(kernel(STOCK_515_A14))), boot_image(lz4(kernel("5.15.100-android14-11-gold")))
	).install("android14-5.15", NEW),
	"stock_with_ramdisk": lambda n: Phone(
		n, "5.10.149-android12-9-gabc-ab9500129",
		boot_image(lz4(kernel("5.10.149-android12-9-gabc-ab9500129")), lz4(initramfs({"init": INIT}))), boot_image(lz4(kernel("5.10.100-android12-9-gold")))
	).install("5.10", NEW),
	"wrong_kmi": lambda n: Phone(
		n, STOCK_515_A13, boot_image(lz4(kernel(STOCK_515_A13))), boot_image(lz4(kernel(STOCK_515_A13)))
	).install("android14-5.15", NEW),
	"wrong_generation": lambda n: Phone(
		n, STOCK_612_GEN6, boot_image(lz4(kernel(STOCK_612_GEN6))), boot_image(lz4(kernel(STOCK_66)))
	).install("6.12", NEW),
	"over_novagki": lambda n: Phone(
		n, "6.6.144-NovaGKI-r49-9957fce3c", boot_image(lz4(kernel("6.6.144-NovaGKI-r49-9957fce3c", True))), boot_image(lz4(kernel(STOCK_66)))
	).install("6.6", NEW),
	"over_stock_name": lambda n: Phone(
		n, "6.12.92-android16-6-g500fcddf492f-4k", boot_image(lz4(kernel("6.12.92-android16-6-g500fcddf492f-4k", True))), boot_image(lz4(kernel(STOCK_66)))
	).install("gen6-6.12", NEW),
	# After an update that moved the phone from 6.6 to 6.12: still running 6.6
	# from slot b, installing to slot a before the first reboot into it
	"updated_slot_right_zip": lambda n: Phone(
		n, STOCK_66, boot_image(lz4(kernel(STOCK_612_GEN6))), boot_image(lz4(kernel(STOCK_66))), slot="_b"
	).install("gen6-6.12", NEW, inactive_slot=True),
	"updated_slot_old_zip": lambda n: Phone(
		n, STOCK_66, boot_image(lz4(kernel(STOCK_612_GEN6))), boot_image(lz4(kernel(STOCK_66))), slot="_b"
	).install("6.6", NEW, inactive_slot=True),
	"updated_slot_wrong_generation": lambda n: Phone(
		n, STOCK_612_GEN7, boot_image(lz4(kernel(STOCK_612_GEN6))), boot_image(lz4(kernel(STOCK_612_GEN7))), slot="_b"
	).install("6.12", NEW, inactive_slot=True),
	# A NovaGKI kernel of the wrong generation in the slot says nothing about
	# the phone: the right zip has to be able to replace it
	"replace_wrong_novagki": lambda n: Phone(
		n, STOCK_612_GEN6, boot_image(lz4(kernel("6.12.122-android16-7-ge8f0748eedc3-4k", True))), boot_image(lz4(kernel(STOCK_612_GEN6))), slot="_b"
	).install("gen6-6.12", NEW, inactive_slot=True),
	"unreadable_kernel": lambda n: Phone(
		n, STOCK_66, boot_image(lz4(kernel(None))), boot_image(lz4(kernel(STOCK_66)))
	).install("6.6", NEW),
}
PHONES = {}


def setUpModule():
	with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
		jobs = {name: pool.submit(make, name) for name, make in SCENARIOS.items()}
		PHONES.update({name: job.result() for name, job in jobs.items()})


class InstallerTest(unittest.TestCase):
	def assertInstalled(self, phone, slot):
		other = {"_a": "_b", "_b": "_a"}[slot]
		self.assertTrue(phone.ok, phone.output)
		self.assertTrue(phone.unpacked(slot, "kernel") == NEW, f"boot{slot} doesn't have the zip's kernel\n{phone.output}")
		self.assertTrue(phone.boot(other) == phone.before[other], f"boot{other} was changed\n{phone.output}")

	def assertRefused(self, phone, *reason):
		self.assertFalse(phone.ok, phone.output)
		self.assertIn("Unsupported device, abort.", phone.output)
		for text in reason:
			self.assertIn(text, phone.output)
		for slot in ("_a", "_b"):
			self.assertTrue(phone.boot(slot) == phone.before[slot], f"boot{slot} was changed\n{phone.output}")

	def test_no_scenario_prints_shell_errors(self):
		for name, phone in PHONES.items():
			with self.subTest(name):
				self.assertEqual([l for l in phone.output.splitlines() if SHELL_ERRORS.search(l)], [])

	def test_installs_over_stock_and_backs_it_up(self):
		p = PHONES["stock"]
		self.assertInstalled(p, "_a")
		self.assertEqual(list(p.backups()), [f"boot_a-{STOCK_515_A14}.img"])
		self.assertTrue(p.backups()[f"boot_a-{STOCK_515_A14}.img"] == p.before["_a"], "the backup differs from the partition")

	def test_installs_with_a_ramdisk_in_boot(self):
		p = PHONES["stock_with_ramdisk"]
		self.assertInstalled(p, "_a")
		self.assertIn(INIT, p.unpacked("_a", "ramdisk.cpio"))

	def test_refuses_another_kmi(self):
		self.assertRefused(PHONES["wrong_kmi"], "android13-5.15")

	def test_refuses_another_kmi_generation(self):
		self.assertRefused(PHONES["wrong_generation"], "generation 7", "generation 6")

	def test_installs_over_novagki_without_a_backup(self):
		p = PHONES["over_novagki"]
		self.assertInstalled(p, "_a")
		self.assertEqual(p.backups(), {})
		self.assertNotIn("can't be checked", p.output)

	def test_stock_named_novagki_is_not_backed_up_as_stock(self):
		p = PHONES["over_stock_name"]
		self.assertInstalled(p, "_a")
		self.assertEqual(p.backups(), {})

	def test_other_slot_takes_the_zip_for_its_updated_kernel(self):
		self.assertInstalled(PHONES["updated_slot_right_zip"], "_a")

	def test_other_slot_refuses_the_zip_for_the_running_kernel(self):
		self.assertRefused(PHONES["updated_slot_old_zip"], "6.12.81-android16-6")

	def test_other_slot_refuses_the_running_kernels_generation(self):
		self.assertRefused(PHONES["updated_slot_wrong_generation"], "6.12.81-android16-6")

	def test_a_wrong_novagki_kernel_can_be_replaced(self):
		self.assertInstalled(PHONES["replace_wrong_novagki"], "_a")

	def test_unreadable_kernel_falls_back_to_the_running_one(self):
		self.assertInstalled(PHONES["unreadable_kernel"], "_a")


def static_qemu():
	for name in ("qemu-aarch64-static", "qemu-aarch64"):
		path = shutil.which(name)
		if path and b"interpreter" not in run(["file", "-L", path]).stdout:
			return path
	sys.exit("Needs a static qemu-aarch64: apt install qemu-user-static (or qemu-user)")


def register_arm64():
	"""Let the kernel run arm64 programs through qemu, also inside a chroot (F)."""
	try:
		if run([AK3 / "tools/busybox", "echo", "ok"], text=True).stdout.strip() == "ok" and any(
			"flags: " in t and "F" in t.split("flags: ")[1].split("\n")[0]
			for t in (f.read_text() for f in pathlib.Path("/proc/sys/fs/binfmt_misc").glob("*aarch64*"))
		):
			return
	except (OSError, subprocess.CalledProcessError):
		pass
	misc = pathlib.Path("/proc/sys/fs/binfmt_misc")
	if not (misc / "register").exists():
		run(["mount", "-t", "binfmt_misc", "binfmt_misc", misc])
	magic = r"\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\xb7\x00"
	mask = r"\xff\xff\xff\xff\xff\xff\xff\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff"
	(misc / "register").write_text(f":novagki-aarch64:M::{magic}:{mask}:{static_qemu()}:F")


if __name__ == "__main__":
	if os.environ.get("INSTALLER_TEST_DIR"):
		unittest.main()
	if os.geteuid() != 0:
		sys.exit("Needs root (chroot and mounts): sudo python3 tests/test_installer.py")
	register_arm64()
	# The mounts live in a namespace of their own, gone when the tests end, so
	# deleting the directory afterwards can't reach through them
	with tempfile.TemporaryDirectory(prefix="installer-test-") as tmp:
		sys.exit(subprocess.run(
			["unshare", "--mount", "--propagation", "private", sys.executable, os.path.abspath(__file__), *sys.argv[1:]],
			env=dict(os.environ, INSTALLER_TEST_DIR=tmp)).returncode)

#!/usr/bin/env python3
"""Checks of build.sh's functions and the release step that need no kernel source.

    python3 tests/test_build.py
"""

import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest

REPO = pathlib.Path(__file__).resolve().parent.parent

# check_version() as in Linux 5.10's kernel/module.c and 6.x's kernel/module/version.c
CHECK_VERSION = '''\
int check_version(const struct load_info *info,
		  const char *symname, struct module *mod, const s32 *crc)
{
	if (!crc)
		return 1;
	return 1;

bad_version:
	pr_warn("%s: disagrees about version of symbol %s\\n",
	       info->name, symname);
	return 0;
}

int check_modstruct_version(void)
{
	return 0;
}
'''


def bash(script, cwd=None, **env):
	"""Run a script with functions.sh loaded."""
	return subprocess.run(
		["bash", "-c", f"source '{REPO}/functions.sh'\n{script}"], cwd=cwd, text=True,
		stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env={**os.environ, **env})


class TempDir(unittest.TestCase):
	def setUp(self):
		tmp = tempfile.TemporaryDirectory()
		self.addCleanup(tmp.cleanup)
		self.dir = pathlib.Path(tmp.name)

	def write(self, path, text):
		p = self.dir / path
		p.parent.mkdir(parents=True, exist_ok=True)
		p.write_text(text)
		return p


class KmiGeneration(TempDir):
	"""The build stops when Google moves a line to another KMI generation."""

	def check(self, line, source_text, file="build.config.constants"):
		self.write(file, source_text)
		return bash(f"check_kmi_generation '{self.dir}'", GKI_LINE=line)

	def test_expected_generation_passes(self):
		self.assertEqual(self.check("6.12", "BRANCH=android16-6.12\nKMI_GENERATION=7\n").returncode, 0)

	def test_older_lines_keep_it_in_build_config_common(self):
		self.assertEqual(self.check("5.10", "KMI_GENERATION=9\n", "build.config.common").returncode, 0)

	def test_a_new_generation_stops_the_build_and_says_what_changed(self):
		r = self.check("6.12", "KMI_GENERATION=8\n")
		self.assertNotEqual(r.returncode, 0)
		self.assertRegex(r.stdout, r"::error::6\.12.*generation 8.*7")

	def test_a_source_without_a_generation_stops_the_build(self):
		r = self.check("6.12", "BRANCH=android16-6.12\n")
		self.assertNotEqual(r.returncode, 0)
		self.assertIn("::error::6.12", r.stdout)

	def test_every_line_the_builder_offers_has_its_tables_filled(self):
		sys.path.insert(0, str(REPO / "py"))
		matrix = (REPO / "py/generate-matrix.py").read_text()
		lines = json.loads(re.search(r"ALL_KERNEL_VERSIONS: List\[str\] = (\[.*?\])", matrix).group(1))
		self.assertGreater(len(lines), 5)
		for line in lines:
			for table in ("ANDROID_RELEASE_FOR_KVER", "GKI_BRANCH", "GKI_AOSP_BRANCH", "GKI_SUSFS_BRANCH", "GKI_KMI_GENERATION"):
				with self.subTest(line=line, table=table):
					self.assertTrue(bash(f'echo -n "${{{table}[{line}]:-}}"').stdout)

	def test_generation_lines_expect_the_generation_in_their_name(self):
		self.assertEqual(bash('echo -n "${GKI_KMI_GENERATION[gen6-6.12]}"').stdout, "6")


class ForceLoad(TempDir):
	"""Modules with other symbol versions load only when the build asks for it."""

	def patched(self, path, **env):
		f = self.write(path, CHECK_VERSION)
		r = bash("setup_module_version_check", cwd=self.dir, **env)
		self.assertEqual(r.returncode, 0, r.stdout)
		return f.read_text()

	def test_off_by_default(self):
		for path in ("kernel/module.c", "kernel/module/version.c"):
			with self.subTest(path):
				self.assertEqual(self.patched(path, FORCE_LOAD=""), CHECK_VERSION)

	def test_on_when_asked_for(self):
		text = self.patched("kernel/module/version.c", FORCE_LOAD="true")
		self.assertRegex(text, r'but ignore\.\.\.\\n",\s*info->name, symname\);\s*return 1;')
		self.assertIn("check_modstruct_version(void)\n{\n\treturn 0;", text)

	def test_asked_for_but_not_possible_is_an_error(self):
		self.write("kernel/module/version.c", "int check_version(void) { return 1; }\n")
		self.assertNotEqual(bash("setup_module_version_check", cwd=self.dir, FORCE_LOAD="true").returncode, 0)

	def test_no_common_patch_forces_it(self):
		forcing = [p.name for p in (REPO / "kernel-patches/common").rglob("*.patch") if "but ignore" in p.read_text(errors="replace")]
		self.assertEqual(forcing, [])


class RustToolchain(TempDir):
	"""GKI's Rust code is built with the exact compiler build the source names."""

	def setUp(self):
		super().setUp()
		self.write("ksrc/arch/arm64/configs/gki_defconfig", "CONFIG_RUST=y\n")
		self.source("1.82.0.p2")
		# What an archive holds: a rustc that, like Google's, doesn't name its patch level
		self.tool("archive/bin/rustc", "rustc 1.82.0-dev (f6e511eec 2024-10-15)")
		for f in ("bin/rustdoc", "bin/rustfmt", "bin/cargo", "lib64/libc++.so", "lib/libstd.so", "lib/rustlib/src/x",
		          "lib/rustlib/x86_64-unknown-linux-gnu/x", "lib/rustlib/etc/x"):
			self.write(f"archive/{f}", "")
		self.tool("work/.rust/cargo/bin/bindgen", "bindgen 0.69.5")

	def source(self, version):
		self.write("ksrc/build.config.constants", f"RUSTC_VERSION={version}\n")

	def tool(self, path, version):
		self.write(path, f"#!/bin/sh\necho '{version}'\n").chmod(0o755)

	def setup_toolchain(self, published="1.82.0 1.82.0.p1 1.82.0.p2"):
		"""Run it with Google's server replaced by one that has the published versions."""
		return bash(f"""
			download_gitiles_archive() {{
				local name="${{1##*/}}"
				echo "$name" >> '{self.dir}/downloads'
				[[ " {published} " == *" ${{name%.tar.gz}} "* ]] || return 1
				tar -czf "$2" -C '{self.dir}/archive' bin lib lib64
			}}
			setup_rust_toolchain '{self.dir}/ksrc' || exit 1
			echo "RUSTC=$(command -v rustc)"
		""", WORKDIR=str(self.dir / "work"))

	def downloads(self):
		f = self.dir / "downloads"
		return f.read_text().split() if f.exists() else []

	def test_installs_the_exact_build_the_source_names(self):
		r = self.setup_toolchain()
		self.assertEqual(r.returncode, 0, r.stdout)
		self.assertEqual(self.downloads(), ["1.82.0.p2.tar.gz"])

	def test_another_patch_level_is_not_taken_for_it(self):
		self.source("1.82.0")
		self.assertEqual(self.setup_toolchain().returncode, 0)
		self.source("1.82.0.p2")
		r = self.setup_toolchain()
		self.assertEqual(r.returncode, 0, r.stdout)
		self.assertEqual(self.downloads(), ["1.82.0.tar.gz", "1.82.0.p2.tar.gz"])
		self.assertRegex(r.stdout, r"RUSTC=\S*1\.82\.0\.p2/bin/rustc")

	def test_an_installed_one_is_reused(self):
		self.setup_toolchain()
		self.assertEqual(self.setup_toolchain().returncode, 0)
		self.assertEqual(self.downloads(), ["1.82.0.p2.tar.gz"])

	def test_an_unpublished_build_stops_instead_of_falling_back(self):
		r = self.setup_toolchain(published="1.82.0 1.82.0.p1")
		self.assertNotEqual(r.returncode, 0)
		self.assertIn("1.82.0.p2", r.stdout)
		self.assertNotIn("RUSTC=", r.stdout)


class ReleaseState(TempDir):
	"""A run with failed builds is published as a pre-release, never as Latest."""

	def release(self, *jobs, matrix=None, **inputs):
		"""jobs: (line, variant code, name, outcome). Returns what the release step gets."""
		for line, ksu, name, outcome in jobs:
			job = f"{line}-{ksu}+SUSFS"
			linux = f"{line.split('-')[-1]}.99"
			prefix = f"{line.rsplit('-', 1)[0]}-" if "-" in line else ""
			self.write(f"release-artifacts/build-env-{job}.txt", "\n".join((
				"RELEASE_REPO=o/r", "RELEASE=v26.01.01-r9", "RELEASE_NAME=NovaGKI v26.01.01-r9", "KERNEL_NAME=NovaGKI-r9",
				f"LINUX_VERSION={linux}", f"BASE_NAME=NovaGKI-{name}+SuSFS", f"KSU={ksu}", "KSU_SUSFS=true", "KSU_COMPAT=false",
				f"VARIANT={name}+SuSFS", f"KERNEL_VERSION={line}", "ANDROID_RELEASE=16", f"BUILD_OUTCOME={outcome}",
				f"BOOT_TEST_OUTCOME={outcome}", f"JOB_STATUS={outcome}", f"BUILD_VARIANT={job}", "")))
			if outcome == "success":
				self.write(f"release-artifacts/NovaGKI-{name}+SuSFS-v26.01.01-r9-{prefix}{linux}.zip", "zip")
		entries = matrix or [{"name": f"{l}-{k}+SUSFS", "KSU": k, "KSU_SUSFS": "true", "kernel_version": l} for l, k, _, _ in jobs]
		env_file = self.write("github_env", "")
		r = subprocess.run(
			[sys.executable, REPO / ".github/scripts/prepare_release.py"], cwd=self.dir, text=True, capture_output=True,
			env={**os.environ, "GITHUB_ENV": str(env_file), "MATRIX": json.dumps({"include": entries}), "RUN_URL": "https://example.com/run", **inputs})
		self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
		env = dict(l.split("=", 1) for l in env_file.read_text().splitlines())
		return env, (self.dir / "release_body.md").read_text(), r.stdout

	def test_a_complete_run_is_not_held_back(self):
		env, body, _ = self.release(("6.12", "FSU", "FinaSU", "success"), ("gen6-6.12", "BSU", "BakaSU", "success"))
		self.assertEqual(env["INCOMPLETE"], "false")
		self.assertNotIn("Not every build succeeded", body)

	def test_a_failed_build_makes_it_incomplete(self):
		env, body, out = self.release(("6.12", "FSU", "FinaSU", "failure"), ("6.12", "BSU", "BakaSU", "success"))
		self.assertEqual(env["INCOMPLETE"], "true")
		self.assertIn("pre-release", body.split("Not every build succeeded")[1][:600])
		self.assertIn("::warning::", out)

	def test_a_build_that_left_nothing_makes_it_incomplete(self):
		matrix = [{"name": f"6.12-{k}+SUSFS", "KSU": k, "KSU_SUSFS": "true", "kernel_version": "6.12"} for k in ("BSU", "FSU")]
		env, _, _ = self.release(("6.12", "BSU", "BakaSU", "success"), matrix=matrix)
		self.assertEqual(env["INCOMPLETE"], "true")

	def test_force_loading_is_named_only_when_on(self):
		job = ("6.12", "BSU", "BakaSU", "success")
		self.assertIn("FORCE_LOAD", self.release(job, FORCE_LOAD_INPUT="true")[1])
		self.assertNotIn("FORCE_LOAD", self.release(job, FORCE_LOAD_INPUT="false")[1])

	def test_the_release_step_uses_it(self):
		workflow = (REPO / ".github/workflows/build.yml").read_text()
		for key in ("prerelease", "make_latest"):
			with self.subTest(key):
				self.assertRegex(workflow, rf"\n\s+{key}: .*env\.INCOMPLETE == 'true'")


if __name__ == "__main__":
	unittest.main()

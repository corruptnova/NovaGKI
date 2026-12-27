#!/usr/bin/env python3

import glob
import json
import os
import re

KERNEL_VERSION_ORDER = ["5.10", "5.15", "android14-5.15", "6.1", "6.6", "6.12", "gen6-6.12"]


def read_or_default(path, default="*No changelog available*"):
	if os.path.isfile(path):
		return open(path).read().rstrip("\n")
	return default


def slugify(text):
	text = text.lower()
	text = re.sub(r"[^\w\s-]", "", text)
	text = re.sub(r"\s+", "-", text.strip())
	return text


def parse_env_file(path):
	env = {}
	with open(path) as f:
		for line in f:
			line = line.strip()
			if "=" in line:
				key, value = line.split("=", 1)
				if key:
					env[key] = value
	return env


def load_build_envs():
	env_files = sorted(glob.glob("release-artifacts/build-env-*.txt"))
	if not env_files:
		raise SystemExit("ERROR: no build-env-*.txt files found in release-artifacts/")

	all_builds = [parse_env_file(f) for f in env_files]

	shared_env = {}
	for key in ("RELEASE_REPO", "RELEASE", "RELEASE_NAME", "KERNEL_NAME"):
		values = {b[key] for b in all_builds if b.get(key)}
		if not values:
			raise SystemExit(f"ERROR: missing required build-env value: {key}")
		shared_env[key] = sorted(values)[0]

	return all_builds, shared_env


def kernel_versions_present(all_builds):
	present = {b.get("KERNEL_VERSION") for b in all_builds if b.get("KERNEL_VERSION")}
	ordered = [v for v in KERNEL_VERSION_ORDER if v in present]
	ordered += sorted(present - set(ordered))
	return ordered


def variant_zip_name(build):
	"""Reconstruct the exact zip filename build.sh produced for this job."""
	base_name = build.get("BASE_NAME")
	release = build.get("RELEASE")
	linux_version = build.get("LINUX_VERSION")
	if not (base_name and release and linux_version):
		return None
	# A later KMI on the same Linux version (GKI line android14-5.15) carries its
	# Android release in the name, and an older KMI generation (gen6-6.12) its
	# generation, as build.sh does
	line = build.get("KERNEL_VERSION", "")
	if "-" in line:
		linux_version = f"{line.rsplit('-', 1)[0]}-{linux_version}"
	return f"{base_name}-{release}-{linux_version}.zip"


def variant_link(display_name, filename, repo, tag):
	return f"- [{display_name}](https://github.com/{repo}/releases/download/{tag}/{filename})"


def display_variant_name(build):
	name = build.get("BUILD_VARIANT", "")
	kver = build.get("KERNEL_VERSION", "")
	prefix = f"{kver}-"
	return name[len(prefix):] if name.startswith(prefix) else name


ROOT_NAMES = {
	"FSU": "FinaSU",
	"BSU": "BakaSU",
	"SSU": "SukiSU Nova",
	"KSU": "KernelSU",
}

SUKISU_NOVA_WEB = "https://git.nya.shirkneko.top:20003/shirkneko/SukiSU"

LTO_NAMES = {"fullLTO": "Full", "thinLTO": "Thin", "noneLTO": "None"}


def variant_name(build):
	"""The user-facing variant build.sh put in the zip name, e.g. Compat+NoLTO+FinaSU+SuSFS."""
	if build.get("VARIANT"):
		return build["VARIANT"]
	base_name = build.get("BASE_NAME", "")
	if "-" in base_name:
		return base_name.split("-", 1)[1]
	return display_variant_name(build)


# build.sh's names for each KSU setting, which start a variant's name
VARIANT_ROOTS = {
	"BSU": "BakaSU",
	"FSU": "FinaSU",
	"SSU": "SukiSU-Nova",
	"KSU": "KernelSU",
	"no": "Vanilla",
	"vnlto": "Vanilla+NoLTO",
}


def expected_variant_name(entry):
	"""The variant name build.sh gives a matrix entry, for a build that failed before it said."""
	name = VARIANT_ROOTS.get(entry.get("KSU", ""), "Vanilla")
	if entry.get("KSU_SUSFS") == "true":
		name += "+SuSFS"
	if entry.get("KSU") in ("no", "vnlto") or entry.get("No_DS") == "true":
		name += "+NoDS"
	if entry.get("KSU_COMPAT") == "true":
		name = ("Compat+" if entry.get("C_LTO") == "true" else "Compat+NoLTO+") + name
	return name


def load_matrix():
	"""This run's build matrix (the prepare job's), by job name; empty if it isn't given."""
	try:
		entries = json.loads(os.environ.get("MATRIX") or "{}").get("include", [])
	except (ValueError, AttributeError):
		print("[!] MATRIX isn't valid JSON: builds that never finished can't be listed")
		return {}
	return {e["name"]: e for e in entries if isinstance(e, dict) and e.get("name")}


def build_line(build, matrix):
	"""A build's GKI line (6.12, android14-5.15), even if it failed before saying."""
	if build.get("KERNEL_VERSION"):
		return build["KERNEL_VERSION"]
	job = build.get("BUILD_VARIANT", "")
	if job in matrix:
		return matrix[job].get("kernel_version", "?")
	return next((v for v in sorted(KERNEL_VERSION_ORDER, key=len, reverse=True) if job.startswith(f"{v}-")), "?")


def failure_reason(build):
	"""Why a build's job didn't succeed, or None if it did (or predates these fields)."""
	if build.get("JOB_STATUS", "success") in ("", "success"):
		return None
	if build.get("BUILD_OUTCOME") != "success":
		return "the build failed"
	if build.get("BOOT_TEST_OUTCOME") == "failure":
		return "it failed the boot test"
	return "a step after the build failed"


def split_failed_builds(all_builds, existing_zips, matrix):
	"""Builds to list in the release, and the ones whose job failed or never finished.

	A failed build still saves its environment, with whatever it got to: no
	compiler, maybe no variant name. Its zip isn't in the release (the boot
	test moves a failing build's zip away), so it's left out of the variant
	table and its line's details. A build whose zip made it is kept and noted.
	"""
	usable, failed = [], []
	for b in all_builds:
		reason = failure_reason(b)
		zip_name = variant_zip_name(b)
		in_release = bool(zip_name and zip_name in existing_zips)
		if reason is None or in_release:
			usable.append(b)
		if reason is not None:
			job = b.get("BUILD_VARIANT", "")
			failed.append({
				"line": build_line(b, matrix),
				"variant": b.get("VARIANT") or expected_variant_name({**matrix.get(job, {}), **b}),
				"reason": reason,
				"in_release": in_release,
			})
	# A job cancelled or lost before it saved anything left no environment
	saved = {b.get("BUILD_VARIANT") for b in all_builds}
	for job, entry in matrix.items():
		if job not in saved:
			failed.append({
				"line": entry.get("kernel_version", "?"),
				"variant": expected_variant_name(entry),
				"reason": "it didn't finish",
				"in_release": False,
			})
	order = {v: i for i, v in enumerate(KERNEL_VERSION_ORDER)}
	failed.sort(key=lambda f: (order.get(f["line"], len(order)), f["line"], f["variant"]))
	return usable, failed


def failure_text(f):
	if f["in_release"]:
		return f"built, but {f['reason']}: check the run's log before flashing it"
	return f"{f['reason']}, so it isn't in this release"


def is_incomplete(failed):
	"""Whether a kernel this run should have made isn't in the release."""
	return any(not f["in_release"] for f in failed)


def failed_builds_note(failed, run_url):
	if not failed:
		return ""
	where = f"[The build run]({run_url}) has the logs." if run_url else "The build run in Actions has the logs."
	items = "\n".join(f"> - **{f['line']} {f['variant']}**: {failure_text(f)}" for f in failed)
	state = "> So this is a pre-release: the last complete release stays the latest one.\n>\n" if is_incomplete(failed) else ""
	return f"> [!Caution]\n> **Not every build succeeded:**\n{items}\n>\n{state}> {where}\n\n"


def variant_traits(build, inputs):
	"""Root, SuSFS, LTO, Compat and DroidSpaces/NetHunter for one build."""
	name = variant_name(build)
	compat = build.get("KSU_COMPAT") == "true" or name.startswith("Compat+")
	# build.sh turns DroidSpaces/NetHunter off for NoDS and Vanilla builds
	no_ds = build.get("No_DS") == "true" or "NoDS" in name or build.get("KSU") in ("no", "vnlto")
	if "NoLTO" in name:
		lto = "None"
	elif build.get("BUILD_LTO"):
		# What the build actually used: 6.12+ builds turn LTO off to keep GKI's KMI
		lto = LTO_NAMES.get(build["BUILD_LTO"], build["BUILD_LTO"])
	else:
		lto = LTO_NAMES.get(inputs["lto"], inputs["lto"] or "Unknown")
	return {
		"root": ROOT_NAMES.get(build.get("KSU", ""), "None"),
		"susfs": build.get("KSU_SUSFS") == "true",
		"lto": lto,
		"compat": compat,
		"ds_nh": not no_ds and "true" in (inputs["droidspaces"], inputs["nh"]),
	}


def lto_exceptions(used, expected):
	"""'6.12: none' for each line in used ({line: LTO}) whose LTO isn't expected, in line order."""
	order = [v for v in KERNEL_VERSION_ORDER if v in used] + sorted(set(used) - set(KERNEL_VERSION_ORDER))
	return ", ".join(f"{kv}: {'none' if used[kv] == 'None' else used[kv]}" for kv in order if used[kv] != expected)


def variant_lto(builds, inputs):
	"""A variant's LTO column: what most of its lines used, plus the lines that differ.

	The LTO input doesn't reach every line: build.sh builds 6.12+ without LTO,
	whose GKI symbol CRCs (gendwarfksyms) need non-LTO objects. So one variant
	can be Full LTO on 5.10-6.6 and have none on 6.12, e.g. "Full (6.12: none)".
	"""
	used = {b.get("KERNEL_VERSION", "?"): variant_traits(b, inputs)["lto"] for b in builds}
	values = list(used.values())
	setting = LTO_NAMES.get(inputs["lto"], inputs["lto"])
	main = setting if setting in values else max(values, key=values.count)
	cell = main if main != "None" else "❌"
	exceptions = lto_exceptions(used, main)
	return f"{cell} ({exceptions})" if exceptions else cell


def lto_setting_text(all_builds, inputs):
	"""The release's LTO setting, plus the lines that built without it (NoLTO variants aside)."""
	setting = LTO_NAMES.get(inputs["lto"], inputs["lto"] or "Unknown")
	used = {
		b.get("KERNEL_VERSION", "?"): variant_traits(b, inputs)["lto"]
		for b in all_builds
		if "NoLTO" not in variant_name(b)
	}
	exceptions = lto_exceptions(used, setting)
	if not exceptions:
		return setting
	text = f"{setting}, except {exceptions}"
	if all(used[kv] == "None" for kv in used if used[kv] != setting):
		text += " (GKI's symbol checksums there need a build without LTO)"
	return text


def variant_summary(traits):
	parts = [f"{traits['root']} root" if traits["root"] != "None" else "no root"]
	if traits["susfs"]:
		parts.append("SuSFS")
	parts.append("no LTO" if traits["lto"] == "None" else f"{traits['lto']} LTO")
	if traits["compat"]:
		parts.append("Compat build")
	if not traits["ds_nh"]:
		parts.append("no DroidSpaces/NetHunter")
	return ", ".join(parts)


def variant_table(all_builds, inputs):
	"""Markdown table of the variants actually in this release, plus whether any is Compat/FinaSU/SukiSU Nova."""
	yes_no = lambda v: "✅" if v else "❌"
	by_variant = {}
	for b in all_builds:
		by_variant.setdefault(variant_name(b), []).append(b)
	# One row per variant across all lines; LTO is the only trait that differs by line
	rows = {
		name: dict(variant_traits(builds[0], inputs), lto=variant_lto(builds, inputs))
		for name, builds in by_variant.items()
	}
	lines = [
		"| Variant | Root | SuSFS | LTO | Compat | DroidSpaces / NetHunter |",
		"|---------|------|-------|-----|--------|-------------------------|",
	]
	for name in sorted(rows, key=lambda n: (n.startswith("Compat"), n)):
		t = rows[name]
		root = t["root"] if t["root"] != "None" else "❌"
		lines.append(f"| {name} | {root} | {yes_no(t['susfs'])} | {t['lto']} | {yes_no(t['compat'])} | {yes_no(t['ds_nh'])} |")
	has_compat = any(t["compat"] for t in rows.values())
	has_finasu = any(t["root"] == "FinaSU" for t in rows.values())
	has_sukisu = any(t["root"] == "SukiSU Nova" for t in rows.values())
	return "\n".join(lines), has_compat, has_finasu, has_sukisu


def build_kernel_section(kernel_version, builds, repo, tag, existing_zips, inputs, failed=(), run_url=""):
	android_release = builds[0].get("ANDROID_RELEASE", "unknown")
	# kernel_version is the GKI line: 5.15, android14-5.15 for a later KMI, or
	# gen6-6.12 for an older KMI generation, which gets its own section
	label = f"Android{android_release}-{kernel_version.split('-')[-1]}-LTS"
	if kernel_version.startswith("gen"):
		label += f"-KMI-{kernel_version.split('-')[0]}"
	anchor_title = f"{label} Files"

	representative = next((b for b in builds if b.get("KSU_SUSFS") == "true"), builds[0])

	file_lines = []
	for b in sorted(builds, key=lambda b: (variant_name(b).startswith("Compat"), variant_name(b))):
		zip_name = variant_zip_name(b)
		if zip_name and zip_name in existing_zips:
			link = variant_link(variant_name(b), zip_name, repo, tag)
			file_lines.append(f"{link}: {variant_summary(variant_traits(b, inputs))}")
	why = f" ([logs]({run_url}))" if run_url else ""
	file_lines += [f"- {f['variant']}: {'⚠️' if f['in_release'] else '❌'} {failure_text(f)}{why}" for f in failed]
	files_block = "\n".join(file_lines) if file_lines else "- *No build artifacts found*"

	wireless_prefix = f"WirelessKSU-{kernel_version}-"
	wireless_zips = sorted(z for z in existing_zips if z.startswith(wireless_prefix))
	if inputs["nh"] != "true":
		wireless_block = "None (NetHunter disabled for this run)"
	elif wireless_zips:
		wireless_block = "\n".join(
			f"- [{z[:-4]}](https://github.com/{repo}/releases/download/{tag}/{z})"
			for z in wireless_zips
		)
	else:
		wireless_block = "*Built-in driver, no separate module needed*"

	susfs_changelog_file = f"release-artifacts/susfs_changelog-{kernel_version}.txt"
	susfs_version = representative.get("SUSFS_VERSION", "Not included")

	anchor_id = slugify(label)
	section = f"""<a name="{anchor_id}"></a>
## {anchor_title}

**Downloads:**
{files_block}

**Kali NetHunter KernelSU modules:**
{wireless_block}

**Build details:**
- Linux version: {representative.get('LINUX_VERSION', 'unknown')}
- Compiler: {representative.get('COMPILER_STRING', 'unknown')}
- SuSFS: {susfs_version}

**SuSFS changelog for this line (last 5 commits):**

{read_or_default(susfs_changelog_file)}
"""
	return label, section


def build_release_body():
	all_builds, shared_env = load_build_envs()
	repo = shared_env["RELEASE_REPO"]
	tag = shared_env["RELEASE"]
	release_name = shared_env["RELEASE_NAME"]

	existing_zips = {os.path.basename(p) for p in glob.glob("release-artifacts/*.zip")}
	run_url = os.environ.get("RUN_URL", "")
	all_builds, failed = split_failed_builds(all_builds, existing_zips, load_matrix())
	versions = kernel_versions_present(all_builds)

	inputs = {
		"nh": os.environ.get("NH_INPUT", ""),
		"nm": os.environ.get("NM_INPUT", ""),
		"droidspaces": os.environ.get("DROIDSPACES_INPUT", ""),
		"lto": os.environ.get("LTO_INPUT", ""),
		"autofdo": os.environ.get("AUTOFDO_INPUT", ""),
		"hardening": os.environ.get("HARDENING_INPUT", ""),
		"boot_spoof": os.environ.get("BOOT_SPOOF_INPUT", ""),
		"force_load": os.environ.get("FORCE_LOAD_INPUT", ""),
		"kpm": os.environ.get("KPM_INPUT", ""),
		"stock_name": os.environ.get("STOCK_NAME_INPUT", ""),
		"test": os.environ.get("TEST_INPUT", ""),
	}
	status = lambda v: {"true": "Enabled", "false": "Disabled"}.get(v, "Unknown")

	warning = (
		"> [!Warning]\n> This is a test release for pipeline debugging - please do not download or install.\n\n"
		if inputs["test"] == "yes"
		else ""
	)

	toc_entries = []
	sections = []
	for kv in versions:
		builds_for_version = [b for b in all_builds if b.get("KERNEL_VERSION") == kv]
		failed_for_version = [f for f in failed if f["line"] == kv]
		label, section = build_kernel_section(
			kv, builds_for_version, repo, tag, existing_zips, inputs, failed_for_version, run_url
		)
		toc_entries.append(f"- [{label}](#{slugify(label)})")
		sections.append(section)

	table_block, has_compat, has_finasu, has_sukisu = variant_table(all_builds, inputs)
	finasu_note = (
		"**FinaSU builds** need the [FinaSU manager](https://github.com/LyraVoid/FinaSU/releases), "
		"have no KPM, and use FinaSU's own NoMount instead of the built-in one.\n\n"
		if has_finasu
		else ""
	)
	if has_sukisu:
		kpm_clause = (
			"and have KPM (the image is patched with KernelPatch)"
			if inputs["kpm"] == "true"
			else "KPM module loading is off in these builds (rebuild with the KPM option to patch it in)"
		)
		finasu_note += (
			f"**SukiSU Nova builds** need the official [SukiSU Nova manager]({SUKISU_NOVA_WEB}/releases) "
			f"(the kernel rejects other builds of it); {kpm_clause}.\n\n"
		)
	if has_compat:
		pick_advice = "**Not sure? Use a `Compat` variant first**: it fixes most boot issues."
		bootloop_advice = "Flash a **Compat** variant first."
	else:
		pick_advice = "**Pick the variant for the root manager you use**: each one needs its own manager app."
		bootloop_advice = "Flash your stock `boot.img` back from recovery or fastboot."

	toc_block = "\n".join(toc_entries)
	sections_block = "\n\n---\n\n".join(sections)

	roots = {variant_traits(b, inputs)["root"] for b in all_builds}
	has_susfs = any(b.get("KSU_SUSFS") == "true" for b in all_builds)
	lto_setting = lto_setting_text(all_builds, inputs)
	# Only named when on, so other releases' notes don't change
	boot_spoof = (
		f"- Boot state spoof: Enabled (the kernel command line reports a locked bootloader; see the [README](https://github.com/{repo}#boot-state-spoof))\n"
		if inputs["boot_spoof"] == "true"
		else ""
	)

	force_load = (
		"- Vendor modules whose symbol versions don't match: loaded anyway (`FORCE_LOAD`)\n"
		if inputs["force_load"] == "true"
		else ""
	)

	notes = [f"- **Bootloop?** {bootloop_advice}"]
	if has_susfs:
		susfs_tools = "[ReSuSFS](https://github.com/ahmed-alnassif/ReSuSFS)"
		own = [name for name, present in (("FinaSU", has_finasu), ("SukiSU Nova", has_sukisu)) if present]
		if own:
			susfs_tools += f" or the manager's own SuSFS page ({' and '.join(own)} builds), but not both"
		notes.append(f"- **SuSFS settings:** manage them with {susfs_tools}.")
	notes.append(f"- **Found a bug?** Check existing [Issues](https://github.com/{repo}/issues), then open one with logs.")
	notes_block = "\n".join(f"> {n}" for n in notes)

	changelog_sources = [
		("FinaSU", "FinaSU" in roots, "FinaSU_changelog.txt", "https://github.com/LyraVoid/FinaSU/commits/dev"),
		("BakaSU", "BakaSU" in roots, "BakaSU_changelog.txt", "https://github.com/Baka-SU/BakaSU/commits/main"),
		("SukiSU Nova", "SukiSU Nova" in roots, "SukiSU-Nova_changelog.txt", f"{SUKISU_NOVA_WEB}/commits/branch/builtin"),
		("KernelSU", "KernelSU" in roots, "ksu_changelog.txt", "https://github.com/tiann/KernelSU/commits/main"),
		# FinaSU loads its own NoMount; the other roots carry the built-in one
		("NoMount", inputs["nm"] == "true" and bool(roots & {"BakaSU", "SukiSU Nova", "KernelSU"}),
		 "nomount_changelog.txt", "https://github.com/maxsteeel/nomount/commits/master"),
	]
	changelogs = "\n\n---\n".join(
		f"""**{name} changelog (last 5 commits):**

{read_or_default(f"release-artifacts/{filename}")}

**Full commit history:** [Browse all commits]({url})"""
		for name, included, filename, url in changelog_sources
		if included
	)

	body = f"""{warning}### {release_name}

Based on [GKID Kernels](https://github.com/ahmed-alnassif/GKID-Kernels) by [Ahmed Al-Nassif](https://github.com/ahmed-alnassif). Features, install steps and credits are in the [README](https://github.com/{repo}#readme).

{failed_builds_note(failed, run_url)}**Build settings:**
- LTO: {lto_setting}
- AutoFDO (6.6 and 6.12): {status(inputs['autofdo'])}
- KMI-safe hardening: {status(inputs['hardening'])}
- Kali NetHunter: {status(inputs['nh'])}
- DroidSpaces: {status(inputs['droidspaces'])}
- Built-in NoMount (not in FinaSU builds, which load their own): {status(inputs['nm'])}
- Stock-style kernel name: {status(inputs['stock_name'])}
{boot_spoof}{force_load}
> [!Important]
> These are **GKI** kernels, not custom kernels. Each line below supports **all** devices that shipped with the matching Linux version and Android release (stock or AOSP).

## 🧭 Which variant should I flash?

{table_block}

{finasu_note}{pick_advice} Install steps and troubleshooting are in the [README](https://github.com/{repo}#installing).

## Contents
{toc_block}

---

{sections_block}

---

> [!Note]
{notes_block}

## What's inside

- **Performance:** MGLRU (5.15 and later), schedutil and ondemand governors, mq-deadline, optimized arm64 memory routines, NTSync for Winlator and GameHub
- **Storage:** F2FS GC and fsync tuning, longer ext4 commit age
- **Battery:** 500 ms cap on userspace wakelocks, 1 s freezer timeout, fewer alarm wakeups
- **Networking:** BBRv3 (default) and Westwood+, FQ-CoDel, IP sets, IPv4/IPv6 NAT, IPsec
- **Security and hiding:** SuSFS, Baseband Guard, `/proc/config.gz` hiding, zero-width path fix

> [!Tip]
> Switch TCP congestion control until the next reboot:
> ```sh
> su -c "sysctl -w net.ipv4.tcp_congestion_control=westwood"   # Westwood+
> su -c "sysctl -w net.ipv4.tcp_congestion_control=bbr3"       # BBRv3, the default
> su -c "sysctl -w net.ipv4.tcp_congestion_control=bbr"        # stock BBR (v1)
> ```
> To make it permanent, put the command in a script in `/data/adb/service.d/`.

---

{changelogs}

---
> [!Tip]
> **Checksums:**
> SHA256 checksums for all files in this release are available in [`checksums.txt`](https://github.com/{repo}/releases/download/{tag}/checksums.txt), attached below.
> To check a zip was built by this repository's workflow, run `gh attestation verify <zip> --repo {repo}`.
"""
	return body, versions, shared_env, failed


def export_github_env(shared_env, incomplete):
	"""Expose the release's tag, name and state to the workflow's release step."""
	github_env = os.environ.get("GITHUB_ENV")
	if not github_env:
		return

	with open(github_env, "a") as f:
		f.write(f"RELEASE={shared_env['RELEASE']}\n")
		f.write(f"RELEASE_NAME={shared_env['RELEASE_NAME']}\n")
		f.write(f"INCOMPLETE={'true' if incomplete else 'false'}\n")


def main():
	body, versions, shared_env, failed = build_release_body()
	with open("release_body.md", "w") as f:
		f.write(body)
	incomplete = is_incomplete(failed)
	export_github_env(shared_env, incomplete)
	if incomplete:
		missing = ", ".join(f"{f['line']} {f['variant']}" for f in failed if not f["in_release"])
		print(f"::warning::Published as a pre-release, since these kernels are missing: {missing}")
	print(f"[+] release_body.md written for lines: {', '.join(versions)}")


if __name__ == "__main__":
	main()

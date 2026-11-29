#!/usr/bin/env python3
"""Print the ccache archive names of every variant the NovaGKI Builder builds.

The builder keeps one compiler cache per build matrix entry on the
ci-ccache-store release, as ccache-<matrix name, + as _>.tar.zst split into
.part.NNN files plus a .manifest (.github/actions/ccache-save). This runs
py/generate-matrix.py with the settings build.yml's prepare step gives it,
for every GKI line, and prints one ccache-<key>.tar.zst per line. The
"Clean up pre-releases and old caches" workflow deletes the archives of
anything else: variants the builder no longer builds.
"""

import json
import os
import subprocess
import sys

import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
	with open(os.path.join(ROOT, ".github", "workflows", "build.yml"), encoding="utf-8") as f:
		workflow = yaml.safe_load(f)
	step = next(s for s in workflow["jobs"]["prepare"]["steps"] if s.get("id") == "set-matrix")

	env = dict(os.environ)
	env.update({key: str(value) for key, value in step.get("env", {}).items()})
	env["KERNEL_VERSION"] = "All"  # build.yml takes it from the run's input

	out = subprocess.run(
		[sys.executable, os.path.join(ROOT, "py", "generate-matrix.py")],
		env=env, capture_output=True, text=True, check=True,
	).stdout
	line = next(l for l in out.splitlines() if l.startswith("matrix="))
	names = [entry["name"] for entry in json.loads(line[len("matrix="):])["include"]]
	if not names:
		raise SystemExit("The build matrix is empty")
	for name in names:
		print(f"ccache-{name.replace('+', '_')}.tar.zst")
	return 0


if __name__ == "__main__":
	sys.exit(main())

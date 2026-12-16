#!/usr/bin/env python3
"""Check every shell script: bash -n for syntax, then ShellCheck for errors.

ShellCheck runs at error severity only (no warnings or style notes), so it
catches real bugs such as an unquoted array that re-splits its elements. In
GitHub Actions it must be installed (the Validate workflow makes sure); run
locally without it, only the syntax check runs.
"""

import concurrent.futures
import os
import pathlib
import shutil
import subprocess
import sys

EXCLUDE_DIRS = {".git"}
# Not checked with ShellCheck: third-party code kept as it ships
SHELLCHECK_EXCLUDE = {
    # AnyKernel3's core (osm0sis), "DO NOT CHANGE"
    "ak3/tools/ak3-core.sh",
}


def find_shell_files(root="."):
    for path in pathlib.Path(root).rglob("*.sh"):
        if any(part in EXCLUDE_DIRS for part in path.parts):
            continue
        yield path


def check_file(path, shellcheck):
    result = subprocess.run(
        ["bash", "-n", str(path)],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        return path, "Syntax error", result.stderr.strip()
    if shellcheck and path.as_posix() not in SHELLCHECK_EXCLUDE:
        result = subprocess.run(
            [shellcheck, "--severity=error", str(path)],
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            return path, "ShellCheck error", (result.stdout + result.stderr).strip()
    return path, None, None


def main():
    files = sorted(find_shell_files())
    if not files:
        print("No shell scripts found.")
        return 0

    shellcheck = shutil.which("shellcheck")
    if not shellcheck:
        if os.environ.get("GITHUB_ACTIONS") == "true":
            print("shellcheck isn't installed")
            return 1
        print("shellcheck isn't installed: only checking syntax")

    status = 0
    with concurrent.futures.ThreadPoolExecutor() as executor:
        results = executor.map(lambda f: check_file(f, shellcheck), files)
        for path, kind, error in results:
            if error:
                print(f"{kind} in: {path}")
                print(f"  {error}")
                status = 1

    checks = "bash -n and ShellCheck (errors)" if shellcheck else "bash -n"
    print(f"Checked {len(files)} shell script(s) with {checks}.")
    return status


if __name__ == "__main__":
    sys.exit(main())

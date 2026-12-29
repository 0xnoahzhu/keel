#!/usr/bin/env python3
"""Checks that the working tree is ready for a Keel release commit, without committing or changing any file.

    python3 -I scripts/release-commit.py <version>

A release commit has subject `chore(release): <version>` and holds only `CHANGELOG.md` and
(from 0.0.2 on) `Info.plist` plus the tests that name the version. Prints the one command to run.
"""

from __future__ import annotations

import datetime
import os
import plistlib
import re
import shlex
import subprocess
import sys

VERSION = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")
CHANGELOG = "CHANGELOG.md"
INFO_PLIST = "Sources/KeelApp/Resources/Info.plist"
ALLOWED_FILES = frozenset({
    CHANGELOG,
    INFO_PLIST,
    "Tests/KeelCoreTests/BundlePackagingCheckTests.swift",
    "Tests/KeelCoreTests/AboutAndUpdateA192Tests.swift",
})


def stop(why: str) -> None:
    sys.exit(why)


def changelog_problem(text: str, version: str) -> str:
    """Why CHANGELOG.md does not hold a valid section for `version`, or empty string."""
    lines = [line.rstrip() for line in text.replace("\r\n", "\n").replace("\r", "\n").split("\n")]
    heading_re = re.compile(rf"^## {re.escape(version)} - (\d{{4}}-\d{{2}}-\d{{2}})$")
    matches = []
    for index, line in enumerate(lines):
        found = heading_re.fullmatch(line)
        if not found:
            continue
        try:
            datetime.date.fromisoformat(found.group(1))
        except ValueError:
            continue
        matches.append(index)
    if not matches:
        return f'CHANGELOG.md has no section "## {version} - YYYY-MM-DD"'
    if len(matches) > 1:
        return f"CHANGELOG.md has more than one section for {version}"
    items = []
    for line in lines[matches[0] + 1:]:
        if re.match(r"^#{1,2}(?:\s|$)", line):
            break
        if line.startswith(("- ", "* ")) and line[2:].strip():
            items.append(line[2:].strip())
    if not items:
        return f"CHANGELOG.md section for {version} has no entries"
    return ""


def git_root() -> str:
    done = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    if done.returncode != 0 or not done.stdout.strip():
        stop(f"Not inside a git repository: {done.stderr.strip()}")
    return done.stdout.strip()


def inspect_tree(root: str) -> tuple[list[str], list[str]]:
    done = subprocess.run(
        ["git", "-C", root, "status", "--porcelain=v1", "-z", "-uall"],
        capture_output=True,
        text=True,
    )
    if done.returncode != 0:
        stop(f"Could not read git status: {done.stderr.strip()}")
    changed: list[str] = []
    untracked: list[str] = []
    bad: list[str] = []
    tokens = done.stdout.split("\0")
    i = 0
    while i < len(tokens):
        entry = tokens[i]
        i += 1
        if not entry:
            continue
        if len(entry) < 4 or entry[2] != " ":
            stop(f"Unexpected git status line: {entry!r}")
        xy = entry[:2]
        path = entry[3:]
        orig = None
        if xy[0] in ("R", "C"):
            if i < len(tokens):
                orig = tokens[i]
                i += 1
        if xy == "??":
            if path not in ALLOWED_FILES:
                bad.append(path)
            else:
                untracked.append(path)
                changed.append(path)
        elif orig is not None:
            bad.append(f"{orig} -> {path}")
        elif "D" in xy or "U" in xy or xy in ("AA", "DD"):
            bad.append(f"{path} ({xy.strip()})")
        elif path not in ALLOWED_FILES:
            bad.append(path)
        else:
            changed.append(path)
    if bad:
        stop(f"Working tree has changes outside the release files: {', '.join(sorted(bad))}")
    return sorted(set(changed)), sorted(set(untracked))


def check_info_plist(root: str, version: str) -> None:
    plist_path = os.path.join(root, INFO_PLIST)
    if not os.path.isfile(plist_path):
        stop(f"{INFO_PLIST} is missing")
    try:
        with open(plist_path, "rb") as handle:
            plist = plistlib.load(handle)
    except Exception as exc:
        stop(f"Could not read {INFO_PLIST}: {exc}")
    own = plist.get("CFBundleShortVersionString")
    if own != version:
        stop(f"Info.plist says {own if own is not None else 'nothing'}, not {version}")


def check_changelog(root: str, version: str) -> None:
    changelog_path = os.path.join(root, CHANGELOG)
    if not os.path.isfile(changelog_path):
        stop("CHANGELOG.md is missing")
    try:
        with open(changelog_path, "r", encoding="utf-8") as handle:
            text = handle.read()
    except (OSError, UnicodeDecodeError) as exc:
        stop(f"Could not read CHANGELOG.md: {exc}")
    problem = changelog_problem(text, version)
    if problem:
        stop(problem)


def main(arguments: list[str]) -> None:
    if len(arguments) != 1:
        sys.exit(__doc__)
    version = arguments[0]
    if not VERSION.fullmatch(version):
        stop(f'"{version}" is no version: three numbers, as in 0.0.2')
    root = git_root()
    changed, untracked = inspect_tree(root)
    check_info_plist(root, version)
    check_changelog(root, version)
    subject = f"chore(release): {version}"
    if not changed:
        print(f'git commit --allow-empty -m "{subject}"')
    elif untracked:
        add_args = " ".join(shlex.quote(path) for path in changed)
        print(f'git add {add_args} && git commit -m "{subject}"')
    else:
        file_args = " ".join(shlex.quote(path) for path in changed)
        print(f'git commit -m "{subject}" -- {file_args}')


if __name__ == "__main__":
    main(sys.argv[1:])

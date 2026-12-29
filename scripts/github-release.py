#!/usr/bin/env python3
"""The part of a release that talks to GitHub, through `gh` (`.github/workflows/release.yml`).

    github-release.py check <version> [--publish]                  may this version be made now, and is its draft ready
    github-release.py check-commit <version> <commit> [--publish]  is this commit a release commit with a CHANGELOG.md section
    github-release.py upload <version> <file> [<file> ...]         puts both release files into the draft and compares GitHub's digest with each
    github-release.py publish <version> <commit>                   the last step: makes the tag on this commit and the release public

A release is a draft until the last step, so a run that fails leaves nothing public and the same version can be made again.
`upload` and `publish` change only a draft: what is out is never touched.
"""

import datetime
import hashlib
import json
import os
import re
import subprocess
import sys
import time

REPOSITORY = os.environ.get("GITHUB_REPOSITORY", "0xnoahzhu/keel")
VERSION = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")
# The two headings that Keel looks for in the text of a release (ReleaseNotesParser). The second one is "Chinese" in Chinese.
HEADINGS = ("## English", "## \u4e2d\u6587")
MOST_ITEMS, LONGEST_ITEM = 5, 80


def stop(why: str) -> None:
    sys.exit(f"::error::{why}" if os.environ.get("GITHUB_ACTIONS") else why)


def warn(why: str) -> None:
    print(f"::warning::{why}" if os.environ.get("GITHUB_ACTIONS") else f"Warning: {why}")


def expected_assets(version: str) -> set:
    return {f"Keel-{version}.zip", f"Keel-{version}.dmg"}


def gh(*arguments: str) -> str:
    done = subprocess.run(["gh", *arguments], capture_output=True, text=True)
    if done.returncode != 0:
        stop(f"gh {arguments[0]} {arguments[1]}: {done.stderr.strip()}")
    return done.stdout


def releases() -> list:
    pages = json.loads(gh("api", "--paginate", "--slurp", f"repos/{REPOSITORY}/releases?per_page=100"))
    return [release for page in pages for release in page]


def numbers(version: str) -> tuple:
    return tuple(int(part) for part in version.split("."))


def draft_of(version: str, found: list) -> dict:
    drafts = [r for r in found if r["draft"] and r["tag_name"] == f"v{version}"]
    if len(drafts) > 1:
        stop(f"There are {len(drafts)} drafts of v{version}: delete all but one")
    return drafts[0] if drafts else {}


def notes_problem(body: str) -> str:
    """Why Keel could not show this text, or nothing."""
    lines = [line.rstrip() for line in body.replace("\r\n", "\n").split("\n")]
    for heading in HEADINGS:
        if heading not in lines:
            return f'the heading "{heading}" is missing'
        items = []
        for line in lines[lines.index(heading) + 1:]:
            if line.startswith("#"):
                break
            if line.startswith(("- ", "* ")):
                items.append(line[2:].strip())
        if not items:
            return f'nothing stands under "{heading}"'
        if len(items) > MOST_ITEMS:
            return f'more than {MOST_ITEMS} lines stand under "{heading}": Keel shows only the first ones'
        if any(len(item) > LONGEST_ITEM for item in items):
            return f'a line under "{heading}" is longer than {LONGEST_ITEM} characters: Keel would cut it'
    return ""


def changelog_problem(text: str, version: str) -> str:
    """Why CHANGELOG.md does not hold a valid section for `version`, or nothing."""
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


def check_commit(version: str, commit: str, publish: bool) -> None:
    if not VERSION.fullmatch(version):
        stop(f'"{version}" is no version: three numbers, as in 0.0.2')
    if not commit or commit.startswith("-"):
        stop(f'"{commit}" is not a valid commit')
    verified = subprocess.run(
        ["git", "rev-parse", "--verify", "--quiet", f"{commit}^{{commit}}"],
        capture_output=True,
        text=True,
    )
    if verified.returncode != 0 or not verified.stdout.strip():
        stop(f'Commit "{commit}" was not found in this repository')
    resolved = verified.stdout.strip()
    short = resolved[:12]

    shown = subprocess.run(["git", "show", "-s", "--format=%s", resolved], capture_output=True, text=True)
    if shown.returncode != 0:
        stop(f"Could not read commit {short}: {shown.stderr.strip()}")
    subject = shown.stdout.rstrip("\r\n")

    blob = subprocess.run(["git", "cat-file", "blob", f"{resolved}:CHANGELOG.md"], capture_output=True)
    if blob.returncode != 0:
        cl_problem = f"CHANGELOG.md is missing at commit {short}"
    else:
        try:
            changelog_text = blob.stdout.decode("utf-8")
        except UnicodeDecodeError:
            cl_problem = f"CHANGELOG.md at commit {short} is not valid UTF-8"
        else:
            cl_problem = changelog_problem(changelog_text, version)

    expected = f"chore(release): {version}"
    problems = []
    if subject != expected:
        problems.append(f'commit {short} has subject "{subject}" instead of "{expected}"')
    if cl_problem:
        problems.append(cl_problem)
    if problems:
        detail = "; ".join(problems)
        if publish:
            stop(f"Not a release commit for {version}: {detail}")
        warn(f"Not a release commit for {version}: {detail}; trial run only, cannot be published")
        return
    print(f"Commit {short} is the release commit for {version}")


def check(version: str, publish: bool) -> None:
    if not VERSION.fullmatch(version):
        stop(f'"{version}" is no version: three numbers, as in 0.0.2')
    found = releases()
    out = [r["tag_name"].lstrip("v") for r in found if not r["draft"]]
    if version in out:
        if publish:
            stop(f"{version} is out already: a version that people have is never replaced")
        warn(f"{version} is out already: trial run only, cannot be published")
        return
    newest = max((v for v in out if VERSION.fullmatch(v)), key=numbers, default=None)
    if newest and numbers(version) < numbers(newest):
        stop(f"{version} is older than {newest}, which is out")
    tags = json.loads(gh("api", f"repos/{REPOSITORY}/git/matching-refs/tags/v{version}"))
    if any(tag["ref"] == f"refs/tags/v{version}" for tag in tags):
        stop(f"The tag v{version} is there already, without a release: look where it comes from and delete it first")
    draft = draft_of(version, found)
    problem = notes_problem(draft.get("body") or "") if draft else f"there is no draft of v{version}"
    if problem and publish:
        stop(f"Not ready to publish: {problem}")
    print(f"{version} can be made" + (f"; before it is published: {problem}" if problem else "; its draft and its text are ready"))


def sha256_file(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as data:
        for chunk in iter(lambda: data.read(1 << 20), b""):
            digest.update(chunk)
    return "sha256:" + digest.hexdigest()


def upload(version: str, files: list) -> None:
    expected = expected_assets(version)
    names = [os.path.basename(path) for path in files]
    if len(names) != len(expected) or set(names) != expected:
        stop(f"Expected exactly {', '.join(sorted(expected))}; got {', '.join(names) or 'nothing'}")
    for path in files:
        if not os.path.isfile(path):
            stop(f"File does not exist: {path}")
    found = releases()
    if any(not r["draft"] and r["tag_name"] == f"v{version}" for r in found):
        print(f"{version} is out already: the files are not kept, this was a trial")
        return
    if not draft_of(version, found):
        print(f"There is no draft of v{version}: the files are not kept, this was a trial")
        return
    gh("release", "upload", f"v{version}", *files, "--clobber", "--repo", REPOSITORY)
    local = {os.path.basename(path): (sha256_file(path), os.path.getsize(path)) for path in files}
    # Keel installs nothing without the digest that GitHub names; check both files.
    for _ in range(10):
        assets = draft_of(version, releases()).get("assets", [])
        others = [a["name"] for a in assets if a["name"] not in expected]
        if others:
            stop(f"The draft holds other files too: {', '.join(others)}")
        by_name = {a["name"]: a for a in assets}
        if set(by_name) == expected and all(a.get("state") == "uploaded" and a.get("digest") for a in by_name.values()):
            for name in sorted(expected):
                asset = by_name[name]
                own_digest, own_size = local[name]
                if asset["digest"] != own_digest or asset["size"] != own_size:
                    stop(f"GitHub has another {name} than the one that was sent: {asset['digest']} instead of {own_digest}")
            for name in sorted(expected):
                print(f"{name} is in the draft, {local[name][0]}")
            return
        time.sleep(3)
    stop("GitHub names no digest for all files")


def publish(version: str, commit: str) -> None:
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        stop("The commit is not named in full")
    check(version, publish=True)
    draft = draft_of(version, releases())
    assets = draft.get("assets", [])
    expected = sorted(expected_assets(version))
    if sorted(a["name"] for a in assets) != expected:
        stop(f"The draft does not hold exactly {', '.join(expected)}")
    if any(a.get("state") != "uploaded" or not a.get("digest") for a in assets):
        stop("Not every file in the draft is uploaded with a digest")
    gh("api", "--method", "PATCH", f"repos/{REPOSITORY}/releases/{draft['id']}", "-F", "draft=false", "-F", "prerelease=false",
       "-f", "make_latest=true", "-f", f"tag_name=v{version}", "-f", f"target_commitish={commit}")
    # What Keel will ask.
    for _ in range(10):
        latest = json.loads(gh("api", f"repos/{REPOSITORY}/releases/latest"))
        if latest["tag_name"] == f"v{version}":
            print(f"{version} is out: {latest['html_url']}")
            return
        time.sleep(3)
    stop(f"v{version} is published, but GitHub does not name it as the latest release")


def main(arguments: list) -> None:
    if len(arguments) >= 2 and arguments[0] == "check" and arguments[2:] in ([], ["--publish"]):
        check(arguments[1], publish=len(arguments) == 3)
    elif len(arguments) >= 3 and arguments[0] == "check-commit" and arguments[3:] in ([], ["--publish"]):
        check_commit(arguments[1], arguments[2], publish=len(arguments) == 4)
    elif len(arguments) >= 3 and arguments[0] == "upload":
        upload(arguments[1], arguments[2:])
    elif len(arguments) == 3 and arguments[0] == "publish":
        publish(arguments[1], arguments[2])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])

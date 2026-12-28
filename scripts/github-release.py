#!/usr/bin/env python3
"""The part of a release that talks to GitHub, through `gh` (`.github/workflows/release.yml`).

    github-release.py check <version> [--publish]   may this version be made now, and is its draft ready
    github-release.py upload <version> <zip>        puts the file into the draft and compares GitHub's digest with the file
    github-release.py publish <version> <commit>    the last step: makes the tag on this commit and the release public

A release is a draft until the last step, so a run that fails leaves nothing public and the same version can be made again.
`upload` and `publish` change only a draft: what is out is never touched.
"""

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


def check(version: str, publish: bool) -> None:
    if not VERSION.fullmatch(version):
        stop(f'"{version}" is no version: three numbers, as in 0.0.2')
    found = releases()
    out = [r["tag_name"].lstrip("v") for r in found if not r["draft"]]
    if version in out:
        stop(f"{version} is out already: a version that people have is never replaced")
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


def upload(version: str, file: str) -> None:
    name = os.path.basename(file)
    if name != f"Keel-{version}.zip":
        stop(f"{name} is not Keel-{version}.zip")
    if not draft_of(version, releases()):
        print(f"There is no draft of v{version}: the file is not kept, this was a trial")
        return
    gh("release", "upload", f"v{version}", file, "--clobber", "--repo", REPOSITORY)
    with open(file, "rb") as data:
        own = "sha256:" + hashlib.sha256(data.read()).hexdigest()
    # Keel installs nothing without the digest that GitHub names.
    for _ in range(10):
        assets = draft_of(version, releases()).get("assets", [])
        others = [a["name"] for a in assets if a["name"] != name]
        if others:
            stop(f"The draft holds other files too: {', '.join(others)}")
        if assets and assets[0]["state"] == "uploaded" and assets[0].get("digest"):
            if assets[0]["digest"] != own or assets[0]["size"] != os.path.getsize(file):
                stop(f"GitHub has another file than the one that was sent: {assets[0]['digest']} instead of {own}")
            print(f"{name} is in the draft, {own}")
            return
        time.sleep(3)
    stop("GitHub names no digest for the file")


def publish(version: str, commit: str) -> None:
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        stop("The commit is not named in full")
    check(version, publish=True)
    draft = draft_of(version, releases())
    if [a["name"] for a in draft["assets"]] != [f"Keel-{version}.zip"]:
        stop("The draft does not hold exactly the file of this version")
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
    elif len(arguments) == 3 and arguments[0] == "upload":
        upload(arguments[1], arguments[2])
    elif len(arguments) == 3 and arguments[0] == "publish":
        publish(arguments[1], arguments[2])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])

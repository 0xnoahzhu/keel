#!/usr/bin/env python3
"""Unit tests for release commit checks in `github-release.py` and `release-commit.py`.

Run with:
    python3 -I scripts/test_github_release.py

Uses temporary git repositories only, no network, and asserts that `gh` is never invoked.
"""

from __future__ import annotations

import os
import plistlib
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest

SCRIPTS_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(SCRIPTS_DIR)
GITHUB_RELEASE = os.path.join(SCRIPTS_DIR, "github-release.py")
RELEASE_COMMIT = os.path.join(SCRIPTS_DIR, "release-commit.py")

CHANGELOG_001 = (
    "# Changelog\n\n"
    "What changed in each released version of Keel, newest first.\n"
    "Release notes in English and Simplified Chinese stay on GitHub.\n\n"
    "## 0.0.1 - 2026-12-29\n\n"
    "- First version.\n"
)

CHANGELOG_002 = (
    "# Changelog\n\n"
    "What changed in each released version of Keel, newest first.\n"
    "Release notes in English and Simplified Chinese stay on GitHub.\n\n"
    "## 0.0.2 - 2026-12-30\n\n"
    "- Second version.\n\n"
    "## 0.0.1 - 2026-12-29\n\n"
    "- First version.\n"
)


class ReleaseScriptsTestCase(unittest.TestCase):
    git_dir: str | None = None

    @classmethod
    def setUpClass(cls) -> None:
        # Resolve the real `git` once so repeated test calls do not pay macOS shim overhead.
        xcrun = shutil.which("xcrun")
        if xcrun:
            found = subprocess.run([xcrun, "--find", "git"], capture_output=True, text=True)
            if found.returncode == 0 and found.stdout.strip():
                cls.git_dir = os.path.dirname(found.stdout.strip())

    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory(prefix="keel-release-test-")
        self.addCleanup(self._tmp.cleanup)
        self.root = self._tmp.name
        self.repo = os.path.join(self.root, "repo")
        self.home = os.path.join(self.root, "home")
        self.bin_dir = os.path.join(self.root, "bin")
        self.gh_called_marker = os.path.join(self.root, "gh-was-called")
        os.makedirs(self.repo)
        os.makedirs(self.home)
        os.makedirs(self.bin_dir)

        # Put a failing `gh` stub ahead of PATH to prove `gh` is never called.
        poison_gh = os.path.join(self.bin_dir, "gh")
        with open(poison_gh, "w", encoding="utf-8") as handle:
            handle.write(
                "#!/bin/sh\n"
                f'echo "$@" >> {shlex.quote(self.gh_called_marker)}\n'
                "echo 'gh must not be called in offline tests' >&2\n"
                "exit 99\n"
            )
        os.chmod(poison_gh, os.stat(poison_gh).st_mode | stat.S_IXUSR)

        path_parts = [self.bin_dir]
        if self.git_dir:
            path_parts.append(self.git_dir)
        path_parts.append(os.environ.get("PATH", "/usr/bin:/bin"))
        self.env = {
            "PATH": os.pathsep.join(path_parts),
            "HOME": self.home,
            "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_AUTHOR_NAME": "Keel Test",
            "GIT_AUTHOR_EMAIL": "test@example.invalid",
            "GIT_COMMITTER_NAME": "Keel Test",
            "GIT_COMMITTER_EMAIL": "test@example.invalid",
        }
        self.git("init")

    def git(self, *args: str) -> str:
        done = subprocess.run(
            ["git", *args],
            cwd=self.repo,
            env=self.env,
            capture_output=True,
            text=True,
            check=True,
        )
        return done.stdout.strip()

    def write(self, rel_path: str, text: str) -> None:
        full = os.path.join(self.repo, rel_path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as handle:
            handle.write(text)

    def write_plist(self, version: str) -> None:
        full = os.path.join(self.repo, "Sources/KeelApp/Resources/Info.plist")
        os.makedirs(os.path.dirname(full), exist_ok=True)
        data = plistlib.dumps({"CFBundleShortVersionString": version, "CFBundleVersion": "1"})
        with open(full, "wb") as handle:
            handle.write(data)

    def commit_all(self, subject: str) -> str:
        self.git("add", "-A")
        self.git("commit", "--allow-empty", "-m", subject)
        return self.git("rev-parse", "HEAD")

    def run_script(
        self,
        script: str,
        *args: str,
        github_actions: bool = False,
    ) -> subprocess.CompletedProcess:
        env = dict(self.env)
        if github_actions:
            env["GITHUB_ACTIONS"] = "true"
        done = subprocess.run(
            [sys.executable, "-I", script, *args],
            cwd=self.repo,
            env=env,
            capture_output=True,
            text=True,
        )
        self.assertFalse(
            os.path.exists(self.gh_called_marker),
            f"gh must not be called, got: {script} {args}",
        )
        return done

    def run_printed_command(self, command: str) -> None:
        # Execute the printed git command(s) separated by `&&` without shell network/config leaks.
        for segment in command.split(" && "):
            parts = shlex.split(segment)
            self.assertEqual(parts[0], "git")
            self.git(*parts[1:])

    # MARK: - github-release.py check-commit

    def test_check_commit_right_subject_and_section(self) -> None:
        self.write("CHANGELOG.md", CHANGELOG_001)
        sha = self.commit_all("chore(release): 0.0.1")

        strict = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", sha, "--publish")
        self.assertEqual(strict.returncode, 0, strict.stderr)
        self.assertIn("is the release commit for 0.0.1", strict.stdout)
        self.assertNotIn("Warning:", strict.stdout)

        trial = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", sha)
        self.assertEqual(trial.returncode, 0, trial.stderr)
        self.assertNotIn("Warning:", trial.stdout)

    def test_check_commit_multiple_versions_newest_first(self) -> None:
        self.write("CHANGELOG.md", CHANGELOG_002)
        sha = self.commit_all("chore(release): 0.0.2")

        strict = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.2", sha, "--publish")
        self.assertEqual(strict.returncode, 0, strict.stderr)

    def test_check_commit_wrong_subject_refused_on_publish(self) -> None:
        self.write("CHANGELOG.md", CHANGELOG_001)
        sha = self.commit_all("fix: adjust release packaging")

        strict = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", sha, "--publish")
        self.assertNotEqual(strict.returncode, 0)
        self.assertIn("chore(release): 0.0.1", strict.stderr)
        self.assertIn("fix: adjust release packaging", strict.stderr)
        self.assertEqual(len(strict.stderr.strip().splitlines()), 1)

        ci = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", sha, "--publish", github_actions=True)
        self.assertNotEqual(ci.returncode, 0)
        self.assertTrue(ci.stderr.startswith("::error::"), ci.stderr)

    def test_check_commit_subject_of_another_version_refused_on_publish(self) -> None:
        self.write("CHANGELOG.md", CHANGELOG_002)
        sha = self.commit_all("chore(release): 0.0.2")

        strict = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", sha, "--publish")
        self.assertNotEqual(strict.returncode, 0)
        self.assertIn("chore(release): 0.0.2", strict.stderr)
        self.assertIn("chore(release): 0.0.1", strict.stderr)

    def test_check_commit_section_missing_refused_on_publish(self) -> None:
        self.write("CHANGELOG.md", CHANGELOG_001)
        sha = self.commit_all("chore(release): 0.0.2")

        strict = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.2", sha, "--publish")
        self.assertNotEqual(strict.returncode, 0)
        self.assertIn("CHANGELOG.md", strict.stderr)
        self.assertIn("0.0.2", strict.stderr)

    def test_check_commit_changelog_edge_cases_refused(self) -> None:
        # Missing CHANGELOG.md altogether
        self.write("README.md", "# Keel\n")
        no_file = self.commit_all("chore(release): 0.0.1")
        res = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", no_file, "--publish")
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("CHANGELOG.md is missing", res.stderr)

        # Prefix collision: 0.0.10 must not match 0.0.1
        self.write("CHANGELOG.md", "# Changelog\n\n## 0.0.10 - 2026-12-29\n\n- Tenth.\n")
        prefix = self.commit_all("chore(release): 0.0.1")
        res = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", prefix, "--publish")
        self.assertNotEqual(res.returncode, 0)

        # Empty section (heading without any bullet entry)
        self.write("CHANGELOG.md", "# Changelog\n\n## 0.0.1 - 2026-12-29\n\n")
        empty = self.commit_all("chore(release): 0.0.1")
        res = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", empty, "--publish")
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("no entries", res.stderr)

        # Invalid calendar date
        self.write("CHANGELOG.md", "# Changelog\n\n## 0.0.1 - 2026-02-30\n\n- Bad date.\n")
        bad_date = self.commit_all("chore(release): 0.0.1")
        res = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", bad_date, "--publish")
        self.assertNotEqual(res.returncode, 0)

        # Duplicate section for the same version
        self.write(
            "CHANGELOG.md",
            "# Changelog\n\n## 0.0.1 - 2026-12-29\n\n- First.\n\n## 0.0.1 - 2026-12-30\n\n- Again.\n",
        )
        dup = self.commit_all("chore(release): 0.0.1")
        res = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", dup, "--publish")
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("more than one section", res.stderr)

    def test_check_commit_reads_changelog_at_commit_not_working_tree(self) -> None:
        self.write("CHANGELOG.md", CHANGELOG_001)
        sha = self.commit_all("chore(release): 0.0.2")
        # Add 0.0.2 only in the uncommitted working tree.
        self.write("CHANGELOG.md", CHANGELOG_002)

        strict = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.2", sha, "--publish")
        self.assertNotEqual(strict.returncode, 0)
        self.assertIn("0.0.2", strict.stderr)

    def test_check_commit_trial_only_warns(self) -> None:
        # Wrong subject + missing section on a regular commit of main
        self.write("CHANGELOG.md", CHANGELOG_001)
        sha = self.commit_all("feat: work in progress")

        trial = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.2", sha)
        self.assertEqual(trial.returncode, 0, trial.stderr)
        self.assertTrue(trial.stdout.startswith("Warning:"), trial.stdout)
        self.assertIn("trial run only", trial.stdout)
        self.assertIn("chore(release): 0.0.2", trial.stdout)
        self.assertIn("CHANGELOG.md", trial.stdout)

        ci_trial = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.2", sha, github_actions=True)
        self.assertEqual(ci_trial.returncode, 0, ci_trial.stderr)
        self.assertTrue(ci_trial.stdout.startswith("::warning::"), ci_trial.stdout)

        # Subject of another version also only warns on trial
        other = self.commit_all("chore(release): 0.0.1")
        trial_other = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.2", other)
        self.assertEqual(trial_other.returncode, 0, trial_other.stderr)
        self.assertIn("Warning:", trial_other.stdout)

    def test_check_commit_invalid_version_or_commit_always_refused(self) -> None:
        self.write("CHANGELOG.md", CHANGELOG_001)
        sha = self.commit_all("chore(release): 0.0.1")

        bad_ver = self.run_script(GITHUB_RELEASE, "check-commit", "0.1", sha)
        self.assertNotEqual(bad_ver.returncode, 0)

        missing_sha = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", "0" * 40)
        self.assertNotEqual(missing_sha.returncode, 0)

    # MARK: - release-commit.py

    def _seed_release_repo(self, version: str = "0.0.1", changelog: str = CHANGELOG_001) -> str:
        self.write_plist(version)
        self.write("CHANGELOG.md", changelog)
        self.write("Tests/KeelCoreTests/BundlePackagingCheckTests.swift", f'// "{version}"\n')
        self.write("Tests/KeelCoreTests/AboutAndUpdateA192Tests.swift", f'// "{version}"\n')
        self.write("README.md", "# Keel\n")
        return self.commit_all("feat: baseline")

    def test_release_commit_clean_tree_passes_and_does_not_commit(self) -> None:
        before_head = self._seed_release_repo("0.0.1", CHANGELOG_001)

        res = self.run_script(RELEASE_COMMIT, "0.0.1")
        self.assertEqual(res.returncode, 0, res.stderr)
        cmd = res.stdout.strip()
        self.assertEqual(cmd, 'git commit --allow-empty -m "chore(release): 0.0.1"')
        self.assertEqual(self.git("rev-parse", "HEAD"), before_head)
        self.assertEqual(self.git("status", "--porcelain"), "")

        # Running the printed command creates a valid release commit.
        self.run_printed_command(cmd)
        new_head = self.git("rev-parse", "HEAD")
        self.assertNotEqual(new_head, before_head)
        verified = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", new_head, "--publish")
        self.assertEqual(verified.returncode, 0, verified.stderr)

    def test_release_commit_allowed_files_pass_and_command_works(self) -> None:
        before_head = self._seed_release_repo("0.0.1", CHANGELOG_001)
        self.write("CHANGELOG.md", CHANGELOG_002)
        self.write_plist("0.0.2")
        self.write("Tests/KeelCoreTests/BundlePackagingCheckTests.swift", '// "0.0.2"\n')
        self.write("Tests/KeelCoreTests/AboutAndUpdateA192Tests.swift", '// "0.0.2"\n')
        status_before = self.git("status", "--porcelain")

        res = self.run_script(RELEASE_COMMIT, "0.0.2")
        self.assertEqual(res.returncode, 0, res.stderr)
        cmd = res.stdout.strip()
        self.assertTrue(cmd.startswith('git commit -m "chore(release): 0.0.2" -- '), cmd)
        self.assertIn("CHANGELOG.md", cmd)
        self.assertIn("Sources/KeelApp/Resources/Info.plist", cmd)
        # Script changed no file and made no commit.
        self.assertEqual(self.git("rev-parse", "HEAD"), before_head)
        self.assertEqual(self.git("status", "--porcelain"), status_before)

        # Executing the printed command makes a clean commit that passes check-commit.
        self.run_printed_command(cmd)
        self.assertEqual(self.git("status", "--porcelain"), "")
        verified = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.2", "HEAD", "--publish")
        self.assertEqual(verified.returncode, 0, verified.stderr)

    def test_release_commit_untracked_changelog_passes_and_command_works(self) -> None:
        self.write_plist("0.0.1")
        self.write("README.md", "# Keel\n")
        before_head = self.commit_all("feat: initial")
        self.write("CHANGELOG.md", CHANGELOG_001)

        res = self.run_script(RELEASE_COMMIT, "0.0.1")
        self.assertEqual(res.returncode, 0, res.stderr)
        cmd = res.stdout.strip()
        self.assertEqual(cmd, 'git add CHANGELOG.md && git commit -m "chore(release): 0.0.1"')
        self.assertEqual(self.git("rev-parse", "HEAD"), before_head)
        self.assertEqual(self.git("status", "--porcelain"), "?? CHANGELOG.md")

        self.run_printed_command(cmd)
        self.assertEqual(self.git("status", "--porcelain"), "")
        verified = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", "HEAD", "--publish")
        self.assertEqual(verified.returncode, 0, verified.stderr)

    def test_release_commit_foreign_changed_file_refused(self) -> None:
        self._seed_release_repo("0.0.1", CHANGELOG_001)

        # Modified tracked foreign file
        self.write("README.md", "# Keel changed\n")
        res = self.run_script(RELEASE_COMMIT, "0.0.1")
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("README.md", res.stderr)

        # Reset README.md, add untracked foreign file
        self.git("checkout", "--", "README.md")
        self.write("scratch.txt", "temp\n")
        res2 = self.run_script(RELEASE_COMMIT, "0.0.1")
        self.assertNotEqual(res2.returncode, 0)
        self.assertIn("scratch.txt", res2.stderr)

        # Remove untracked file, add non-allowed test file
        os.remove(os.path.join(self.repo, "scratch.txt"))
        self.write("Tests/KeelDomainTests/OtherTests.swift", "// foreign test\n")
        res3 = self.run_script(RELEASE_COMMIT, "0.0.1")
        self.assertNotEqual(res3.returncode, 0)
        self.assertIn("Tests/KeelDomainTests/OtherTests.swift", res3.stderr)

        # Remove foreign test file, delete an allowed test file -> refused
        os.remove(os.path.join(self.repo, "Tests/KeelDomainTests/OtherTests.swift"))
        os.remove(os.path.join(self.repo, "Tests/KeelCoreTests/AboutAndUpdateA192Tests.swift"))
        res4 = self.run_script(RELEASE_COMMIT, "0.0.1")
        self.assertNotEqual(res4.returncode, 0)
        self.assertIn("AboutAndUpdateA192Tests.swift", res4.stderr)

    def test_release_commit_wrong_info_plist_version_refused(self) -> None:
        self._seed_release_repo("0.0.1", CHANGELOG_002)

        res = self.run_script(RELEASE_COMMIT, "0.0.2")
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("0.0.1", res.stderr)
        self.assertIn("0.0.2", res.stderr)

    def test_release_commit_missing_changelog_section_refused(self) -> None:
        self._seed_release_repo("0.0.2", CHANGELOG_001)

        res = self.run_script(RELEASE_COMMIT, "0.0.2")
        self.assertNotEqual(res.returncode, 0)
        self.assertIn("CHANGELOG.md", res.stderr)
        self.assertIn("0.0.2", res.stderr)

    def test_repository_root_changelog_has_001_section(self) -> None:
        changelog_path = os.path.join(REPO_ROOT, "CHANGELOG.md")
        self.assertTrue(os.path.isfile(changelog_path), "CHANGELOG.md must exist at repo root")
        with open(changelog_path, "r", encoding="utf-8") as handle:
            content = handle.read()
        self.write_plist("0.0.1")
        self.write("CHANGELOG.md", content)
        sha = self.commit_all("chore(release): 0.0.1")

        verified = self.run_script(GITHUB_RELEASE, "check-commit", "0.0.1", sha, "--publish")
        self.assertEqual(verified.returncode, 0, verified.stderr)


if __name__ == "__main__":
    unittest.main()

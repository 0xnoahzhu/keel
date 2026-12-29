# Releasing a version of Keel

How a version gets from `main` to the people who use it. Written on 2026-12-28 and 29 from what was really done for 0.0.1, which was published twice; the last section says what has not been tried yet.

The release is made by the workflow [`release.yml`](../.github/workflows/release.yml) on a Mac of GitHub. It is started by hand, builds `main`, signs it, has Apple notarize and staple both `Keel.app` (packed as `Keel-<version>.zip` for updates inside Keel) and `Keel-<version>.dmg` (for first installation), tries the update with the real signature before anything is uploaded, and puts both files into a draft release. Only its last step makes anything public.

In the commands below 0.0.2 stands for the new version.

## Who does what

- **The owner's word** is needed to push `main` and to publish.
- **The owner's hand** set the five secrets; nobody else needs their values.
- **An assistant** may do the rest: number, notes, draft, trial run, watching, checking.

## Once: the secrets

They are set (2026-12-27). `gh secret list` shows the names, never the values:

`SIGNING_CERT_P12`, `SIGNING_CERT_PASSWORD`, `NOTARY_KEY_P8`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`

The workflow tries the certificate and the key of the notarization before it builds, so a wrong or expired one is known after about a minute, and the message names the secret. The owner sets it again with `gh secret set <NAME>`. Never put a value into a file of the repository, a commit, an issue or a chat.

## Every time

1. **The number and changelog.** From 0.0.2 on, update `CFBundleShortVersionString` in `Sources/KeelApp/Resources/Info.plist` and the matching assertion in `Tests/KeelCoreTests/BundlePackagingCheckTests.swift` (leave `CFBundleVersion` at `1` in `Info.plist`; the workflow sets the build number to the commit count, and tests using `AppVersion.initial` — `AboutAndUpdateA192Tests`, `AboutPageA192Tests`, `WorkspaceAndLockTests` — keep `0.0.1`). Add a section `## 0.0.2 - YYYY-MM-DD` at the top of [`CHANGELOG.md`](../CHANGELOG.md), in English, listing only new features since the previous version.
2. **The checks.** `zsh docs/dev/check.sh` passes, and the finished app was used by hand (`docs/dev/hand/README.md`). Nothing private is in the commits: the repository is public.
3. **The release commit.** Every version is released from a commit of its own with subject `chore(release): 0.0.2`. It holds only `CHANGELOG.md` and, from 0.0.2 on, `Info.plist` and `BundlePackagingCheckTests.swift`. Run the check script, then run the `git commit` command it prints:

   ```
   python3 -I scripts/release-commit.py 0.0.2
   git commit -m "chore(release): 0.0.2" -- CHANGELOG.md Sources/KeelApp/Resources/Info.plist Tests/KeelCoreTests/BundlePackagingCheckTests.swift
   ```

   With `publish=true`, the workflow stops before building if the commit does not have this subject or `CHANGELOG.md` at that commit has no section for the version. A trial run only warns, so it can run on any commit of `main`.
4. **Push `main`.** The workflow refuses every other branch.
5. **The draft with its notes.** The text lives on GitHub and not in the repository, because it is in two languages. Write a file outside the repository:

   ```
   ## English
   - What is new, one line for each feature

   ## <the Chinese heading>
   - The same in Chinese
   ```

   The two headings are the ones in `HEADINGS` of [`scripts/github-release.py`](../scripts/github-release.py), letter for letter. Keel shows the part in its own language under "New in 0.0.2": at most 5 lines of at most 80 characters. From 0.0.2 on only new features stand there.

   ```
   gh release create v0.0.2 --draft --target main --title "Keel 0.0.2" --notes-file <file>
   python3 scripts/github-release.py check 0.0.2 --publish
   ```

   The second command says whether the draft is ready. Directly after the first it can say that there is no draft: GitHub's list is a few seconds late, ask again.
6. **A trial**, when the workflow, the packing or a secret has changed. It does everything but the last step, including building the disk image and running the real-signature update trial. Without `--publish`, `github-release.py check` lets a version that is already out pass with a warning so a trial run can run on the current version without touching the public release. A trial also keeps a picture of the opened disk image beside the run (`gh run download <id> -n disk-image`): look at it. The first one showed noise in place of the small icon and icons of the wrong size, which no test had seen. When a draft for a new version exists, both files go into it and the next run replaces them.

   ```
   gh workflow run release.yml -f version=0.0.2
   ```
7. **What the workflow packs and tries before upload:**
   - [`scripts/package-release.sh`](../scripts/package-release.sh) signs `KeelPlacer` first and then `Keel.app`, notarizes and staples `Keel.app`, and packs `Keel-<version>.zip` for Keel's own updater.
   - [`scripts/package-dmg.sh`](../scripts/package-dmg.sh) takes the already stapled `Keel.app` without changing it, stages `Keel.app`, a symlink `Applications` to `/Applications`, Keel's volume icon (`.VolumeIcon.icns`), and a Finder `.DS_Store` written by [`scripts/make-ds-store.py`](../scripts/make-ds-store.py) (large icons side by side, no toolbar or sidebar, system light/dark background), compresses it to a read-only `UDZO` image (`Keel-<version>.dmg`), signs, notarizes, staples and Gatekeeper-checks it, and mounts it read-only with `-nobrowse` to verify its contents, code seal, and byte-for-byte identity.
   - **Real-signature update trial:** the workflow copies the signed app, bumps its patch version (e.g. `0.0.2` to `0.0.3`) and build number, signs it the same way (helper first), and packs a temporary zip that is never sent to Apple or GitHub. It then builds only `KeelUpdateTests` and runs `SignedUpdateA222Tests` against both zips using real `CodeProof`, `AppProver`, `PackageArchive`, `UpdateInstaller`, `UpdateHelper`, and the real signed `KeelPlacer` (standing in only for download and app launch so Keel is never started). Any failure stops the run before upload or publish.
8. **Publish.**

   ```
   gh workflow run release.yml -f version=0.0.2 -f publish=true
   gh run list --workflow release.yml --limit 1
   gh run watch <id>
   ```

   For 0.0.1 it took 27 minutes: 11 until GitHub gave a Mac and the first checks were done, 15 for the build, and one for signing, notarization and upload. Adding the disk image and `KeelUpdateTests` trial adds a few minutes before upload. It creates the tag on the release commit that was built.
9. **Look at what everybody sees**, without being signed in:

   ```
   curl -s https://api.github.com/repos/0xnoahzhu/keel/releases/latest
   ```

   The tag is the new one, `draft` and `prerelease` are false, and there are exactly two files, `Keel-0.0.2.dmg` and `Keel-0.0.2.zip`, each with a `digest`: Keel updates from the `.zip` (ignoring the `.dmg` and showing the `.zip` size) and installs nothing without its digest. In the log of the run stand `source=Notarized Developer ID` for the app and `accepted` for the disk image.

## When a run fails

The same number is repaired and released again; no number is skipped.

- **"The job was not acquired by Runner"**, no step has begun: GitHub had no Mac free. Nothing is broken. `gh run rerun <id>`, a few minutes later if need be. On 2026-12-28 two attempts in a row ended like this and the third got one.
- **A step failed:** nothing is public. If the update trial fails, nothing is uploaded either. Repair it, push, and start a new run (`rerun` would build the old commit).
- **A version that is out has to be made again under its number** (only on the owner's word; done once, for 0.0.1 on 2026-12-29). First pass a trial. Make its release commit anew on top of `main` (`release-commit.py` prints `git commit --allow-empty` when the tree is clean) and push `main`. Turn the release back into a draft, which keeps its notes, and delete the old tag first. Then publish: the run replaces the files and sets the new tag on the new release commit. Between deleting the tag and publishing nothing can be downloaded, about half an hour. Whoever has the old copy is not told, because the number is the same.

  ```
  python3 -I scripts/release-commit.py 0.0.1
  git commit --allow-empty -m "chore(release): 0.0.1"
  git push origin main
  gh release edit v0.0.1 --draft
  gh api --method DELETE repos/0xnoahzhu/keel/git/refs/tags/v0.0.1
  python3 scripts/github-release.py check 0.0.1 --publish
  ```

- **"Make it public" failed:** look at the release first. The step also fails when the version is out and GitHub does not name it as the latest within half a minute. What is out is never replaced: `github-release.py check --publish` and `publish` refuse a version that is public.

## For the people who use it

- **The first time:** download `Keel-<version>.dmg` from the [release page](https://github.com/0xnoahzhu/keel/releases), open it, and drag Keel into Applications.
- **After that** Keel looks every four hours. The bell says once that there is a new version, and Settings › About updates using `Keel-<version>.zip`.

## Not tried yet

- The parts of an update that require starting a real signed `KeelApp` process: `CodeProof.proveRunning` on `KeelApp`, `KeelPlacer`'s parent-process match, and `WorkspaceOpener` launching the replaced app.
- The full in-app update download over GitHub redirects from one published release to the next.
- A run that fails after the files are in the draft.

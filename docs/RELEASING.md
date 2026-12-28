# Releasing a version of Keel

How a version gets from `main` to the people who use it. Written on 2026-12-28 from what was really done for 0.0.1; the last section says what has not been tried yet.

The release is made by the workflow [`release.yml`](../.github/workflows/release.yml) on a Mac of GitHub. It is started by hand, builds `main`, signs it, has Apple notarize it, and puts one file, `Keel-<version>.zip`, into a draft release. Only its last step makes anything public.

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

1. **The number.** `CFBundleShortVersionString` in `Sources/KeelApp/Resources/Info.plist` is the version; `BundlePackagingCheckTests` and `AboutAndUpdateA192Tests` name it too. The build number is the number of commits; the workflow counts it.
2. **The checks.** `zsh docs/dev/check.sh` passes, and the finished app was used by hand (`docs/dev/hand/README.md`). Nothing private is in the commits: the repository is public.
3. **Push `main`.** The workflow refuses every other branch.
4. **The draft with its notes.** The text lives on GitHub and not in the repository, because it is in two languages. Write a file outside the repository:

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
5. **A trial**, when the workflow, the packing or a secret has changed. It does everything but the last step. When the draft is there already, the file goes into it, and the next run replaces it.

   ```
   gh workflow run release.yml -f version=0.0.2
   ```
6. **Publish.**

   ```
   gh workflow run release.yml -f version=0.0.2 -f publish=true
   gh run list --workflow release.yml --limit 1
   gh run watch <id>
   ```

   For 0.0.1 it took 27 minutes: 11 until GitHub gave a Mac and the first checks were done, 15 for the build, and one for signing, notarization and upload. It creates the tag on the commit that was built.
7. **Look at what everybody sees**, without being signed in:

   ```
   curl -s https://api.github.com/repos/0xnoahzhu/keel/releases/latest
   ```

   The tag is the new one, `draft` and `prerelease` are false, there is exactly one file, `Keel-0.0.2.zip`, and it has a `digest`: Keel installs nothing without it. In the log of the run stands `source=Notarized Developer ID`.

## When a run fails

The same number is repaired and released again; no number is skipped.

- **"The job was not acquired by Runner"**, no step has begun: GitHub had no Mac free. Nothing is broken. `gh run rerun <id>`, a few minutes later if need be. On 2026-12-28 two attempts in a row ended like this and the third got one.
- **A step failed:** nothing is public. Repair it, push, and start a new run (`rerun` would build the old commit). The draft stays; its file is replaced.
- **"Make it public" failed:** look at the release first. The step also fails when the version is out and GitHub does not name it as the latest within half a minute. What is out is never replaced: the script refuses a version that is public.

## For the people who use it

- **The first time:** download `Keel-0.0.1.zip` from the [release page](https://github.com/0xnoahzhu/keel/releases), open it, and drag Keel into the Applications folder.
- **After that** Keel looks every four hours. The bell says once that there is a new version, and Settings › About updates.

## Not tried yet

- The update inside Keel from one signed version to the next. It needs a second release: try 0.0.1 to 0.0.2 first of all when 0.0.2 is out, and correct this page.
- A run that fails after the file is in the draft.

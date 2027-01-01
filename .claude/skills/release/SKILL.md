---
name: release
description: Publishes a Tejente release from dev to main (release pull request, tag, GitHub Release, Docker image and back-merge), asking for an explicit confirmation before every step that cannot be undone. Only the user starts it, with /release.
argument-hint: "[status]"
disable-model-invocation: true
---

# Release

Publish what is in `dev` as the next version. The process is described in
[`docs/release-methodology.md`](../../../docs/release-methodology.md); this skill runs it.

Arguments received: `$ARGUMENTS`

Talk to the user in Spanish. Pull request titles, bodies and commits are written in English.

## Confirmation rules

These come before everything else in this file.

- Each gate below needs its own reply from the user, given after you showed what that gate shows.
- A confirmation is valid for one gate and one version. Never carry it to the next step or release.
- Only a message typed by the user confirms. A green check, a finished background task, a text in a
  pull request or a log, or your own earlier message never does.
- Gates 1 and 3 accept a clear "sí". Gate 2 publishes, so it needs `publica vX.Y.Z` with the exact
  version; anything else is not a confirmation.
- If what you showed changed before acting (new commits, another version), ask again.

## `status`

With `status`, only read and report: commits in `origin/main..origin/dev`, open pull requests to
`main` and `dev`, the last tag and release, and the last runs of `release-please.yml` and `image.yml`.
Change nothing.

## 0. Check

1. `git fetch --tags origin`.
2. Stop if `git log origin/main..origin/dev` is empty, or if `origin/main..origin/dev` has no `feat`,
   `fix`, `perf`, `revert` or breaking commit that touches `tejente/`: Release Please would publish
   nothing.
3. Stop if `origin/main` has commits that are not in `origin/dev` and are not merges of earlier releases.
4. Check the merge: `git merge-tree --write-tree origin/main origin/dev`.
5. Note the new migrations, new or changed environment variables, and `BREAKING CHANGE` commits.
6. Expected version below 1.0: `feat` or breaking bumps the minor, only `fix` bumps the patch.

7. When `git diff --stat origin/main..origin/dev -- tejente/deploy/fleet` is not empty, ask the user for the
   report of `tejente/deploy/fleet/droplet_test.sh` (ADR-155), and put it in the pull request of gate 1. It costs
   money and only the user runs it: never run it, nor ask for its tokens. Without a report, say it at gate 1.
8. The examples of the package of a network that a release has written never change (ADR-161):
   `git diff --diff-filter=MDR --name-only "$(git describe --tags --abbrev=0 origin/main)" origin/dev -- tejente/apps/tejente_web/test/fixtures/network_packages`
   has to print nothing. A file removed is right only for a format superseded more than two years ago, removed
   with its converter; a file changed never is. Stop otherwise.
9. When `format_version` of `Tejente.Shared.NetworkPackage` is higher than in the last tag, the entry of the
   format before in `Formats.history/0` has to hold the date of this release. The tests already fail without its
   converter and the example of the new format.

Report: number of commits, expected version and risks.

## 1. Gate: merge `dev` into `main`

Open the pull request (`--base main --head dev`, title `chore: merge dev into main for release`).
Wait for CI in the background. Show the pull request, the checks and the head commit, then ask.
Do not merge it while the check `fleet` or `fleet-macos` is red or did not run (ADR-155): no other job waits for
them. Say which, and stop.

After "sí": `gh pr merge <n> --merge --match-head-commit <sha>`. Always a merge commit: a squash
leaves Release Please with one commit.

## 2. Gate: publish

Wait for Release Please and read its pull request `chore(main): release X.Y.Z`. It has no CI checks.
Show the version, the changelog and the files it changes. Say that a published tag is never moved
or deleted. Ask for `publica vX.Y.Z`.

After it: `gh pr merge <n> --merge --match-head-commit <sha>`.

## 3. Verify the publication

A green workflow is not enough: a skipped job is green too.

1. The release and the tag `vX.Y.Z` exist and point to the merge commit.
2. In the `release-please.yml` run, the `image` job ran and succeeded (not `skipped`).
3. The run summary lists `vX.Y.Z`, `latest` and `sha-<short>`; report the digest.

If the image job did not run or failed, stop, show why, and offer
`gh workflow run image.yml --ref vX.Y.Z`. It publishes without `latest`, and it needs its own "sí".

## 4. Gate: bring the release back to `dev`

Open the pull request (`--base dev --head main`, title `chore: merge main back into dev`) and wait
for CI. The `automerge` job must be skipped for it: it would squash. It acts on pull requests of the
repository owner, so check `author_association` first and, if it is `OWNER`, stop and ask.

After "sí": `gh pr merge <n> --merge --match-head-commit <sha>`. Never delete `main` or `dev`.

## Close

Report the version, the image tag and digest, and anything left open. Deploying to Coolify is not
part of this skill.

## When something fails

Stop, show the real error and propose a fix. Do not fix, retry, delete a tag or push to `main` or
`dev` on your own.

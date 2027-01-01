# Release methodology

One version rules everything: tag, changelog, GitHub Release and Docker image.

## The process

```text
sprint → PR to dev (CI green) → merge
when you decide to publish:
PR dev → main → merge → Release Please opens the release PR → merge → tag + Release + image
```

You decide **when** to publish; the version number comes from the commits.

## Publishing a release

In Claude Code, `/release` runs these steps and asks for confirmation before each merge
([skill](../.claude/skills/release/SKILL.md)).

1. Open a pull request from `dev` to `main` with a conventional title and wait for CI.
2. Merge it with a **merge commit**, not squash: Release Please reads each commit, and a squash keeps only the title.
3. Release Please opens (or updates) `chore(main): release X.Y.Z` against `main`, with the new version and changelog.
   GitHub runs no checks on a pull request opened by the workflow token.
4. Review it and merge it. This creates the tag `vX.Y.Z` and the GitHub Release, publishes the image and
   attaches the install files to the release. Check that the `Image` jobs are green and that the release has the
   six files; if a job failed, "Re-run failed jobs" (it replaces the files it had already attached), after reading
   [When publishing fails](#when-publishing-fails).
5. Bring the release commit back to `dev` with a pull request from `main` to `dev`, merged with a merge commit.

The repository needs Settings → Actions → "Allow GitHub Actions to create and approve pull requests".

## Commits that decide the version

| Prefix | Means | Version while below 1.0 |
| ------ | ----- | ----------------------- |
| `feat:` | new feature | 0.4.0 → 0.5.0 |
| `fix:` | bug fix | 0.4.0 → 0.4.1 |
| `feat!:` or `BREAKING CHANGE:` | breaking change | bumps the minor version |
| `docs:` `chore:` `test:` `ci:` | internal maintenance | does not publish |

Only commits that touch `tejente/` count. Types and PR titles: [`../CONTRIBUTING.md`](../CONTRIBUTING.md).

## The formats of the package of a network

A release takes the packages written by the releases of the last two years (ADR-161). Each format has an example
under `tejente/apps/tejente_web/test/fixtures/network_packages`, and the tests of every pull request import all of
them and fail when what travels changes without a new format: no job of its own. What the tests cannot see, that
an example a release has written was not edited, `/release` checks against the last tag.

## Configuration

- `tejente/mix.exs` is the version source; there is no `VERSION` file.
- `.release-please-manifest.json` holds the last released version and `release-please-config.json` the rules.
  Release Please writes `tejente/CHANGELOG.md`.
- `.github/workflows/release-please.yml` watches `main` and calls `image.yml` when it creates a release.
- `.github/workflows/elixir-ci.yml` runs on pull requests to `dev` and `main`. To `dev`, its Elixir jobs are
  skipped when `tejente/` and the workflow are the ones of the base or already green in the pull request; to
  `main` everything runs. `.github/workflows/cache.yml` keeps the compiled dependencies for them.

## What a release publishes

**The image** `ghcr.io/tejente/tejente`, for `linux/amd64` and `linux/arm64`, with the tags `vX.Y.Z`, `latest` and
`sha-<short>`. Only releases publish: nothing is published from `dev`. `image.yml` can also be run by hand: on a
branch it publishes `sha-<short>`, and on a tag `vX.Y.Z` and `sha-<short>`, never `latest`.

**The install files**, as assets of the GitHub Release (only on a release, never on a run by hand):

| File | What it is |
| ---- | ---------- |
| `docker-compose.yml` | the one of `tejente/deploy/`, pinned to the release: with `TEJENTE_TAG` empty it runs `vX.Y.Z` |
| `Caddyfile` | the one of `tejente/deploy/` |
| `env.example` | the `.env.example` of `tejente/deploy/`, renamed because GitHub renames assets that start with a period |
| `install.sh` | the installer, pinned to the release: it installs `vX.Y.Z` |
| `tejente` | the command it installs in the path |
| `install-fleet.sh` | the installer of `tejente-fleet`, pinned to the release ([FLEET.md](../tejente/docs/FLEET.md)) |
| `tejente-fleet-vX.Y.Z.tar.gz` | `tejente-fleet`, its modules and the files that it installs on a server, of this release |
| `SHA256SUMS` | checksums of the other seven: `sha256sum --check SHA256SUMS` |

`image.yml` builds each architecture on its own native runner and pushes it with no tag. Before any tag exists, on
both: the image is checked for secrets, installed from scratch with the compose, and upgraded from the previous
release that has the install files (`deploy/smoke.sh`). The first release with these files has no previous one:
the run says the upgrade test was skipped.

**Do not delete untagged versions of the package.** GHCR lists as untagged the image of each architecture that the
published tags point to, so deleting them breaks `vX.Y.Z`, `latest` and `sha-<short>`. A failed run also leaves
untagged versions that no tag uses, and the list does not tell them apart.

## When publishing fails

- **A job of the release failed:** "Re-run failed jobs". But if a newer release already exists, do not re-run the
  `publish` job of an older one: it moves `latest` back to the older version. If it happened, point `latest` at the
  newer one again: `docker buildx imagetools create --tag ghcr.io/tejente/tejente:latest
  ghcr.io/tejente/tejente:vX.Y.Z`, signed in to the registry with permission to write packages.
- **`assets` fails because of a bug in the workflow:** a re-run uses the same workflow file, so attach the files by
  hand, once `publish` is green. From a clean checkout, with `gh` signed in with permission to write to the
  repository:

  ```bash
  git fetch origin --tags && git checkout vX.Y.Z
  cd tejente
  out="$(mktemp -d)"
  deploy/release_assets.sh vX.Y.Z "$out"
  (cd "$out" && sha256sum --check --strict SHA256SUMS)
  gh release upload vX.Y.Z "$out/docker-compose.yml" "$out/Caddyfile" "$out/env.example" \
    "$out/install.sh" "$out/tejente" "$out/install-fleet.sh" "$out/tejente-fleet-vX.Y.Z.tar.gz" --clobber
  # last: a release that has SHA256SUMS has every file
  gh release upload vX.Y.Z "$out/SHA256SUMS" --clobber
  ```

## Who can download it

The repository and the package `ghcr.io/tejente/tejente` are public: nobody needs to sign in to install.
A public package cannot be made private again. To check it after a release, from a machine that never signed in:
`docker logout ghcr.io && docker pull ghcr.io/tejente/tejente:latest`.

## Build number

The image carries `BUILD_NUMBER` (the workflow run number) and `GIT_COMMIT`. The account panel (`/settings`) and
the MCP `whoami` show them as `X.Y.Z+build.N` with the commit.

## Undoing a bad release

- Deploy the previous image tag. Migrations only expand in a release, so the previous version still runs.
- Never move or delete a published tag. Fix on `dev` with `fix:` and publish the next version.

## House rules

`main` is always publishable · changes arrive by pull request with CI green · conventional titles ·
1.0 when a stranger can install it and not lose data.

Sprints are described in [`sprints/README.md`](sprints/README.md).

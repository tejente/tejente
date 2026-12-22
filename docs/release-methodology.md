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
4. Review it and merge it. This creates the tag `vX.Y.Z` and the GitHub Release, and publishes the image.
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

## Configuration

- `tejente/mix.exs` is the version source; there is no `VERSION` file.
- `.release-please-manifest.json` holds the last released version and `release-please-config.json` the rules.
  Release Please writes `tejente/CHANGELOG.md`.
- `.github/workflows/release-please.yml` watches `main` and calls `image.yml` when it creates a release.
- `.github/workflows/elixir-ci.yml` runs on pull requests to `dev` and `main`. To `dev`, its Elixir jobs are
  skipped when `tejente/` and the workflow are the ones of the base or already green in the pull request; to
  `main` everything runs. `.github/workflows/cache.yml` keeps the compiled dependencies for them.

## Docker image

Only releases publish: `ghcr.io/tejente/tejente` with the tags `vX.Y.Z`, `latest` and `sha-<short>`.
Nothing is published from `dev`. `image.yml` can also be run by hand: on a branch it publishes `sha-<short>`, and
on a tag `vX.Y.Z` and `sha-<short>`, never `latest`.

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

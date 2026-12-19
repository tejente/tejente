---
id: SPRINT-046
title: "Release methodology 2/4: commit CI, Release Please and version source"
slug: release-methodology-ci-and-release-please
status: done
priority: 94
created_at: 2026-12-18
depends_on: [SPRINT-045, SPRINT-049]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [release-methodology, ci, release-please]
---

# SPRINT-046 — Release methodology 2/4: commit CI, Release Please and version source

## Objetivo

Every push and pull request validates the repository and its conventional
commit titles, `main` is watched by Release Please, and a release PR carries
the next semantic version and an automatically generated changelog.

## Contexto

- Work `work_aa02367e-d5aa-4519-b7ac-36ecf5b26950`.
- Custody document `document_65aa8b70-588a-4edb-9c10-c5ffb5848ebb`.
- The current `.github/workflows/elixir-ci.yml` runs tests, architecture and
  sprint auto-merge. Keep its existing checks and behavior.
- The current production image workflow is `.github/workflows/image.yml`; this
  sprint must not publish to the official production image. The dev image
  workflow is implemented in SPRINT-047.
- `tejente/mix.exs` currently declares `version: "0.1.0"` while
  `v0.4.0` is the latest tag. The version source must be reconciled safely
  before automated releases can start.
- Existing tags `v0.1.0` through `v0.4.0` are part of the release history;
  do not rewrite or delete them.

## Alcance

### Dentro

- Update the CI workflow(s) so pull requests and pushes validate:
  - Elixir formatting, compilation, Credo, Gettext, test database, tests,
    migrations and boundaries as already configured on `dev`;
  - conventional PR titles and/or commit subjects with the same rules added in
    SPRINT-045, for `dev` and `main`;
  - the workflow paths so changes in `.claude/`, `sprints/`, `.github/` and
    `tejente/` are covered in the relevant validation jobs.
- Add Release Please for `main`:
  - `.github/release-please.yml` with `contents: write` and
    `pull-requests: write` permissions;
  - `.release-please-manifest.json` and `release-please-config.json` (or the
    equivalent supported configuration), with the Elixir version location in
    `tejente/mix.exs`;
  - a release PR title and changelog sections suitable for conventional English
    commits;
  - initial manifest/state aligned with `v0.4.0` so the first automatic release
    is a new version after the existing tag, without trying to republish it.
- Choose the Elixir updater supported by Release Please (or the documented
  generic updater) so a release PR changes only the intended version field in
  `mix.exs`, with no unrelated changes. If Release Please's Elixir updater is
  unavailable, use the supported generic updater with an explicit JSON path and
  record the reason in the sprint PR.
- Ensure `main` remains a release gate: document that `main` receives only
  merged release PRs and that `dev` is the workshop.
- Ensure no release configuration publishes an image yet; that part is deferred
  to SPRINT-047.

### Fuera

- No Docker image publishing or `image.yml` changes.
- No production deployment, no tag creation or `main` merge by this sprint.
- No secret changes in GitHub, Coolify or production.
- No product-code change except the version value if the release setup requires
  it. The product code stays on `tejente/` until SPRINT-044 is done.
- No `VERSION` file: the chosen source is `mix.exs`.

## Plan de implementación

1. Inspect the current CI, branch protections and existing release tags. Decide
   which workflow validates PR titles and conventional commits without
   duplicating checks.
2. Add conventional-commit validation to the relevant workflow for `dev` and
   `main`. Keep it independent from the Elixir test job.
3. Add the Release Please workflow and config targeting `main`, with the current
   manifest at `v0.4.0`/the next compatible release. Confirm that `mix.exs` has a
   valid current version and that a release PR would update only the intended
   field.
4. Run local validation JSON checks (`actionlint`, YAML parser or a small
   equivalent check when installed) and simulate a release PR config with a dry
   run if the action supports it. Record exact commands and outputs.
5. Open a PR with an English conventional title and verify CI is green.

## Decisiones ya tomadas

- `dev` is the workshop; `main` is the showcase and moves only by release.
- Release Please uses conventional English commits and updates `mix.exs`.
- During this phase the repository is the test workspace; no official image is
  published.
- Existing production deployment remains on the old image workflow until the
  later release/introduction sprint explicitly cuts over.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A PR title or commit subject that matches the conventional-commit rule passes; an invalid one fails the validation job with a clear English error.
- [ ] The Release Please workflow triggers only on `main` (or has a documented manual/release path) and has `contents: write` and `pull-requests: write` permissions.
- [ ] Release Please config points to `tejente/mix.exs` as the version file and does not introduce a `VERSION` file.
- [ ] The manifest/config is aligned with existing `v0.4.0` and does not attempt to recreate an existing release.
- [ ] CI still runs the full Elixir test, architecture and migration checks and the sprint auto-merge behavior remains intact.
- [ ] No workflow publishes an official image or changes production/Coolify/GHCR settings.
- [ ] `actionlint` or the documented YAML/workflow syntax check reports no errors, and the PR CI is green.

## Verificación

```bash
python3 -m json.tool .release-please-manifest.json
python3 -m json.tool release-please-config.json
python3 -m json.tool .github/release-please.yml  # if expressed as YAML-aware config, use the installed YAML checker instead
# actionlint .github/workflows/*.yml (if available)
git grep -n "release-please\|mix.exs\|pull-requests" .github release-please-config.json .release-please-manifest.json
```

The executor pastes the exact validator and workflow check outputs used. For
any command not installed locally, record the substitute used and why.

## Riesgos y límites

- Release Please may not have a first-class Elixir updater. If a generic updater
  is used, prove that it edits only `tejente/mix.exs` and preserves
  valid Elixir syntax.
- Writing `main` must remain intentional; do not let a `dev` push trigger a
  release PR for `main` by accident.
- Do not create tags or move `main` in this sprint.
- Do not add secrets or tokens to the repo.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR:
- CI:
- Review:
- Merge (commit):
- End:
- Notes / blockers:
- Start: 2026-12-18T22:50:43+01:00
- Branch: sprint/sprint-046-release-methodology-ci-and-release-please
- PR: PR 66
- Merge (commit): 4702c5cd7c7193fff2c74dfa969178cba07ba14b
- End: 2026-12-18T23:15:17+01:00

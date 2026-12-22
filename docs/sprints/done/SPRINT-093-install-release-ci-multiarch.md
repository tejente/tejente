---
id: SPRINT-093
title: "Release CI: amd64 and arm64 image, deploy files and install test"
slug: install-release-ci-multiarch
status: done
priority: 35
created_at: 2026-12-22
depends_on: [SPRINT-092]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [ci, release, docker]
---

# SPRINT-093 — Release CI: amd64 and arm64 image, deploy files and install test

## Objetivo

Publishing a release gives an image for amd64 and arm64 and attaches the files needed to install it, with their checksums.

## Contexto

- Case `case_6c7523ba-11b5-45c5-b0ce-24972f4f9675`, planning work `work_2d183eb9-f187-4aa6-bd80-4e92625f21c1`. Code read at `dev` 6546fab.
- `.github/workflows/image.yml` builds only `linux/amd64` and pushes to `ghcr.io/tejente/tejente`; `release-please.yml` calls it on a release from `main`.
- Releases have no assets today. The repository and the package are private for now.

## Alcance

### Dentro

- [x] `image.yml` builds each architecture on its own native runner and joins them under the same tags (no emulation); keeps the guard against secrets in the image, on both.
- [x] A release gets as assets the compose, the Caddyfile, the env template and `SHA256SUMS`, with the compose pinned to that version.
- [x] The smoke of SPRINT-092 runs on amd64 and arm64 against the built image; an upgrade test from the previous release that has these files (skipped, and saying so, when there is none).
- [x] `docs/release-methodology.md`: what a release publishes, and the manual step of making the package public when the repository opens.

### Fuera

- Docker Hub; changing repository or package visibility; cutting a release.

## Plan de implementación

1. Multi-architecture build, tried with `workflow_dispatch` on the branch (publishes only `sha-` tags).
2. Assets and checksums, with a test of the script that prepares them.
3. Install and upgrade tests.
4. Docs.

## Decisiones ya tomadas

User, 2026-12-22:
- Install on a clean Linux VPS from a link; the image is public once the repository is.
- One `tejente` command (shell, with subcommands) instead of a Makefile; four sprints.
- SMTP and onboarding are separate cases.

Proposed by the planner and not objected (correct if wrong):
- GitHub Container Registry, not Docker Hub (an older work said Docker Hub).
- Files are downloaded from GitHub Releases.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A manual run of the workflow publishes one tag with both architectures — `docker buildx imagetools inspect` in the PR.
- [x] The smoke passes on both — links to the runs.
- [x] The assets and their checksums are generated and verify — test of the script.
- [ ] The workflow that attaches them to a release is reviewed by a person; it is only proven at the next release — the PR says so.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

And the manual run of `image.yml` on the branch.

## Riesgos y límites

- Native arm64 runners may not be available to a private repository: if so, block and ask.
- Publishing to the registry is outward-facing: only `sha-` tags from the branch.
- Do not touch production, secrets or deployment configuration of the running installation (Coolify).
- Migrations, schema or public API changes: none.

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
- Start: 2026-12-22T22:48:01+01:00
- Branch: sprint/sprint-093-install-release-ci-multiarch
- End: 2026-12-22T23:21:53+01:00

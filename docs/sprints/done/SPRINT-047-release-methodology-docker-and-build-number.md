---
id: SPRINT-047
title: "Release methodology 3/4: dev image, release image tag and build number"
slug: release-methodology-docker-and-build-number
status: done
priority: 93
created_at: 2026-12-18
depends_on: [SPRINT-046]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [release-methodology, docker, build-number]
---

# SPRINT-047 — Release methodology 3/4: dev image, release image tag and build number

## Objetivo

A release created by Release Please publishes a development Docker image tagged
with the same version and `latest`; by default, every push/PR becomes a
short-lived preview image labelled with the commit SHA. The running app exposes
version, build number and commit in the panel and in `whoami`.

## Contexto

- Work `work_aa02367e-d5aa-4519-b7ac-36ecf5b26950`.
- Custody document `document_65aa8b70-588a-4edb-9c10-c5ffb5848ebb`.
- The current `.github/workflows/image.yml` publishes the official image
  `ghcr.io/tejente/tejente` when a tag `v*` is pushed. This is
  production's image workflow and must not be repurposed as the dev image.
- During the test phase the repository may build and publish a separate dev
  image. Do not overwrite or publish the official production image. A separate
  workflow (`docker-dev.yml` or similar) and a separate image name such as
  `ghcr.io/tejente/tejente-dev` is required.
- `Mix.Project.config()[:version]` in the umbrella reads `tejente/mix.exs`.
  Release Please (SPRINT-046) updates that version. A build arg/environment
  variable must carry the build number `N` from the GitHub Actions run.

## Alcance

### Dentro

- Add a workflow or job that triggers from Release Please release creation
  (`release_created` output or GitHub release event) and publishes the dev image
  with the release version and `latest` tags:
  - image name clearly marked as dev, never the production image path;
  - tags include the Release Please version, `latest`, and possibly the short
    SHA;
  - use OCI labels from the existing image workflow; preserve the existing
    no-secret guard (no `.env` or secret variables baked into the image);
  - set `contents: read`, `packages: write` only on the job that publishes.
- Add a build-on-push workflow (or extend CI) that builds the image with the
  short SHA tag without publishing to the official image. It may publish a
  preview tag to the dev package only if the sprint explicitly keeps it
  separate and guarded.
- Add build metadata:
  - inject `BUILD_NUMBER` (or the project-approved name) as a Docker build arg
    and runtime environment variable;
  - compose version `mix_version+build.N`, for example `0.4.0+build.123`;
  - expose version, build and commit through an application configuration/API
    used by the panel and by the MCP `whoami` response, without changing any
    product API contract unnecessarily;
  - add or update tests for the formatting/parsing of version, build and commit.
- Ensure `docker build` locally succeeds with the build argument absent
  (defaults to a documented local/preview value), and with a build argument set.
- Update the relevant docs (workspace/deployment docs, not production runbook
  secrets) to describe the dev image, tags and build number.

### Fuera

- No change to `ghcr.io/tejente/tejente` production workflow or
  to Coolify production deployment.
- No tag creation or `main` movement; SPRINT-048 tests the full release cycle.
- No application rename (SPRINT-044/043) and no changes outside the release
  metadata/config needed for this feature.
- No secrets or production credentials.

## Plan de implementación

1. Inspect how `image.yml`, `Dockerfile`, `mix.exs`, application config and
   `whoami`/panel currently expose version/commit. Find the smallest extension
   points.
2. Add a dev image workflow or job triggered by Release Please release creation
   and publishing to the dev image only, with version and `latest` tags plus a
   preview SHA build workflow.
3. Thread build number through Docker build args, runtime environment and app
   config; implement display in panel and `whoami` with tests.
4. Validate Docker build locally with and without `BUILD_NUMBER`/version args;
   run the relevant application tests and full verification commands available.
5. Open the PR with a conventional English title and verify CI/actionlint.

## Decisiones ya tomadas

- Test on this repository with a dev image, never the production image.
- `mix.exs` is the version source; build number is GitHub Actions run number.
- Keep the official production workflow untouched and isolated.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The release workflow triggers on a Release Please-created release and publishes a dev image with that release version and `latest`; it cannot publish to `ghcr.io/tejente/tejente`.
- [ ] Push/PR builds an image labelled with the short commit SHA and does not publish to the official production image.
- [ ] `docker build` works with `BUILD_NUMBER` absent and set; the image carries the version/build labels or environment values designed by the implementation.
- [ ] The panel and MCP `whoami` show version, build number and commit from the injected metadata; tests cover the formatting and fallback when build information is absent.
- [ ] Existing no-secret image guard remains effective and the workflow permissions are least-privilege.
- [ ] No production image, Coolify config or secret is changed; verification commands and PR CI are green.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix test
docker build -t tejente-dev:local .
docker build --build-arg BUILD_NUMBER=123 -t tejente-dev:local-build .  # adapt to the accepted arg name
```

The executor records the exact Docker and test commands used, including the
result of the image environment/label inspection.

## Riesgos y límites

- A dev image path mixed with production would be an operational hazard. Keep
  names and workflow files clearly separate.
- Do not break the current deployment workflow or make `image.yml` run from
  `dev` pushes.
- Build metadata must be optional so local development still starts without CI
  variables.
- Do not introduce a second version source (`VERSION`). `mix.exs` remains the
  source.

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
- Start: 2026-12-18T23:23:52+01:00
- Branch: sprint/sprint-047-release-methodology-docker-and-build-number
- PR: PR 67
- Merge (commit): 0f2a1ae0d71d701b7ff389ca672a6b7ac79a13a8
- End: 2026-12-19T00:25:05+01:00

---
id: SPRINT-048
title: "Release methodology 4/4: three hands-free releases and official-repo handoff"
slug: release-methodology-proof-and-official-export
status: queue
priority: 10
created_at: 2026-12-18
depends_on: [SPRINT-047, SPRINT-044]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [release-methodology, release-please, docker]
---

# SPRINT-048 — Release methodology 4/4: three hands-free releases and official-repo handoff

## Objetivo

The repository has demonstrated three consecutive releases from `dev → main`
without manual intervention, and the configuration is ready to be copied to the
clean public `tejente/tejente` repository with only the required naming, image
and secret substitutions.

## Contexto

- Work `work_aa02367e-d5aa-4519-b7ac-36ecf5b26950`.
- Custody document `document_65aa8b70-588a-4edb-9c10-c5ffb5848ebb`:
  "Antes del repo oficial: traducir metodología y commits al inglés, y probar
  el flujo completo en repo de juguete hasta tres versiones seguidas sin manos."
- Decisions: test in this repository with a dev image; `mix.exs` is the version
  source; `dev` is workshop, `main` is showcase.
- SPRINT-044 renames the product to Tejente. This sprint runs after that work
  so the final configuration references the renamed paths and image names.
- `auto_merge: true` (Ricardo, 2026-12-19) applies to the sprint PR into `dev`.
  The three `dev → main` release PRs are still reviewed by Ricardo or the
  orchestrator before merging, and this sprint produces the evidence.
- Noted 2026-12-19, after the rename to Tejente (SPRINT-044):
  - A `dev → main` pull request fails `commitlint` on two old commits with the
    unknown type `sprint` (`599565c`, `006da06`).
  - Release Please counts only commits under the package path, now `tejente/`:
    the `feat` and `fix` changes of SPRINT-047 and 050-053 were made in the old
    folder and would be missing from the changelog and the version bump.
  - Release Please has never run: its workflow is not on `main` yet.
  - A tag created with `GITHUB_TOKEN` does not trigger `image.yml`.
- `priority: 10` keeps this sprint out of other chains; Ricardo decides when to start it (2026-12-19).

## Alcance

### Dentro

- Verify the complete release flow three consecutive times:
  1. create a release PR from `dev` to `main` with a conventional title;
  2. observe Release Please create/update the release PR with computed version,
     `CHANGELOG` and the updated `mix.exs`;
  3. merge it;
  4. verify GitHub Release, tag, dev Docker image tags, build number and panel /
     `whoami` metadata;
  5. record the version sequence and every manual step (the target is none).
- Document the release procedure in the workspace (where to merge, how to
  observe release/tag/image, how to verify the build number and rollback).
- Prepare a copy of the release configuration for the clean public repository:
  workflow files, Release Please config, commitlint config, contributing docs,
  English methodology and sprint docs; list the required substitutions
  (`tejente/tejente` → `tejente/tejente`, dev image path → public
  image, secrets/permissions). Do not publish the public repo in this sprint.
- Confirm `main` is not left unpublishable and document how to undo a bad
  release using the previous tag/image without rewriting history.
- Update the work `work_aa02367e-d5aa-4519-b7ac-36ecf5b26950` with completion
  evidence and the resulting claim/next step.

### Fuera

- No creation of the public repository, no push of the public repo, no public
  Docker Hub publishing.
- No production Coolify cutover.
- No rewriting existing tags/history or force-pushing protected branches.

## Plan de implementación

1. Inspect the current release PR, tag, GitHub Release, dev image tags and app
   metadata from SPRINT-047; fix any release-pipeline gaps before counting the
   three releases.
2. Run three consecutive hands-free cycles. Between cycles, add a small
   conventional commit on `dev` (e.g. `chore: ...`) to create a meaningful next
   version; record PR numbers, versions, tags, image digests and timestamp.
3. Confirm each cycle's image is a dev image and never touches production.
4. Write the workspace release runbook and the official-repo copy checklist.
5. Update the work and produce the final summary.

## Decisiones ya tomadas

- Three successful versions are mandatory before copy to official repository.
- `main` only moves through a release PR; `release-please.yml` watches `main`.
- The dev image is the only image published from this repository in this phase.
- `mix.exs` is the version source; `0.x.y` beta-style numbering.
- Before the first cycle: make `commitlint` accept the two old commits without
  rewriting history, and add the missing `feat` and `fix` entries by hand with
  the right version (`Release-As` if needed).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Three consecutive release cycles `dev → main` completed with Release Please version calculation, merged release PR, tag, GitHub Release and dev Docker image carrying the same version tag.
- [ ] Each release's `CHANGELOG` contains the conventional commits since the previous version and `mix.exs` contains the calculated version.
- [ ] Build metadata (`version+build.N` and commit) is visible in the panel and in `whoami` for each release.
- [ ] The three cycles required no manual edits to workflow/config files and used only the documented release procedure.
- [ ] The official-repo handoff checklist lists every file and substitution; no public repo is created or published in this sprint.
- [ ] The work is updated with evidence, and no production image, Coolify deployment or existing tag is changed.
- [ ] The first `dev → main` pull request passes `commitlint`.
- [ ] The first release's changelog includes the SPRINT-047 and 050-053 changes and the rename marked as breaking.

## Verificación

```bash
# For each of the three release cycles, paste:
gh pr view <release-pr> --json number,title,state,mergeCommit,statusCheckRollup
git tag --list 'v*' --sort=-creatordate
gh release view <tag> --json tagName,name,publishedAt,url
docker manifest inspect ghcr.io/tejente/tejente-dev:<version>
# and query panel/whoami output showing version+build.N and commit
```

All outputs must be included in the sprint log. If the environment lacks
`docker manifest inspect`, record the substitute (registry API or CI output) and
why.

## Riesgos y límites

- Do not count a release if Release Please only updated the ambient manifest
  without a real merge or image publication; record it as failed and fix first.
- The official-repo handoff must not leak private configuration, secrets or
  customer data.
- Do not touch the production image path or Coolify.
- Do not rewrite history; roll back by using the previous tag.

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

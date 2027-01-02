---
id: SPRINT-189
title: "Elixir, Erlang, images and build tools up to date, and in the release report"
slug: runtime-images-and-tools
status: queue
priority: 75
created_at: 2027-01-02
depends_on: [SPRINT-188]
base_branch: dev
target_branch: dev
executor_model: opus
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [security, docker, ci, release]
---

# SPRINT-189 — Elixir, Erlang, images and build tools up to date, and in the release report

## Objetivo

What a customer installs besides our code (Elixir, Erlang, the system and the images of the compose) and what builds it are up to date and
tested, and the audit of each release says what is behind.

## Contexto

Second part of Ricardo's rule (`claim_9fd11d9a-4a04-473c-a6ec-31560e323e0f`): "every library" includes this, decided on 2027-01-02. It goes in the
same release as SPRINT-188. Case `case_1f00008d-2656-41e8-8896-2c49238576dc`, planning work `work_598c6314-696e-4aa1-b433-cbb67c5ece42`. Code read at
`3c3f7734` (`dev`).

Seen on 2027-01-02; check again at the start:

| What | Used | Latest seen |
|---|---|---|
| Elixir | 1.20.0 | 1.20.5 |
| Erlang 27 | 27.3.4.12 | 27.3.4.21 |
| Debian of both stages | trixie 20260610 | a later one, to look for |
| Caddy | 2.10 | 2.11.9 |
| SeaweedFS | 4.58 | 4.60 |
| esbuild | 0.25.4 | 0.28.2 |
| Tailwind | 4.3.3 | 4.3.5 |
| actions/checkout, cache, setup-node | v4 | v7, v6, v7 |
| actions/upload-artifact, download-artifact | v4 | v7, v8 |
| docker/setup-buildx, login, build-push | v3, v3, v6 | v4, v4, v7 |

`assets/vendor/topbar.js` is 3.0.0, a copy in the repository. Not checked: whether it has a newer version, and whether `hexpm/elixir` publishes an
image with Elixir 1.20.5 and the last Erlang 27 on Debian trixie for both architectures.

Previous decisions: ADR-107 (two architectures, tested install files), ADR-099 (`poppler-utils`), ADR-155 (tests of the fleet).

## Alcance

### Dentro

- Elixir and Erlang 27 with their latest patches, the same in the Dockerfile, the workflows and wherever else they are written.
- The Debian image of both stages, by date, with the same one in both.
- Caddy, SeaweedFS, esbuild, Tailwind and `topbar` to their latest stable version, in every file that names them: compose files, fleet, its
  tests, documents.
- The actions of GitHub to their latest major version, reading what each one breaks.
- The audit command of SPRINT-188 also **reports** what of all this is behind. It does not block by it.
- Documents and, if a decision changes, the next free ADR.

### Fuera

- Erlang 28, another major version of Postgres, and another distribution.
- Pinning images by digest or actions by commit.
- Blocking a release by the vulnerabilities of the system packages of the image.
- Publishing an image: `image.yml` is not run by hand from the branch, because it publishes.
- Changing what the screens look like.

## Plan de implementación

1. Elixir, Erlang and Debian; image built and tested.
2. Caddy and SeaweedFS, with the smoke test and the tests of the vault.
3. esbuild, Tailwind and `topbar`, comparing screens before and after.
4. The actions.
5. The report of the audit, and the documents.

One commit per step: if one breaks the install and is not solved within the rounds, it is taken out, written down with the reason, and the
sprint is blocked for Ricardo to decide.

## Decisiones ya tomadas

By Ricardo, 2027-01-02:

- "Every library" includes what surrounds them, and goes before the next release, together with SPRINT-188.
- Erlang stays in 27, with its patches.
- What is only behind is reported and does not stop a release.
- No Dependabot.

By the author of the sprint, open to correction:

- `auto_merge: false`: it changes what customers install, and the screens have to be looked at.
- If there is no image with the last Erlang 27, the newest one that exists for both architectures is used, and it is written down.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] No file keeps an old version of what is in the table — `grep` of each one, with its output.
- [ ] The image builds and starts, and `deploy/smoke.sh` passes the install from scratch and the upgrade from v0.6.1, on the architecture of the
  machine — real output. The other architecture is said as not tested: the release tests it on both.
- [ ] In the built image, `pdftotext`, `pdfinfo` and `prlimit` answer, and the diagrams are drawn — output and the tests that exist.
- [ ] The tests of the vault pass with the new SeaweedFS, and read a file written with the earlier one — output.
- [ ] The tests of the fleet that cost no money pass — real output. `droplet_test.sh` is not run.
- [ ] Screenshots before and after of the home, connect, an area and the documents, on desktop and mobile, with no difference in layout — in
  the PR.
- [ ] The CI of the PR is green with the new actions, and the PR lists the ones its run does not exercise (image and release workflows).
- [ ] The audit command reports one thing behind in each group and ends in 0 — test with saved answers.
- [ ] `scripts/verify.sh` is green — real output; a test that also fails on `dev` on the same machine is named, with the proof.

## Verificación

```bash
cd tejente
docker build -t tejente-audit:local .
deploy/smoke.sh   # read its header for the arguments
scripts/audit_deps.sh
scripts/verify.sh
```

With Docker: own containers, with limits, removed at the end, and nothing of others touched.

## Riesgos y límites

- The workflows that publish run for the first time at the release: if an action breaks them, it is seen there, before any tag of the image
  exists. That is why the PR lists what was not exercised.
- Caddy changes what answers on 443: an install that exists gets it only when it updates its compose.
- Never test on a network or an instance in use.
- Migrations or schema: no. Public API: no. Back: revert the commit of the step; an install goes back with the earlier compose.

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

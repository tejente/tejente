---
id: SPRINT-174
title: tejente-fleet is published with each release, with its guide and its real test
slug: fleet-release
status: running
priority: 41
created_at: 2026-12-29
depends_on: [SPRINT-173]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [fleet, release, ci, docs]
---

# SPRINT-174 — tejente-fleet is published with each release, with its guide and its real test

## Objetivo

Anybody downloads `tejente-fleet` from a release of Tejente and creates an instance by following the guide.

## Contexto

Read first `docs/fleet-design.md`: the whole design, the folder and the rules that hold in every sprint. Agreed with Ricardo in the chat of 2026-12-29; case `case_b8506647-c7de-431a-b8c2-207286184f04`, planning work `work_7b1c0a14-475c-4b6a-9f79-7cf32f6af628`. Code read at `dev` fb57627, not run.

- `deploy/release_assets.sh` and the job `assets` of `image.yml` attach the files of each release (INS6), and `tejente update` takes them by name from `SHA256SUMS`.
- Ricardo does not want longer pull requests to `dev`: what is heavy of the fleet runs only in those to `main`. `shellcheck` and `fleet_test.sh` run in all since SPRINT-170.
- Until here nothing was tried on macOS: only with stand-ins, on Linux.
- From SPRINT-171: the package carries the release files in `release/` and a `tejente-fleet` with a real `VERSION`.
- `install-fleet.sh` checks the package itself: the `SHA256SUMS` inside it proves integrity and not origin.
- `fleet_e2e.sh` has a branch for a server with systemd that was never run.

## Alcance

### Dentro

- `tejente-fleet-<version>.tar.gz` in each release: the command, the modules and the files that it installs, of that same version, with its line in `SHA256SUMS`.
- `install-fleet.sh`: downloads it, checks it and leaves it in the directory of the user, without root. Run again, it updates it.
- CI: a job `fleet` in `elixir-ci.yml` only when the base is `main`: `tofu test` and `fleet_e2e.sh` on Linux, and `fleet_test.sh` on a macOS runner with its own `sh`. In a pull request to `dev` it does not run and does not stop the automatic merge. ADR-100 says so.
- `deploy/fleet/droplet_test.sh`, only by hand: in an account for tests, `create` with a subdomain of its own and a real certificate, sign-in, `backup`, `verify`, `destroy` and that nothing is left. It asks before spending, tags all with `fleet-test`, removes it at the end also when it fails, and `--clean` lists and removes leftovers.
- The trial on macOS, by hand on a real Mac: `install-fleet.sh`, `init` with the secrets in Keychain and in no argument (`ps` while it saves and reads them), and `create` and `destroy` of an instance. What fails is corrected here; if Keychain cannot take a secret without an argument, macOS uses the file of mode 600.
- Without a Mac, or without a good trial, `docs/FLEET.md` says Linux and WSL, `tejente-fleet` warns on macOS that it was not tried there, and macOS is left for another sprint.
- It writes a report with the commit, the version and the result of each step, with no secret, for the pull request of the release. The `release` skill asks for it when `deploy/fleet/` changed.
- `docs/FLEET.md`: what it is for and what it is not, the token and its permissions, first instance, custom domain, mail in DigitalOcean, S3 destinations, updating with `ssh`, recovering, handing an instance to a client, what is lost with each lost key, personal data and license.
- A line in `docs/INSTALL.md` and `README.md`; requirements `FL` in `docs/SPEC.md` and its index; `docs/GLOSSARY.md`; the next free ADR.

### Fuera

- Homebrew, `apt` packages and a single binary. Windows without WSL. The first run on each S3 store: the guide lists only those tried.

## Plan de implementación

Tests first in each step.

1. The package and `install-fleet.sh`, in `release_assets_test.sh`.
2. The job of CI.
3. The test with a real droplet.
4. The trial on macOS.
5. Guide, requirements and ADR.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (chat): published with Tejente so that others create instances, in their accounts or in those of their clients; tests on the computer, and a real droplet before a release that touches it; heavy checks only in the pull request to `main`.
- Ricardo, 2026-12-30 (chat): macOS is tried here, before publishing; without a Mac, it is published for Linux and WSL.
- Settled while planning, not asked: the test with a real droplet is never in CI: it would need a token that spends money in a public repository.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The package of a test release is installed in an empty directory and `version` gives that release; with one changed byte it installs nothing — `deploy/release_assets_test.sh`.
- [ ] `tejente update` keeps working with the new `SHA256SUMS` — `deploy/recovery_e2e.sh`.
- [ ] The job runs with base `main` and not with base `dev`, and the automatic merge to `dev` does not wait for it — the workflow read in review, and this same pull request, which goes to `dev`.
- [ ] The job runs `fleet_test.sh` on a macOS runner — the workflow read in review; its first run is in the pull request of the release, which is not merged while it is red.
- [ ] On a real Mac, `init`, `create` and `destroy` end well and no secret is seen in an argument — the report; or the guide does not name macOS as supported and the command warns.
- [ ] A real droplet: valid certificate, sign-in, backup verified, removed, and nothing with the tag `fleet-test` — the report, in the pull request.
- [ ] Every command of the guide exists with those options — test that compares it with `help`.
- [ ] A person who has not seen the code creates and removes an instance with only the guide — Ricardo, before the merge.

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
deploy/release_assets_test.sh
deploy/fleet/tofu_test.sh
deploy/fleet/fleet_e2e.sh
```

- By hand, with Ricardo's yes to the spending: `deploy/fleet/droplet_test.sh`.
- By hand, on a Mac: the trial of the scope.

## Riesgos y límites

- What could break: the publication of releases and `tejente update`, which read `SHA256SUMS`.
- The macOS runner has no Docker: the server in a container is tested on Linux only. The job is seen for the first time in the pull request of the release, which goes to `main`.
- What must not be touched: production, and accounts of DigitalOcean other than the one for tests.
- The certificate authority limits certificates by domain: each test uses another subdomain and there are few a week.
- Migrations, schema or public API changes: no. The format of the folder and the commands are public from here.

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
- Start: 2026-12-30T21:53:13+01:00
- Branch: feat/tejente-fleet

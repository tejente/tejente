---
id: SPRINT-094
title: "install.sh and the tejente command: install, configure and operate"
slug: install-script-and-command
status: done
priority: 34
created_at: 2026-12-22
depends_on: [SPRINT-093]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [deploy, shell, docs]
---

# SPRINT-094 — install.sh and the tejente command: install, configure and operate

## Objetivo

On a clean Linux server one line installs Tejente, and the `tejente` command configures and operates it.

## Contexto

- Case `case_6c7523ba-11b5-45c5-b0ce-24972f4f9675`, planning work `work_2d183eb9-f187-4aa6-bd80-4e92625f21c1`. Code read at `dev` 6546fab.
- Files and image come from the release (SPRINT-093). Until the repository is public, tests use a local source of files.
- `TejenteWeb.Release.make_instance_admin/1` promotes an existing account; there is no password reset.

## Alcance

### Dentro

- [x] `tejente/deploy/install.sh`: checks Linux, architecture, memory, disk and ports; installs Docker only after asking; downloads the files of one release and verifies their checksums; installs `tejente` in the path.
- [x] `tejente install`: generates the secrets and the database password, asks domain, administrator e-mail and password, OpenRouter key and optionally Resend, starts, waits for health, prints the address and warns to keep the vault key outside the server.
- [x] It explains that the administrator e-mail is the one of the instance account: it creates and manages networks and never enters them, so it must not be the person's everyday e-mail, which they will use inside their network.
- [x] With Resend configured, at install or later with `config set`, it also sets `TEJENTE_OAUTH_NETWORKS=*` unless it already has a value; without mail it leaves it empty (that door needs a PIN by e-mail).
- [x] `tejente config` (show with secrets hidden, set, validate, restart), refusing to change the vault key, the embedding model and dimensions, and the secret key base; `status`, `logs`, `start`, `stop`, `restart`, `admin <email>`.
- [x] Running it again never overwrites `.env`; files with secrets are readable only by their owner; `.env` is never evaluated as shell code.
- [x] Unattended mode with variables, for tests.
- [x] `install.sh` and `tejente` are release assets; installation guide in the README, with the manual way (download, read, run); fix the line of `tejente/README.md` that sends people to `/register`.

### Fuera

- Update, rollback, backup and restore (SPRINT-095); password reset; SMTP; onboarding; a custom download domain.

## Plan de implementación

1. Shell tests with a stubbed `docker` and `shellcheck`; see them fail.
2. The command.
3. The installer.
4. Run them in CI and write the guide.

## Decisiones ya tomadas

User, 2026-12-22:
- Install on a clean Linux VPS from a link; the image is public once the repository is.
- One `tejente` command (shell, with subcommands) instead of a Makefile; four sprints.
- SMTP and onboarding are separate cases.
- An instance account is never a member of a network (`work_fc0f60b2-6fbd-4c46-a96d-2d947876b81b`).

Proposed by the planner and not objected (correct if wrong):
- The OpenRouter key is asked at install (today it does not start without it).
- Installation folder `/opt/tejente`.
- OAuth on for every network when there is mail: Claude and ChatGPT can only connect that way (case `case_27e76e13-fcb8-4505-a4e2-9aecbe6d4fdb`).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Unattended install in a clean container or VM ends healthy — CI.
- [x] A second run keeps `.env` byte for byte — test.
- [x] A tampered file is refused by checksum — test.
- [x] `config set` of each protected variable is refused; no command prints a secret — test.
- [x] With Resend `TEJENTE_OAUTH_NETWORKS` is `*`, without it is empty, and a value already set is kept — test.
- [ ] A person installs it on a real clean VPS with a domain and approves — the PR, with the output.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

And the shell tests, plus the install by hand on a VPS.

## Riesgos y límites

- The script runs as root on someone's server: ask before every system change.
- `releases/latest` only works without a token once the repository is public.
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
- Start: 2026-12-22T23:36:17+01:00
- Branch: sprint/sprint-094-install-script-and-command
- End: 2026-12-23T02:37:38+01:00

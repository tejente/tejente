---
id: SPRINT-171
title: tejente-fleet creates an instance on a server of your own
slug: fleet-own-server
status: running
priority: 44
created_at: 2026-12-29
depends_on: [SPRINT-169, SPRINT-170]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [fleet, shell, deploy]
---

# SPRINT-171 — tejente-fleet creates an instance on a server of your own

## Objetivo

With the address of a clean server and SSH, one command leaves Tejente working with its nightly backups, whatever the provider.

## Contexto

Read first `docs/fleet-design.md`: the whole design, the folder and the rules that hold in every sprint. Agreed with Ricardo in the chat of 2026-12-29; case `case_b8506647-c7de-431a-b8c2-207286184f04`, planning work `work_7b1c0a14-475c-4b6a-9f79-7cf32f6af628`. Code read at `dev` fb57627, not run.

- `install.sh --unattended --from <directory>` takes its answers from the environment (INS8, INS9) and leaves an existing installation as it is.
- `deploy/e2e_server.sh` gives a clean server in a container with its own Docker: here it needs SSH too.

## Alcance

### Dentro

- `create <name>` in an account of type `server`: asks the address and user of SSH, the domain, the e-mail of the administrator (the one of the account by default, saying that it is not the everyday one) and the OpenRouter key; shows everything and asks before starting.
- The host key is shown and confirmed the first time, and kept in `known_hosts`; a different one later stops everything.
- User `root`, or one with `sudo` that asks no password; otherwise it says what is missing before changing anything.
- Domain: it waits until the server itself resolves it to its address, says which record to create, and lets the user go on when there is a proxy in front.
- The files of the release are copied to the server and installed with `--from`: the version of the fleet is the one it installs. The secrets go in the standard input of SSH.
- A different administrator password for each instance, generated.
- A pair of recovery keys for each instance: the private one encrypted in the folder, the public one on the server.
- What is shown once: address, administrator, password and recovery key, asking to store them outside.
- `backup-schedule` set with the destinations of the account, with `<name>/` as prefix, and the first backup. A warning when destination and server are of the same provider, or when the user does not say which they are.
- The steps of the plan, recorded: run again, it goes on from where it was, and a finished instance changes nothing.
- `ssh <name>`. `list` asks each server for its version, health and last backup, with a time limit; one that does not answer is shown as such and does not stop the rest.

### Fuera

- Creating the server or its firewall. Hardening a server that is not ours: it says which ports have to be open.
- Mail: the guide says how to set it up with `tejente config`.

## Plan de implementación

Tests first in each step.

1. SSH: host key, user, copy and secrets by standard input.
2. `create`, step by step, with stand-ins that fail in each one.
3. Backups and recovery key.
4. `ssh` and `list`.
5. `deploy/fleet/fleet_e2e.sh`: the server in a container, SeaweedFS and a bare Git repository.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (chat): a server of the user's own is in the first version, for any provider; subdomain or domain of the client; an administrator account for each instance, with the same or another e-mail; a failed `create` goes on from its step and removes nothing; one recovery key for each instance; one OpenRouter key for each client.
- Settled while planning, not asked: it always installs the version of the fleet itself, which was tested with it.
- Settled while planning, not asked: the password is generated and not asked: a common one would open every instance.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] From a clean server to a sign-in as the administrator, with a first backup in the store, in one command — `deploy/fleet/fleet_e2e.sh`.
- [ ] Stopped after each step and run again, it ends well and installs once: same `.env`, byte for byte — tests, and one of the cuts in the e2e.
- [ ] No secret in arguments of the computer or of the server, in the folder, in its history or in the output, apart from the final showing — tests.
- [ ] A changed host key stops `create`, `ssh` and `list` for that instance — test.
- [ ] On a server with Tejente already installed and not in the folder, it stops and touches nothing — test.
- [ ] `list` with one server down shows the others and ends in a limited time — test.
- [ ] The backup of an instance opens with its recovery key and not with that of another — test.

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
deploy/fleet/fleet_e2e.sh
```

- One heavy command at a time on this machine, containers with limits of CPU and memory, and removed at the end.

## Riesgos y límites

- What runs on the computer follows the rules of portability of `docs/fleet-design.md`; it is tested on Linux only, and on macOS in SPRINT-174.
- What must not be touched: the questions and refusals of `install.sh`; what is missing there is added without changing them.
- The container of the test is privileged: it never gets the Docker socket of this machine.
- Certificates are not tested here (`http://localhost`): they are in SPRINT-174.
- Migrations, schema or public API changes: no.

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
- Start: 2026-12-30T14:33:51+01:00
- Branch: feat/tejente-fleet

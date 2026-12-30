---
id: SPRINT-173
title: tejente-fleet checks a backup and rebuilds an instance from it
slug: fleet-backup-restore
status: running
priority: 42
created_at: 2026-12-29
depends_on: [SPRINT-172]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [fleet, shell, backup]
---

# SPRINT-173 — tejente-fleet checks a backup and rebuilds an instance from it

## Objetivo

The administrator knows that the backups of a client open, and rebuilds the instance on a new server, also of another provider.

## Contexto

Read first `docs/fleet-design.md`: the whole design, the folder and the rules that hold in every sprint. Agreed with Ricardo in the chat of 2026-12-29; case `case_b8506647-c7de-431a-b8c2-207286184f04`, planning work `work_7b1c0a14-475c-4b6a-9f79-7cf32f6af628`. Code read at `dev` fb57627, not run.

- `install.sh --unattended` needs an administrator, a password and an OpenRouter key before there is anything to restore, and `restore` then replaces `.env` whole. The application starts with a key that does not work (`deploy/recovery_e2e.sh`).
- `tejente restore --yes <file>` checks the whole file first and refuses one of a newer version (INS14).
- The server cannot read the store nor open the backups: it is done on the computer of the administrator, with the credential that reads and the recovery key.

## Alcance

### Dentro

- `backup <name> [--download <directory>]`: makes one now with `backup-run`. The downloaded file is still encrypted, unless `--decrypt`, which says that it holds the keys.
- `verify <name>`: the last one of each destination: date, size, that it opens, that it has its members and that each checksum matches. It says how old it is, and fails over 48 hours.
- `create <name> --from-backup latest|<file>`: makes or takes the new server, installs, restores and goes on with the steps of `create`. It takes an instance of `archived/`, or one whose server no longer exists.
- Before restoring: the version of the backup against that of the fleet, refused when it is newer, saying which fleet it needs; and that the old server does not answer. If it does, it stops: two at once repeat mails and notices.
- The installation before the restore uses provisional values: the domain and administrator e-mail of the record, a random password and the fixed text `provisional-until-restore` as OpenRouter key. The user is not asked for them, and they are neither shown nor kept.
- At the end it says that the administrator, the password and the OpenRouter key are those of the backup, and it does not show a password. If it stops before the restore ends, it says that the instance is not usable yet and how to go on.
- After restoring: the domain, if it is another one, is changed with `tejente config set`; the nightly backups are set again with the same recovery key.
- The decrypted file only exists in a directory of mode 700 of the computer, and on the server while it is restored; it is removed at the end, also when it fails.
- `destroy` now opens the last backup before removing anything.

### Fuera

- `move`, with both servers alive. Scheduled checks. Choosing a date from a list: a file may be given.

## Plan de implementación

Tests first in each step.

1. `backup` and `verify`.
2. Refusals of `create --from-backup`.
3. Restore and later steps.
4. `destroy` with the check.
5. The whole loss and recovery in `fleet_e2e.sh`.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (chat): `verify` and `restore` in the first version; backups out of the provider to be able to change of provider.
- Settled while planning, not asked: restoring is an option of `create` and not a command of its own: a lost server, a removed instance and a move by hand are the same thing.
- Settled while planning, not asked: it never restores over a server that is alive: for that there is `ssh` and `tejente restore`.
- Ricardo, 2026-12-30 (chat): the values of the installation before the restore are provisional, and are never shown as the final ones.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Instance with a network, a claim, a document and a work; its server is destroyed; `create --from-backup latest` on another one: search answers, the document has its hash and the work its history — `deploy/fleet/fleet_e2e.sh`.
- [ ] The same with the instance in `archived/` and with the first destination down, from the second — test.
- [ ] With the old server answering, or with a backup of a newer version, it changes nothing — tests.
- [ ] `verify` fails with a file cut short, one of another key, one with a changed member and one of 3 days ago, each with its reason — tests.
- [ ] Nothing decrypted is left on the computer or on the server after ending well, failing or being killed by a signal — test.
- [ ] After restoring, the administrator signs in with the password of the backup and not with the provisional one, `.env` has no provisional value and the output shows none — e2e.
- [ ] Stopped between the installation and the restore, it says that the instance is not usable, and run again it restores — test.
- [ ] The night after restoring makes its backup in the same place, and it opens with the same recovery key — e2e.

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
deploy/fleet/fleet_e2e.sh
```

- One heavy command at a time on this machine, containers with limits of CPU and memory, and removed at the end.
- In the e2e, one server at a time: the first one is removed before making the second.

## Riesgos y límites

- What runs on the computer follows the rules of portability of `docs/fleet-design.md`; it is tested on Linux only, and on macOS in SPRINT-174.
- `restore` replaces data: only on a server that this same run has installed.
- An old server that is off and comes back would work at the same time as the new one: it is said at the end.
- What was written after the last backup is lost, and it says the date of that backup before asking.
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
- Start: 2026-12-30T19:42:55+01:00
- Branch: feat/tejente-fleet

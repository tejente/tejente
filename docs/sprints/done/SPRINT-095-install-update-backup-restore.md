---
id: SPRINT-095
title: tejente update, rollback, backup and restore
slug: install-update-backup-restore
status: done
priority: 33
created_at: 2026-12-22
depends_on: [SPRINT-094]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [deploy, shell, backup]
---

# SPRINT-095 — tejente update, rollback, backup and restore

## Objetivo

Updating never happens without a backup, and an installation can be rebuilt from a backup.

## Contexto

- Case `case_6c7523ba-11b5-45c5-b0ce-24972f4f9675`, planning work `work_2d183eb9-f187-4aa6-bd80-4e92625f21c1`. Code read at `dev` 6546fab.
- Data is in PostgreSQL and the `vault` volume, readable only with `TEJENTE_VAULT_KEY`; the role `tejente_app` is not in `pg_dump` and must exist before a restore.
- Migrations only expand within a release, so the previous image still runs on the newer schema.
- Older works: `work_69f4eb5f-6129-4216-b51b-4fb7859896a1` (backups), `work_261ceff1-09bc-440a-9144-d0c2aa357124` (one-line install).

## Alcance

### Dentro

- [x] `tejente backup`: database, vault and `.env` in one dated file readable only by its owner, saying that it contains the keys and that a copy on the same server dies with it.
- [x] `tejente restore <file>` on a clean installation, creating the role first; asks before replacing data.
- [x] `tejente update [version]`: backup, verify checksums, change version, wait for health; stops if the backup fails; refuses a downgrade.
- [x] `tejente rollback`: previous version; says when a restore is needed instead (more than one version back).
- [x] With `TEJENTE_VAULT_BACKEND=s3`, say that the bucket is not in the backup.
- [x] Guide: backup, restore, update, rollback.

### Fuera

- Scheduled backups, rotation, external destinations and notices in the panel (stay in `work_69f4eb5f`).

## Plan de implementación

1. A test that loses an installation and recovers it; see it fail.
2. Backup and restore.
3. Update and rollback.
4. Docs.

## Decisiones ya tomadas

User, 2026-12-22:
- Install on a clean Linux VPS from a link; the image is public once the repository is.
- One `tejente` command (shell, with subcommands) instead of a Makefile; four sprints.
- SMTP and onboarding are separate cases.

Proposed by the planner and not objected (correct if wrong):
- Manual backup and restore belong to this case; scheduled ones do not.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Create a network with a claim, a document in custody and a work; back up, destroy, restore on a clean one: search answers, the document hash matches, the work keeps its history — CI test.
- [x] An update with a forced backup failure leaves the previous version running — test.
- [x] Update to another tag and rollback keep the data — test.
- [ ] A person restores on a real VPS following the guide and approves — the PR.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

And the recovery test of `tejente/deploy/`.

## Riesgos y límites

- `restore` destroys data: confirm, and never run against an installation with data without asking.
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
- Start: 2026-12-23T11:33:03+01:00
- Branch: sprint/sprint-095-install-update-backup-restore
- Executor evidence (2026-12-23):
  - Scope: `deploy/tejente` (backup, restore, update, rollback), guide in `tejente/README.md`, INS13-INS17, ADR-110.
  - `shellcheck -x deploy/*.sh deploy/tejente`: clean. `deploy/tejente_test.sh`: 431 ok under dash and busybox
    sh. `install_test.sh`, `release_assets_test.sh`, `check_image_test.sh`, `previous_release_test.sh`: pass.
  - `deploy/recovery_e2e.sh`: all checks passed (recovery with search, document hash and work history; update
    with a backup that does not fit leaves v0.1.0 running; update to v0.2.0 and rollback keep the data). Against
    the `tejente` of `dev` it fails. It is a step of `install-smoke` in CI, which has not run on GitHub yet.
  - `deploy/install_e2e.sh`: all checks passed. `scripts/verify.sh`: all green (1194s).
    `member_tool_test.exs`: 11 passed.
  - Not met here: the restore on a real VPS, which a person does.
- Fix round 1 of 2 (2026-12-23), executor, on the independent review:
  - Blockers fixed in `deploy/tejente`: the files of `update` and `rollback` are staged and then renamed, and put
    back on a failure or signal; a closed pipe runs the cleanup; `rollback` is refused after skipped releases or a
    changed version; a second update before a healthy one keeps what to go back to.
  - Also: `restore` checks `.env` with compose first, says what it replaced, drops `previous/` when it starts to
    replace, never overwrites `.env.before-restore` and compares each checksum; a restarting application is
    stopped for a backup; `start`, `stop` and `restart` take the lock; the download path is tested.
  - Skipped releases are told by the version numbers only; a patch published in between is not seen (ADR-110).
  - `shellcheck -x`: clean. `deploy/tejente_test.sh`: 533 ok under dash and busybox sh; the other `*_test.sh`
    pass under both. The busybox of this machine runs its own `mv`, `cp` and `id` whatever `PATH` says, so those
    runs used a local wrapper that routes them to the stubs. CI does not run the tests under busybox.
  - `deploy/recovery_e2e.sh` and `deploy/install_e2e.sh`: all checks passed. `member_tool_test.exs`: 11 passed.
    `scripts/verify.sh` not repeated: only `deploy/`, the guide and docs changed. CI has not run on GitHub.
- Small fixes after the re-review (2026-12-23), executor: a signal while `backup` restarts the application no
  longer leaves it stopped; `update` clears the pending mark when that version is healthy; the unhealthy message
  says first what loses nothing; the restore steps and the guide say how to make a single server clean; no `.env`
  copy or `previous.new` stays after a signal; interrupted while the new version starts, it runs `up --detach`.
  `shellcheck -x`: clean. `tejente_test.sh`: 544 ok, `install_test.sh`: 107 ok (dash and busybox sh, the latter
  with the local wrapper). `recovery_e2e.sh`: all checks passed. The single-server steps were not run.
- PR: https://github.com/tejente/tejente/pull/46
- End: 2026-12-23T13:41:02+01:00
- Fix round 2 of 2 (2026-12-23), executor: `install-smoke` failed on GitHub in `deploy/tejente_test.sh`. Cause:
  two backups in the same second had the same name, and the second stopped with "exists already". The second one
  now gets `-2`, `-3`... A test with a stand-in `date` shows it. Also fixed: a secret could be echoed when typed
  as soon as its question showed (echo now goes off first), and two tests depended on the speed of the machine.
  `shellcheck -x`: clean. `tejente_test.sh`: 553 ok in five parallel dash runs, once with the clock frozen for the
  whole suite and once under busybox; `install_test.sh`: 107 ok. `recovery_e2e.sh` not repeated: nothing it runs
  changed beyond the backup name. CI has not run on these commits.
- Merge (2026-12-23): PR https://github.com/tejente/tejente/pull/46, commit 75ea839, CI green on c174481.
- Pending after the merge, by decision of the user (2026-12-23): the restore on a real VPS following the guide. Its
  acceptance criterion stays unticked until a person does it.

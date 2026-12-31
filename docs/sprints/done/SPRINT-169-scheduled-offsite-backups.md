---
id: SPRINT-169
title: tejente makes nightly encrypted backups in another place
slug: scheduled-offsite-backups
status: done
priority: 46
created_at: 2026-12-29
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [deploy, shell, backup]
---

# SPRINT-169 — tejente makes nightly encrypted backups in another place

## Objetivo

Any installation makes a backup every night, encrypts it and sends it to an S3-compatible store, and somebody finds out when it fails.

## Contexto

Read first `docs/fleet-design.md`: the whole design, the folder and the rules that hold in every sprint. Agreed with Ricardo in the chat of 2026-12-29; case `case_b8506647-c7de-431a-b8c2-207286184f04`, planning work `work_7b1c0a14-475c-4b6a-9f79-7cf32f6af628`. Code read at `dev` fb57627, not run.

- `tejente backup` (ADR-110, INS13) writes one file with the database, the files and `.env`, stops the application while it copies, and nothing schedules, rotates or sends it.
- `work_69f4eb5f-6129-4216-b51b-4fb7859896a1` (area `despliegue`) asks for scheduled backups, retention and an external destination. This covers them, but not its notice in the panel.
- The server of `deploy/e2e_server.sh` runs a script as its first process, not systemd: today no timer can run in it.
- `.env` reaches the application container whole (`env_file`): the credentials of the backups cannot live there.

## Alcance

### Dentro

- `tejente backup-schedule set`: hour (03:00 UTC by default, plus some random minutes), one or more destinations, public key of `age` and an optional address to notify. Values are asked on the terminal or read from standard input, never taken as arguments when they are secrets. `show` hides the secrets, `off` removes the schedule.
- Its configuration in `/opt/tejente/backup.conf`, mode 600, root only, outside `.env` and outside the file of the backup.
- A systemd timer and service, written by the command. Without systemd it refuses and says what to schedule by hand.
- `tejente backup-run`, which the timer calls: `tejente backup`, encrypt with `age` to the public key, upload with `rclone` as `<prefix>/tejente-backup-<UTC date>.tar.age`, and check what the store says it received when the credential allows it.
- Several destinations: one that fails does not stop the others, and the run counts as failed.
- `backup-run` writes in a directory of its own, `/opt/tejente/backups/nightly`, and keeps its last 3 there. It never removes anything outside it: those made by hand and by `update` are in `/opt/tejente/backups` with the same pattern of name. In the store it removes nothing: expiry is a rule of the bucket, and the guide says how to set it.
- `backup.status`: date, version, size and result by destination, with no secret, for `tejente status` and for the fleet.
- Notice: a request to the address when it goes well, and to the same address with `/fail` when it does not. A notice that fails does not change the result.
- `deploy/e2e_server.sh` gets an option to start the server with systemd as its first process; without it, the server is the one of today.
- `rclone` and `age` at a fixed version, for amd64 and arm64, checked against a checksum written in `tejente`.
- Guide (`docs/INSTALL.md`, `tejente/README.md`), `docs/SPEC.md` with the next free INS ids, its index, and the next free ADR.

### Fuera

- The notice in the panel of Tejente. Incremental backups. Restoring from the store by itself: `tejente restore` keeps taking a file.
- The bucket of an installation with `TEJENTE_VAULT_BACKEND=s3`: it is said, as today.

## Plan de implementación

Tests first in each step.

1. Configuration: write, show, remove; refusals.
2. Download and check of the two programs.
3. `backup-run`: encrypt, upload, keep 3, status and notice.
4. The timer, and the server with systemd in `deploy/e2e_server.sh`.
5. On a real server in a container with SeaweedFS, in `deploy/recovery_e2e.sh`.
6. Docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (chat): every night from the first version; to any S3, also of AWS or Google Cloud, so that they are not all with the same provider; encrypted so that the server can write them but not read them.
- Settled while planning, not asked: it goes in `tejente` and not in the fleet, so that whoever installs one server has it too.
- Settled while planning, not asked: 3 copies on the server, 03:00 UTC, and the notice as two addresses, which is what the usual services of this kind take.
- Ricardo, 2026-12-30 (chat): the nightly backups have their own directory, and the timer is tested with a real systemd.
- Ricardo, 2026-12-30 (chat, during the run): no container with systemd ever starts on a person's computer. A privileged one took the consoles of the machine, closed the desktop session twice and changed `kernel.sysrq` and `kernel.core_pattern`. The real timer is tested only in the disposable runner of CI, and its criterion stays open until there is a pull request; here the timer is tested with stand-ins and `backup-run` on the server without systemd.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A backup made by the timer, started by systemd in the server of the test and not by calling `backup-run`, downloaded and opened with the private key, restores on a clean server with its data — `deploy/recovery_e2e.sh`.
  - pending: CI. Not run with a real timer; here `recovery_e2e.sh` calls `backup-run` itself and restores that file: `ok   after restoring the backup of the night: search answers, the document has its hash and the work keeps its history`
- [x] With only what is on the server, the uploaded file cannot be opened — test that looks for a private key and tries.
  - `deploy/recovery_e2e.sh` (local, no systemd): `ok   no private key on the server, and neither age nor restore opens the file there`
- [x] The application container does not see any variable of `backup.conf` — e2e test.
  - `deploy/recovery_e2e.sh` (local, no systemd): `ok   no variable of backup.conf in a container, no secret in the journal, the output or backup.status`
- [x] No secret in the arguments of any program, in the output, in the journal or in `backup.status` — `deploy/tejente_test.sh`, with the recording stand-ins.
  - `deploy/tejente_test.sh` (exit 0, 1005 ok, 0 FAIL): `ok   not in any argument`, `ok     nor in backup.status`. In the journal of systemd: pending CI (never read here; locally the output of `backup-run` stands for it)
- [x] With the store down, with a wrong credential and with no room: the application is running again, the run fails, the notice is of failure and nothing half made is left — tests.
  - `deploy/recovery_e2e.sh` (local, no systemd): `ok   the store down: failed, told, the application runs, nothing half made` (and `a wrong credential`, `no room`); `deploy/tejente_test.sh` (exit 0, 1005 ok, 0 FAIL)
- [x] With two destinations and one down, the other has its file and the run is failed — test.
  - `deploy/recovery_e2e.sh` (local, no systemd): `ok   with one destination refused, the other has its file and the run is failed`; `deploy/tejente_test.sh` (exit 0, 1005 ok, 0 FAIL): `ok   one destination down: the run fails`
- [x] `deploy/install_e2e.sh` passes with the server without systemd, as before.
  - `deploy/install_e2e.sh` (exit 0): `== All checks passed`
- [x] A fourth run leaves 3 of its files, and those made by hand and by `update` are intact — test.
  - `deploy/recovery_e2e.sh` (local, no systemd): `ok   a fourth file leaves 3, and those made by hand and by update are intact`
- [x] A program whose checksum does not match is not run — test.
  - `deploy/tejente_test.sh` (exit 0, 1005 ok, 0 FAIL): `ok   a program that does not match its checksum is not run`
- [x] `tejente update` keeps the schedule and its configuration — `deploy/recovery_e2e.sh`.
  - `deploy/recovery_e2e.sh` (local, no systemd): `ok   backup.conf, the timer and the service as before` (the files only). That systemd keeps the timer enabled and active after the update: pending CI

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente
deploy/tejente_test.sh
deploy/install_test.sh
deploy/recovery_e2e.sh
```

- One heavy command at a time on this machine, containers with limits of CPU and memory, and removed at the end.

## Riesgos y límites

- What could break: `backup`, `update` and `restore`, which share the lock and the stopping of the application.
- `deploy/e2e_server.sh` refuses to start systemd outside GitHub Actions, before creating anything. In CI its image has no getty, `systemd-sysctl`, `systemd-udevd`, `systemd-modules-load` nor `systemd-logind`.
- The criterion of the timer is not ticked with a stand-in: it waits for CI.
- The application stops for a moment each night: the guide says so, and how to change the hour.
- A credential that can also delete lets whoever enters the server delete the copies: the guide asks for one that only writes, or for versions in the bucket.
- Only SeaweedFS is tested. The guide does not say that another store works until somebody tries it.
- Migrations, schema or public API changes: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-30T11:35:43+01:00
- Branch: feat/tejente-fleet
- Worktree:
- Executor agent:
- PR: one for the whole chain, from `feat/tejente-fleet` to `dev`, opened on 2026-12-31
- CI: not run; pending there: the real timer (criterion 1), the journal (4) and the timer enabled after an update (10)
- Review: 2 blockers (success told with the application down; an unfinished restore backed up as good), fixed in round 1 of 2; the orchestrator read the diff of the fixes
- Merge (commit): none
- End:
- Notes / blockers: `member_tool_test.exs` is run at the end of the chain. No systemd container on a person's computer (decision of 2026-12-30).
- End: 2026-12-30T13:22:54+01:00

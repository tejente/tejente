---
id: SPRINT-173
title: tejente-fleet checks a backup and rebuilds an instance from it
slug: fleet-backup-restore
status: done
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

- [x] Instance with a network, a claim, a document and a work; its server is destroyed; `create --from-backup latest` on another one: search answers, the document has its hash and the work its history — `deploy/fleet/fleet_e2e.sh`.
  - `deploy/fleet/fleet_e2e.sh`: `ok   after the loss: search answers, the document has its hash and the work keeps its history`, `== All checks passed`. The instance had been destroyed (so it came from `archived/`), its server removed with its volumes, and another clean one made.
- [x] The same with the instance in `archived/` and with the first destination down, from the second — test.
  - `deploy/fleet/fleet_test.sh`, a server of one's own: `ok   from the archive and the second destination: run again it restores`.
  - The same, DigitalOcean: `ok   after destroy, with the first destination down: restored, with exactly one droplet`. Until the first fix round this failed with "shop is being destroyed", and the evidence given before did not cover it.
- [x] With the old server answering, or with a backup of a newer version, it changes nothing — tests.
  - `fleet_test.sh`: `ok   an old server that answers: nothing is changed`, `ok   a backup of a newer version: nothing is changed`. With the check removed on a copy, 12 and 5 checks of the `restore` part fail.
- [x] `verify` fails with a file cut short, one of another key, one with a changed member and one of 3 days ago, each with its reason — tests.
  - `fleet_test.sh`: `ok   a file cut short: verify fails`, `ok   another key: verify fails`, `ok   changed: verify fails`, `ok   three days old: verify fails`, each followed by `ok     saying why`.
- [x] Nothing decrypted is left on the computer or on the server after ending well, failing or being killed by a signal — test.
  - `fleet_test.sh`: `ok   a restore: nothing is left in the temporary directory of the computer`, `ok   HUP: nothing is left in the temporary directory of the computer`, `ok     nothing decrypted stays on the server` (also INT, TERM and QUIT, a connection cut and a restore that fails). The signals are sent against the stand-in of the server, not a real one.
- [x] After restoring, the administrator signs in with the password of the backup and not with the provisional one, `.env` has no provisional value and the output shows none — e2e.
  - `fleet_e2e.sh`: `ok   signed in with the password of the backup and not with the provisional one`, `ok   no provisional value in .env, and nothing decrypted left on the server`, `ok   the output shows no password`.
- [x] Stopped between the installation and the restore, it says that the instance is not usable, and run again it restores — test.
  - `fleet_test.sh`: `ok     saying that the instance is not usable`, `ok   between the installation and the restore: run again it restores`.
- [x] The night after restoring makes its backup in the same place, and it opens with the same recovery key — e2e.
  - `fleet_e2e.sh`: `ok   made by hand with backup-run (no timer), in <prefix>/acme/, opened with the same recovery key`. `backup-run` was run by hand: no timer of systemd was tried, the server of the test has a stand-in of `systemctl`.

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

## Decisions taken while executing

Narrowest and most reversible option in each doubt.

- `create --from-backup` needs the record of the instance, in `instances/` or `archived/`, also when a file is given by
  hand: its recovery key is what proves whose backup it is. A file of an instance with no record is restored with
  `sudo tejente restore` on a server.
- A file given by hand has to be an encrypted backup; a plain tar is refused.
- `latest` is the newest name of all destinations. If that one does not pass the check in any of them, an older one is
  not taken by itself.
- A backup made with provisional values (an instance installed and never restored) is refused.
- The old server is taken as gone without asking only when DigitalOcean shows that its droplet does not exist and
  nothing answers with its host key. In every other case the user types `the old server is gone`.
- A droplet is restored in its own account of DigitalOcean; anything else asks which account.
- `verify` fails also for a date more than 5 minutes in the future, and looks at the date of the manifest and at that
  of the name.
- The `trap` of signals of `tejente-fleet` has `PIPE` now: with a closed terminal the shell died on its own next
  message and left its temporary files, the fleet key among them, and the lock. It is for every command.
- The three small things of the review of SPRINT-172 are in a commit of their own (0d80c6b).
- Fix round 1. An archived record at the step `destroying` is restored from the step before it; in `instances/` it is
  still a destroy half done.
- A restore that did not end and was archived is restored again from the account it came from, after looking at both
  servers. The server of that restore is refused while it answers, also to restore on it again.
- The record keeps the checksum and date of the backup sent (`restore_sha`, `restore_made`). If the server holds
  another, the run says so, records `restored` (what the server has) and stops; `create <name>` ends it. Refusing and
  leaving `pending` would leave no way to end it when the file is not at hand.
- The states of another account are kept as `archived/<name>/<server|dns>.<account>.tfstate`, a new name of the folder
  format. No command reads or removes them.
- `store_run` answers 97, not 4, when this computer lacks the credential: rclone uses 4.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR: one for the whole chain, from `feat/tejente-fleet` to `dev`, opened on 2026-12-31
- CI: not run (local chain); `fleet_test.sh` 1084 ok 0 FAIL with dash and with bash, repeated by the orchestrator
- Review: one blocker (a destroyed droplet could not be restored) and four other points, fixed in round 1; the diff of the fixes was read by the orchestrator, without a second reviewer
- Merge (commit): none
- End:
- Notes / blockers: not proved: real DigitalOcean, macOS, a systemd timer. `fleet_test.sh` takes about 385 s, over the 160 s asked: to be reduced in SPRINT-174
- Start: 2026-12-30T19:42:55+01:00
- Branch: feat/tejente-fleet
- End: 2026-12-30T21:53:11+01:00

---
id: SPRINT-101
title: "Fix: deleting a network leaves its files on the disk vault"
slug: fix-network-delete-leaves-disk-files
status: running
priority: 40
created_at: 2026-12-22
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [bug, vault, privacy]
---

# SPRINT-101 — Fix: deleting a network leaves its files on the disk vault

## Objetivo

On an installation with the files on disk (the default), deleting a network also removes its files, as TN10 says. Today the rows go and the encrypted files stay.

## Contexto

- Found while running SPRINT-089, by reading the code at `dev` 83e820b. Not reproduced on a release.
- `NetworkStatusSubscriber.deps/1` (`apps/tejente_knowledge/lib/tejente/knowledge/shared/infrastructure/network_status_subscriber.ex`) takes the vault from `Application.get_env(:tejente_knowledge, :vault)`.
- `config/runtime.exs` sets that key only inside `if settings.s3 do`. With `disk` it is nil and `PurgeNetwork` skips the vault with no error and no log.
- `delete_network_test.exs` passes because it gives the vault itself, so it does not see the configuration.
- Related: TN10, AD8 (`docs/SPEC.md`), ADR-031, ADR-102.

## Alcance

### Dentro

- [ ] `runtime.exs` sets the vault of the purge for both backends, the same module that `TejenteWeb.Composition` gets.
- [ ] A test that evaluates the production configuration, with `disk` and with `s3`, and checks that the subscriber gets the right vault.
- [ ] A test that delivers `NetworkDeleted` with that configuration and a real temporary folder: the folder of the network goes, uploads in parts included, and the one of another network stays.
- [ ] A purge with no vault in a release is not silent: it logs a warning with the network id.
- [ ] `docs/FILE_UPLOADS.md`: networks deleted before this fix may have left their folder, how to recognise it and how to remove it by hand.

### Fuera

- Removing by itself the folders that earlier deletions left: the command cannot tell a deleted network from a wrong database.
- The S3 vault, which already works.
- Backups of deleted networks.

## Plan de implementación

1. Tests of the configuration and of the event, seen red.
2. Move the setting out of the `if`, keeping what belongs only to S3 inside.
3. Warning, SPEC, guide.

## Decisiones ya tomadas

- The behaviour is the one of TN10: this restores it, it is not a new rule.
- Old folders are documented, not deleted.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] With `disk`, delivering `NetworkDeleted` leaves no file of the network, `.stage` included — test.
- [ ] The files of another network stay — same test.
- [ ] Delivering the event twice works — test.
- [ ] With `s3` nothing changes — existing tests and the configuration test.
- [ ] The configuration test fails when the setting goes back inside the `if` — mutation, output in the PR.

## Verificación

```bash
cd tejente
scripts/verify.sh
mix test --include outbox_e2e
```

By hand, on a disposable installation with `disk`: create a network, deposit a file, delete the network. Expected: its folder is gone.

## Riesgos y límites

- The purge removes a whole folder and cannot be undone: it must only touch the folder of the network of the event. Never try it on a real installation.
- After updating, a `NetworkDeleted` still waiting in the outbox removes its files, which is what was asked when it was deleted.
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
- Start: 2026-12-23T17:15:51+01:00
- Branch: sprint/sprint-101-fix-network-delete-leaves-disk-files

---
id: SPRINT-095
title: tejente update, rollback, backup and restore
slug: install-update-backup-restore
status: running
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

- [ ] `tejente backup`: database, vault and `.env` in one dated file readable only by its owner, saying that it contains the keys and that a copy on the same server dies with it.
- [ ] `tejente restore <file>` on a clean installation, creating the role first; asks before replacing data.
- [ ] `tejente update [version]`: backup, verify checksums, change version, wait for health; stops if the backup fails; refuses a downgrade.
- [ ] `tejente rollback`: previous version; says when a restore is needed instead (more than one version back).
- [ ] With `TEJENTE_VAULT_BACKEND=s3`, say that the bucket is not in the backup.
- [ ] Guide: backup, restore, update, rollback.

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

- [ ] Create a network with a claim, a document in custody and a work; back up, destroy, restore on a clean one: search answers, the document hash matches, the work keeps its history — CI test.
- [ ] An update with a forced backup failure leaves the previous version running — test.
- [ ] Update to another tag and rollback keep the data — test.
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

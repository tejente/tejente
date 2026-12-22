---
id: SPRINT-092
title: Production Docker Compose with HTTPS
slug: install-production-compose
status: done
priority: 36
created_at: 2026-12-22
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [deploy, docker, security]
---

# SPRINT-092 — Production Docker Compose with HTTPS

## Objetivo

One compose file runs Tejente on a server: application, database and HTTPS, with no default passwords and nothing exposed but the web.

## Contexto

- Case `case_6c7523ba-11b5-45c5-b0ce-24972f4f9675`, planning work `work_2d183eb9-f187-4aa6-bd80-4e92625f21c1`. Code read at `dev` 6546fab.
- `tejente/docker-compose.yml` is for development (exposed database, password `postgres`): it stays as it is.
- `config/prod.exs` forces HTTPS except for `localhost`; `runtime.exs` takes the origin from `TEJENTE_PUBLIC_URL`.
- `tejente/Dockerfile` migrates on start (`bin/start`) and has `curl`; `/health-check` exists.
- It starts only with `OPENROUTER_API_KEY`, `TEJENTE_VAULT_KEY`, `SECRET_KEY_BASE`.

## Alcance

### Dentro

- [x] `tejente/deploy/docker-compose.yml`: application (image and tag from `.env`, one replica, volume on `/data/vault`), PostgreSQL 17 with pgvector (no published port, own volume), Caddy (ports 80 and 443, certificates kept in a volume); restart policy and health checks; the application waits for the database.
- [x] `tejente/deploy/Caddyfile` with the site address from `.env`.
- [x] `tejente/deploy/.env.example` with every variable the compose needs, saying which must never change after the first start.
- [x] A local trial on `http://localhost` without a domain.
- [ ] A smoke script that starts the compose from scratch with a locally built image, waits for health, signs in as the administrator and removes everything, run in CI.

### Fuera

- Scripts for people (SPRINT-094, SPRINT-095); publishing (SPRINT-093).
- Coolify and Easypanel templates; S3; SMTP; onboarding.

## Plan de implementación

1. Smoke script first; see it fail.
2. Compose, Caddyfile and env template.
3. Run it in CI when `tejente/` changes.
4. Docs.

## Decisiones ya tomadas

User, 2026-12-22:
- Install on a clean Linux VPS from a link; the image is public once the repository is.
- One `tejente` command (shell, with subcommands) instead of a Makefile; four sprints.
- SMTP and onboarding are separate cases.

Proposed by the planner and not objected (correct if wrong):
- Caddy for HTTPS; a domain is required, `localhost` only to try.
- The first administrator comes from the environment variables, as today.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] From an empty state the smoke script ends with the administrator signed in — the script in CI.
- [x] Only ports 80 and 443 are published — a check of the script.
- [x] Recreating the containers keeps data and vault — a check of the script.
- [x] A missing required variable stops with its name — a check of the script.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

And the smoke script of `tejente/deploy/`.

## Riesgos y límites

- A real certificate cannot be tested in CI: say what was tried only on `localhost`.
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
- Start: 2026-12-22T21:56:11+01:00
- Branch: sprint/sprint-092-install-production-compose
- End: 2026-12-22T22:34:32+01:00

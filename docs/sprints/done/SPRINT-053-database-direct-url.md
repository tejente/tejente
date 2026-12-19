---
id: SPRINT-053
title: Conexión directa a Postgres para LISTEN y migraciones (DATABASE_DIRECT_URL)
slug: database-direct-url
status: done
priority: 97
created_at: 2026-12-19
depends_on: [SPRINT-050, SPRINT-051, SPRINT-052]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [infra, database]
---

# SPRINT-053 — Conexión directa a Postgres para LISTEN y migraciones (DATABASE_DIRECT_URL)

## Objetivo

Los `LISTEN` y las migraciones usan `DATABASE_DIRECT_URL`, para que `DATABASE_URL` pueda apuntar después a PgBouncer en modo `transaction` (SPRINT-056).

## Contexto

`LISTEN` no funciona por un pool `transaction` y `EventBus.Release` toma un advisory lock de sesión al migrar. Hoy ambos siguen a `DATABASE_URL`. Plan: `tejente/docs/plans/2026-12-19-connection-budget.md`.

## Alcance

### Dentro

- Variable nueva `DATABASE_DIRECT_URL` (conexión directa; si falta, se usa `DATABASE_URL`), leída en `config/runtime.exs` y usada por:
  - los tres `Postgrex.Notifications` (`event_bus/notifier.ex`, `knowledge/shared/infrastructure/event_notifier.ex`, `knowledge/infrastructure/pending_trays/listener.ex`);
  - las migraciones (`EventBus.Release`, `migrate` y `rollback`, vía `rel/overlays/bin/migrate`).
- `scripts/coolify_env.sh` pone la URL interna de Postgres en `DATABASE_DIRECT_URL` y no devuelve `DATABASE_URL` al Postgres directo cuando ya apunta a PgBouncer; `.env.example` documenta la variable (sin secretos).

### Fuera

- El servicio PgBouncer, Coolify y cualquier despliegue (SPRINT-056).

## Plan de implementación

1. Configuración y uso de `DATABASE_DIRECT_URL` con tests.
2. `coolify_env.sh` y `.env.example`.
3. `scripts/verify.sh` en verde.

## Decisiones ya tomadas

- `LISTEN` y las migraciones van directas a Postgres por `DATABASE_DIRECT_URL` (Ricardo, 2026-12-19).
- SPRINT-053 queda solo con el código; lo de Coolify es SPRINT-056 (Ricardo, 2026-12-19).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Con `DATABASE_DIRECT_URL` definida, los tres listeners y las migraciones se conectan a esa URL; sin ella, a `DATABASE_URL` — test y/o `pg_stat_activity` en local.
- [ ] `coolify_env.sh` no sobrescribe un `DATABASE_URL` que ya apunta a PgBouncer — prueba sin enviar nada a Coolify.
- [ ] `.env.example` documenta `DATABASE_DIRECT_URL`.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

## Riesgos y límites

- 🟡 Toca el arranque del release y la migración: probar sobre un release local.
- No tocar Coolify, producción ni secretos.
- Sin migraciones de esquema; rollback: revertir la PR.

## Registro de ejecución

> Esta sección la rellena el orquestador, no quien escribe el sprint.

- Inicio:
- Rama:
- Worktree:
- Agente ejecutor:
- PR:
- CI:
- Revisión:
- Merge (commit):
- Fin:
- Notas / bloqueos:
- Start: 2026-12-19T08:30:52+01:00
- Branch: sprint/sprint-053-database-direct-url
- PR: PR 71
- Merge (commit): b663766
- End: 2026-12-19T09:08:37+01:00

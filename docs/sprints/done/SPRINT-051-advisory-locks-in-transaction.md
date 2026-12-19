---
id: SPRINT-051
title: Locks del scheduler y del expiry ticker en transacción (pg_try_advisory_xact_lock)
slug: advisory-locks-in-transaction
status: done
priority: 99
created_at: 2026-12-19
depends_on: [SPRINT-050]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [infra, database]
---

# SPRINT-051 — Locks del scheduler y del expiry ticker en transacción (pg_try_advisory_xact_lock)

## Objetivo

El scheduler de `knowledge` y el ticker de caducidad de `networks` toman su advisory lock con `pg_try_advisory_xact_lock` dentro de una transacción, de modo que no dependen de una conexión de sesión y pueden vivir detrás de PgBouncer en modo `transaction`.

## Contexto

PgBouncer en `transaction` pooling no garantiza que la misma conexión de Postgres atienda dos statements; un `pg_try_advisory_lock` de sesión y su `pg_advisory_unlock` pueden ir a conexiones distintas. `EctoUnitOfWork` y `pending/infrastructure/ecto_tray_store.ex` ya usan `pg_advisory_xact_lock`.

- `apps/knowledge/lib/knowledge/infrastructure/scheduler.ex:74-93` — `Repo.checkout` + `pg_try_advisory_lock` / `pg_advisory_unlock`.
- `apps/networks/lib/networks/memberships/infrastructure/expiry_ticker.ex:29-83` — mismo patrón.
- Tests con el holder de sesión: `apps/knowledge/test/knowledge/scheduler_test.exs:113-137`, `apps/knowledge/test/knowledge/scheduler_jobs_test.exs:23-40`, `apps/networks/test/networks/postgres/expiry_ticker_test.exs:85-140` (`advisory_locks/1` consulta `pg_locks`).
- Plan: `tejente/docs/plans/2026-12-19-connection-budget.md` (Fase B).

## Alcance

### Dentro

- `Scheduler.tick/2`: `Repo.transaction(fn -> pg_try_advisory_xact_lock(...) ... run ... end)`; el lock se libera al commit (semántica nueva documentada en el moduledoc).
- `ExpiryTicker.tick/0`: igual.
- Reescribir los holders de los tests para mantener una transacción abierta con el lock xact (no una sesión con `pg_advisory_lock`).
- Comprobar con `grep` que no queda ningún `pg_try_advisory_lock`/`pg_advisory_unlock` en `apps/*/lib`.

### Fuera

- PgBouncer (SPRINT-053); cambios en `EctoUnitOfWork` o en `ecto_tray_store.ex` (ya son xact).

## Plan de implementación

1. `Scheduler.tick/2` a transacción + xact lock; test de "otro nodo tiene el lock, este saltea el tick" reescrito con holder en transacción.
2. `ExpiryTicker.tick/0` a transacción + xact lock; mismo test.
3. Verificar que el unlock implícito se suelta al commit y que una excepción dentro del tick no deja el lock.
4. `scripts/verify.sh` en verde.

## Decisiones ya tomadas

- `pool_mode = transaction` de PgBouncer (Ricardo, 2026-12-19): los locks de sesión pasan a xact.
- El lock se libera al terminar la transacción del tick; un segundo nodo puede entrar entre transacciones (antes esperaba a que el primero hiciera unlock). Es asumible: los ticks son idempotentes por diseño (re-ejecutables, re-verifican cada elemento).
- Excepción al criterio 3 (Ricardo, 2026-12-19): se excluye `apps/event_bus/lib/event_bus/release.ex`; su lock de sesión es el de las migraciones (SPRINT-050), que van directas a Postgres y no por PgBouncer en `transaction`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Un nodo que no obtiene el lock saltea el tick (`%{status: :locked}`) — tests reescritos en verde.
- [ ] Tras un tick (éxito o excepción), no queda ningún advisory lock del proceso en `pg_locks` — test.
- [ ] `grep -rn "pg_try_advisory_lock\|pg_advisory_unlock" apps/*/lib` no devuelve nada.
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

- 🔴 Cambia la semántica del lock (se libera al commit y no al final del tick). Con el tick largo, otro nodo puede entrar entre transacciones. Mitigación: los procesos son idempotentes y re-verifican cada elemento; documentarlo en el moduledoc.
- No tocar `EctoUnitOfWork` ni `ecto_tray_store.ex` (ya xact).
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
- Start: 2026-12-19T05:15:37+01:00
- Branch: sprint/sprint-051-advisory-locks-in-transaction
- PR: PR 69
- Merge (commit): 25c0369
- End: 2026-12-19T07:26:01+01:00

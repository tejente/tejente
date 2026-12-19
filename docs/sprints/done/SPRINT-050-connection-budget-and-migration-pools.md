---
id: SPRINT-050
title: Presupuesto de conexiones del release y migración sin pools
slug: connection-budget-and-migration-pools
status: done
priority: 100
created_at: 2026-12-19
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [infra, database]
---

# SPRINT-050 — Presupuesto de conexiones del release y migración sin pools

## Objetivo

El release declara su presupuesto de conexiones (`TEJENTE_POOL_BUDGET` y el reparto por app) y lo valida al arrancar, y el VM de migración no arranca los pools de los tres repos.

## Contexto

Cada repo de cada nodo abre 10 conexiones (`POOL_SIZE`, default 10 en `config/runtime.exs`): 30 en reposo. Un deploy de Coolify multiplica el pico: la réplica nueva arranca junto a la vieja (60 conexiones) y `rel/overlays/bin/migrate` levanta el VM completo con sus 3 pools (+30) al hacer `eval`. El Postgres de Coolify no fija `max_connections` (100 por defecto).

Plan y decisiones: `tejente/docs/plans/2026-12-19-connection-budget.md`. ADR-075 (a escribir en `docs/DECISIONS.md` dentro de este sprint).

- Archivos: `config/runtime.exs` (líneas ~100-130), `rel/overlays/bin/migrate`, `apps/event_bus/lib/event_bus/release.ex`, `config/test.exs` (línea 31), `scripts/coolify_env.sh`, `.env.example`.
- Decisión ya tomada (Ricardo, 2026-12-19): híbrido PgBouncer + presupuesto explícito; este sprint es la fase de presupuesto en código.

## Alcance

### Dentro

- `TEJENTE_POOL_BUDGET` (total del proceso) y `TEJENTE_POOL_KNOWLEDGE`, `TEJENTE_POOL_NETWORKS`, `TEJENTE_POOL_ACCOUNTS` (reparto). Defaults derivados de una sola función (no tres números sueltos); si la suma supera el presupuesto, `raise` con mensaje claro.
- `TEJENTE_DB_MAX_CONNECTIONS` (opcional) y `TEJENTE_DEPLOY_OVERLAP` (default 1): si está definido, validar `budget * (1 + overlap) <= max_connections` al arrancar; si no, log de aviso con los nombres de las variables.
- `TEJENTE_START_POOLS=0`: `runtime.exs` lo lee; los repos no se arrancan como children (para el VM de migración).
- `rel/overlays/bin/migrate`: exporta `TEJENTE_START_POOLS=0`; `EventBus.Release.migrate/0` usa `Ecto.Migrator.with_repo(repo, ..., pool_size: 1)` por repo.
- `config/test.exs`: el pool de test sale de la misma función con el `max_connections` del servidor de test; retirar el mapa fijo `%{networks: 8, knowledge: 20, accounts: 10, event_bus: 5}`.
- `scripts/coolify_env.sh` sube las variables nuevas (nombres); `.env.example` las documenta con ejemplo (sin secretos).
- ADR-075 en `tejente/docs/DECISIONS.md`.

### Fuera

- PgBouncer en Coolify (SPRINT-053).
- Locks xact en scheduler y expiry ticker (SPRINT-051).
- `prepare: :unnamed` en los repos (SPRINT-052).
- Cambiar el CI (SPRINT-054); cambiar el número de particiones de `verify.sh` (decisión aparte, rama `chore/verify-partitions-tree`).

## Plan de implementación

1. Función única de defaults del presupuesto + validación en `config/runtime.exs`; tests de la función (unit pura, sin BD).
2. `TEJENTE_START_POOLS=0` y `rel/overlays/bin/migrate` con `pool_size: 1`.
3. `config/test.exs` derivado de la misma función.
4. `scripts/coolify_env.sh`, `.env.example`, ADR-075.
5. `scripts/verify.sh` en verde.

## Decisiones ya tomadas

- Híbrido: PgBouncer dueño de Postgres, presupuesto explícito en el release (Ricardo, 2026-12-19).
- El repo único compartido en `shared` queda descartado (evaluado: rompe migraciones por contexto, boundary y RLS, y no planifica).
- `POOL_SIZE` deja de ser la variable de prod; el reparto es por app.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `TEJENTE_POOL_KNOWLEDGE=20` con `TEJENTE_POOL_BUDGET=10` produce un error de arranque con un mensaje que nombra la variable — test.
- [ ] Con `TEJENTE_START_POOLS=0`, ningún `Repo` queda arrancado (`Application.get_env(app, :ecto_repos)` vacío / `Repo.config()` no disponible) — comando + salida.
- [ ] `rel/overlays/bin/migrate` contra una base vacía migra los tres contextos sin abrir más de 1 conexión por repo — `pg_stat_activity` durante la migración.
- [ ] `config/test.exs` ya no tiene el mapa fijo de `pool_size`; los pools salen de la función del presupuesto.
- [ ] ADR-075 escrito en `tejente/docs/DECISIONS.md`.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Prueba de comportamiento: arrancar el release con `TEJENTE_START_POOLS=0` y ejecutar `./migrate`; contar conexiones con `SELECT count(*) FROM pg_stat_activity WHERE datname = 'tejente'` desde otra sesión. Esperado: 1 conexión por repo durante la migración, ninguna después.

## Riesgos y límites

- Toca el arranque del release; el `runtime.exs` no se ejecuta en los tests: validar con `MIX_ENV=prod`/release y con el comando de `pg_stat_activity`.
- No tocar producción, secretos ni `DATABASE_URL` de Coolify en este sprint.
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
- Start: 2026-12-19T04:47:04+01:00
- Branch: sprint/sprint-050-connection-budget-and-migration-pools
- PR: PR 68
- Merge (commit): 77d40c5
- End: 2026-12-19T05:15:34+01:00

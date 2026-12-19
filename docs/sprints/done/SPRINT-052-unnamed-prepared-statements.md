---
id: SPRINT-052
title: "Sentencias preparadas sin nombre (prepare: :unnamed) en los tres repos"
slug: unnamed-prepared-statements
status: done
priority: 98
created_at: 2026-12-19
depends_on: [SPRINT-051]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [infra, database]
---

# SPRINT-052 — Sentencias preparadas sin nombre (prepare: :unnamed) en los tres repos

## Objetivo

Las queries de los tres repos de Postgres usan sentencias preparadas sin nombre (`prepare: :unnamed`), condiciones para PgBouncer en modo `transaction`.

## Contexto

Con `transaction` pooling, una sentencia preparada con nombre (`PREPARE`) no sobrevive a que el statement siguiente vaya a otra conexión de Postgres. Postgrex/Ecto leen `:prepare` por operación (`deps/ecto_sql/lib/ecto/adapters/postgres.ex:165,192`), no por configuración de repo.

- Repos: `apps/knowledge/lib/knowledge/shared/infrastructure/repo.ex`, `apps/accounts/lib/accounts/shared/infrastructure/repo.ex`, `apps/networks/lib/networks/shared/infrastructure/repo.ex`.
- Plan: `tejente/docs/plans/2026-12-19-connection-budget.md` (Fase C, "open point 1").
- Decisión: wrapper por repo (un punto por repo, no `prepare: :unnamed` en cada llamada).

## Alcance

### Dentro

- Wrapper por repo que pase `prepare: :unnamed` a las operaciones de Ecto (cubre `all/get/insert/update/delete` y los `execute` de `Sql`).
- Test que comprueba que una query con el wrapper usa el nombre `""` (no un nombre `ecto_...`).
- `TenantGuard.prepare_query/3` del repo de `knowledge` sigue funcionando con el wrapper.

### Fuera

- PgBouncer (SPRINT-053); cambiar el adaptador de Ecto; `Repo.query!` de SQL plano (Postgrex `query` ya va sin nombre).

## Plan de implementación

1. Wrapper de repo (módulo compartido o `defoverridable`) y aplicación en los tres repos.
2. Test de nombre de sentencia.
3. `scripts/verify.sh` en verde.

## Decisiones ya tomadas

- Wrapper por repo (Ricardo, 2026-12-19), no tocar cada llamada.
- Se aplica a los tres repos de Postgres; `EventBus.TestRepo` (solo test) no se toca.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Una query a través de cada repo usa nombre de sentencia vacío — test.
- [ ] `TenantGuard` sigue rechazando una query sin filtro de red — test existente en verde.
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

- 🟡 Ecto no tiene `:prepare` a nivel de repo: el wrapper debe cubrir todas las operaciones y los `Sql.run/rows` que pasan por el repo.
- Sin migraciones; rollback: revertir la PR.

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
- Start: 2026-12-19T07:26:04+01:00
- Branch: sprint/sprint-052-unnamed-prepared-statements
- PR: PR 70
- Merge (commit): d05a00a
- End: 2026-12-19T07:53:59+01:00

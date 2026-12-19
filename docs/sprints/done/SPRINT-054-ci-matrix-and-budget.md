---
id: SPRINT-054
title: "CI alineado: matriz de particiones y presupuesto de conexiones"
slug: ci-matrix-and-budget
status: done
priority: 96
created_at: 2026-12-19
depends_on: [SPRINT-050]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [ci, tests]
---

# SPRINT-054 — CI alineado: matriz de particiones y presupuesto de conexiones

## Objetivo

El CI usa la misma regla de presupuesto que local: el Postgres de GitHub (100 conexiones por defecto) y la suite web repartida en una matriz de jobs con su propia base, en vez de un solo proceso.

## Contexto

`.github/workflows/elixir-ci.yml` corre `mix test --include outbox_e2e` en un único proceso (el job más lento), mientras `verify.sh` ya particiona. Desde SPRINT-050 los pools salen de una función con el `max_connections` del entorno.

- `.github/workflows/elixir-ci.yml` (job `test`).
- `tejente/scripts/verify.sh` (hardcode `43`/`290` de la puerta de conexiones, rama `chore/verify-partitions-tree`).
- `tejente/config/test.exs`.

## Alcance

### Dentro

- Job de tests web en matriz (N particiones, una por job) con `TEST_DB_SUFFIX`/`MIX_TEST_PARTITION` y su base; N derivado del presupuesto y de `max_connections` (100 en GitHub).
- `verify.sh`: quitar el hardcode `43`/`290`, usar la función del presupuesto (sprint 050).
- Subir `max_connections` del servicio de CI si hace falta, documentado.

### Fuera

- Optimizar el número de particiones por coste (rama `chore/verify-partitions-tree`); hacer depender el CI de PgBouncer.

## Plan de implementación

1. Función única del presupuesto usada por CI y verify.
2. Matriz en el workflow + servicio Postgres por job.
3. Verificar tiempo del job y que la suma de pools ≤ 100.

## Decisiones ya tomadas

- La misma regla para test, CI y prod (Ricardo, 2026-12-19).
- N de la matriz se decide con el límite real del servicio de CI.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] En un PR de prueba, los jobs de la matriz pasan en verde con su base — enlace al run.
- [ ] `verify.sh` no contiene el número `43` ni `290` — grep.
- [ ] La suma de pools por job ≤ `max_connections` del servicio de CI — log del run.

## Verificación

```bash
cd tejente
mix format --check-formatted
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
gh run watch $(gh run list --workflow "Elixir CI" --limit 1 --json databaseId -q '.[0].databaseId')
```

## Riesgos y límites

- 🟡 El CI de 100 conexiones es el límite real; una matriz demasiado ancha lo agota.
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
- Start: 2026-12-19T09:08:40+01:00
- Branch: sprint/sprint-054-ci-matrix-and-budget
- PR: PR 72
- Merge (commit): 673c642
- End: 2026-12-19T09:39:31+01:00

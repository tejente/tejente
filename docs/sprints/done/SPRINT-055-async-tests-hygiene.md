---
id: SPRINT-055
title: "Higiene de tests: los ficheros async sin conexiones reales de knowledge"
slug: async-tests-hygiene
status: done
priority: 95
created_at: 2026-12-19
depends_on: [SPRINT-051]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [tests]
---

# SPRINT-055 — Higiene de tests: los ficheros async sin conexiones reales de knowledge

## Objetivo

Los cuatro ficheros `async: false` de `knowledge` que no usan `real_connections()` pasan a `async: true`, moviendo su estado global a dobles por test de `Knowledge.Test.InMemory`.

## Contexto

- `apps/knowledge/test/knowledge/open_router_decisions_test.exs`
- `apps/knowledge/test/knowledge/adapters_test.exs`
- `apps/knowledge/test/knowledge/open_router_test.exs`
- `apps/knowledge/test/knowledge/deps_test.exs`

Los 30 restantes `async: false` de `knowledge` usan conexiones reales (`postgres/`) y no se tocan.

## Alcance

### Dentro

- Mover el estado compartido (`Application.put_env`, `:persistent_term` o lo que sea) a `Knowledge.Test.InMemory` por test.
- `async: true` en los cuatro ficheros.

### Fuera

- Los `postgres/`; `ConnCase`; cambios de código de producción.

## Plan de implementación

1. Identificar el estado compartido de cada fichero.
2. Pasarlo a dobles por test.
3. Cambiar `async: true` y verificar en `verify.sh`.

## Decisiones ya tomadas

- Sólo cosmético: no mueve el techo, se hace si hay hueco.

- Excepción al criterio 1 (Ricardo, 2026-12-19): se aceptan 3 de 4. `deps_test.exs` sigue `async: false` porque escribe `:knowledge, :overrides`, que leen otros tests vía `Deps.default_config/0`; cambiarlo exige tocar producción. El estado compartido de los otros tres no pasa a `InMemory`: los adaptadores reales leen el env de la aplicación, así que se aíslan con `group:`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Los cuatro ficheros tienen `async: true` — grep.
- [ ] `scripts/verify.sh` en verde, sin flakiness en dos ejecuciones.

## Verificación

```bash
cd tejente
scripts/verify.sh
MIX_ENV=test mix test apps/knowledge/test/knowledge/open_router_decisions_test.exs apps/knowledge/test/knowledge/adapters_test.exs apps/knowledge/test/knowledge/open_router_test.exs apps/knowledge/test/knowledge/deps_test.exs
```

## Riesgos y límites

- 🟢 Bajo; no toca producción ni el techo.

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
- Start: 2026-12-19T09:39:34+01:00
- Branch: sprint/sprint-055-async-tests-hygiene
- PR: PR 73
- Merge (commit): 774c0a2
- End: 2026-12-19T10:06:44+01:00

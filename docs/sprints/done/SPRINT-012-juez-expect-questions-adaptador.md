---
id: SPRINT-012
title: "Juez sí/no de expect_questions: adaptador OpenRouter decisions, caché y coste"
slug: juez-expect-questions-adaptador
status: done
priority: 49
created_at: 2026-12-17
depends_on: [SPRINT-011]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, gaps, expect_questions, openrouter]
---

# SPRINT-012 — Juez sí/no de expect_questions: adaptador OpenRouter decisions, caché y coste

## Objetivo

El juez de `expect_questions` usa de verdad el endpoint de decisiones de OpenRouter con `liquid/d1.3`, cachea cada veredicto por pregunta, versión de claim y modelo, y registra el coste de cada juicio; una batería con los 15 casos reales pasa con un juez en memoria.

## Contexto

Plan: `tejente/docs/plans/2026-12-16-expect-questions-judge.md` (fases 3 y 4). Work: `work_17de49ca-4324-44cd-9c0a-26b968c1ec17`. Requiere el puerto y la selección de SPRINT-011.

- Endpoint: `POST https://openrouter.ai/api/v1/decisions`, pregunta `type: "noul"`; respuesta `answers.<clave>.noul` y `confidence`. La documentación (https://openrouter.ai/docs/guides/features/decisions y la referencia `.../api-reference/decisions/submit-a-decisions-request.md`) no se leyó entera: contrasta parámetros y errores antes de programar y anota en el plan cualquier diferencia.
- Reutilizar `Knowledge.Shared.Infrastructure.OpenRouter.post/5` (reintentos, zero-retention, medición ADR-048) y el patrón de `EctoQuestionCache` y de los tests del embedder (`post:` inyectado).

## Alcance

### Dentro

- Adaptador `OpenRouterDecisions` del puerto `AnswerJudge`; `kind("/decisions") → "decision"`; operación `judge_answer`.
- Config `judge_model` con valor por defecto `liquid/d1.3`; nunca enviar `reference_date`.
- Tabla `knowledge.answer_verdicts` (expand, `network_id` primero), su adaptador Ecto y la caché en el uso del juez (GP11); `migrations.lock`.
- GP12: coste, tokens, actor y área en el registro de uso.
- AD6 con tests por el hook `post:`.
- Batería con los 15 casos reales (2 de `coordinacion` del 2026-12-15 y 13 de `contexto` del 2026-12-16, reconstruidos como fixtures) más preguntas de control que sí tienen claim específica; corre con el juez en memoria en CI.
- ADR-055, SPEC (GP11, GP12, AD6) y `docs/CONTEXT_MAP.md`.

### Fuera

- Llamadas reales al endpoint desde el ejecutor o CI: ninguna, y nunca con claves reales.
- Elegir o cambiar el modelo con medidas reales: lo hace Ricardo a mano en una red desechable, no la de Laura.
- Paralelismo de los juicios y cambios en `search`.

## Plan de implementación

1. Tests AD6 con `post:` inyectado (éxito `noul`, rechazo, tipo inesperado, 429 con reintento, clave no filtrada).
2. `OpenRouterDecisions` y `kind/1`.
3. Migración `answer_verdicts`, `EctoAnswerVerdicts`, caché; tests GP11 (misma pregunta+versión+modelo no llama; nueva versión o modelo sí).
4. Medición GP12 con test sobre el registro de uso.
5. Fixtures y batería de los 15 casos con controles.
6. ADR-055, SPEC, CONTEXT_MAP; `mix ddd.check_migrations --lock` tras revisar.

## Decisiones ya tomadas

- Modelo por defecto `liquid/d1.3`; si no existe en la lista de modelos de decisiones, el adaptador falla cerrado y se avisa, no se cambia solo.
- La caché guarda `score` y `confidence`, no texto del modelo (no lo hay).
- El juicio ocurre fuera de transacciones con locks (regla 8 de CLAUDE.md).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] AD6: el adaptador manda la claim como `state` y la pregunta como instrucción a un proveedor zero-retention, reintenta 429/5xx, no reintenta rechazos y convierte todo lo que no sea `noul` en error — tests con `post:`.
- [ ] GP11: repetir la misma declaración no llama al juez; otra versión de claim u otro modelo sí — test.
- [ ] GP12: cada juicio queda en el registro de uso con operación `judge_answer`, coste, actor y área — test.
- [ ] Batería: ninguna de las 15 preguntas reales sale `answered` por una claim genérica y los controles con claim específica siguen `answered` — test de la batería.
- [ ] La migración es solo expansión y `mix ddd.check_migrations` pasa.
- [ ] `scripts/verify.sh` termina con `verify: all green`.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

Comprobación manual de Ricardo tras el merge (no la hace el ejecutor): pasar los 15 casos por `liquid/d1.3` en una red o área desechable, anotar coste y latencia, ajustar `judge_threshold`.

## Riesgos y límites

- Dependencia de red nueva en una ruta de escritura: más lentitud o más huecos si el juez falla (aceptado, falla cerrado).
- Endpoint joven y `d1.3` sin confirmar en la documentación leída.
- No tocar la red de Laura, producción, secretos ni despliegue.
- Migración nueva: tabla nueva sin backfill; se revierte borrando la tabla en un release posterior.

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
- Inicio: 2026-12-17T05:22:12+01:00
- Rama: sprint/sprint-012-juez-expect-questions-adaptador
- PR: PR 23
- Fin: 2026-12-17T05:33:20+01:00

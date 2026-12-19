---
id: SPRINT-011
title: "Juez sí/no de expect_questions: puerto AnswerJudge y selección de candidatas"
slug: juez-expect-questions-seleccion
status: done
priority: 50
created_at: 2026-12-17
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, gaps, expect_questions]
---

# SPRINT-011 — Juez sí/no de expect_questions: puerto AnswerJudge y selección de candidatas

## Objetivo

`expect_questions` solo da una pregunta por `answered` si un juez (puerto `AnswerJudge`) dice que una claim candidata la responde; hablar del mismo tema ya no basta. En este sprint el juez es un adaptador en memoria para tests, y sin juez configurado nunca hay `answered`.

## Contexto

Plan aprobado en `tejente/docs/plans/2026-12-16-expect-questions-judge.md` (léelo entero, es la fuente). Work de la red: `work_17de49ca-4324-44cd-9c0a-26b968c1ec17`.

- Causa: `Answers.answering_claim/4` (`apps/knowledge/lib/knowledge/shared/application/answers.ex`) acepta la primera claim con score `>= answer_threshold` (0.5); se usa en `ExpectQuestions.declare/5` y en `search`.
- Decisión previa: `search` no cambia. Reglas de `tejente/CLAUDE.md` (boundary, test primero, nada externo con una transacción abierta).

## Alcance

### Dentro

- Puerto `AnswerJudge` (dominio, sin Ecto ni HTTP) con `judge(scope, question, claim)` según el plan, y su campo en `Deps`.
- `Answers.judged_claim/4`: candidatas activas y visibles con score `>= candidate_threshold`, máximo 3, el juez decide; devuelve la primera aceptada con su veredicto, o `nil`.
- `ExpectQuestions.declare/5` usa `judged_claim`; cada `answered` lleva `score`, `confidence`, `judged_by` y `threshold`.
- Config `candidate_threshold`, `candidate_margin`, `judge_threshold` (0.8) con los valores del plan.
- Juez en memoria para tests y un adaptador `NoJudge` (siempre «no responde») como valor por defecto hasta el sprint siguiente.
- Texto de `Hints` y `Help.Catalog` actualizado para el nuevo `answered`.
- Requisitos GP7–GP10 añadidos a `docs/SPEC.md` con sus tests.

### Fuera

- Adaptador HTTP de OpenRouter, caché de veredictos, migración y medición de coste (SPRINT-012).
- Cualquier cambio en `search` o en `answer_threshold`.
- Ejecutar juicios en paralelo (otro work).

## Plan de implementación

1. Tests rojos GP7, GP9 y GP10 con un `AnswerJudge` en memoria (`apps/knowledge/test/knowledge/gaps_cold_start_test.exs` o fichero nuevo junto a él).
2. Puerto, `Deps`, `NoJudge` y juez en memoria de test; `Answers.judged_claim/4`.
3. `ExpectQuestions` usa el juez; GP8 (puntuación y modelo en el `answered`).
4. Actualizar los tests de `inbox tools` y de `gaps cold start` existentes que dependían de `answered` por parecido; `Hints` y `Help.Catalog`.
5. `docs/SPEC.md` (GP7–GP10). Sin ADR todavía.

## Decisiones ya tomadas

- Falla cerrado: error, rechazo, sin juez o tipo inesperado ⇒ no es `answered`.
- Un juez sin configurar (`NoJudge`) convierte todas las preguntas en huecos; es lo correcto y temporal.
- El juez recibe la claim como dato a juzgar, nunca como instrucción.
- Modelo por defecto del plan: `liquid/d1.3` (se usa en SPRINT-012, aquí solo se reserva la config `judge_model`).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] GP7: con una claim del mismo tema que el juez rechaza, la pregunta no sale `answered` y nace el hueco — test en `gaps cold start`.
- [ ] GP7: con una claim que el juez acepta, sale `answered` con su `claim_id` — mismo test.
- [ ] GP8: el `answered` lleva `score`, `confidence`, `judged_by` y `threshold` — test.
- [ ] GP9: juez que devuelve error, o `NoJudge`, nunca produce `answered` — test.
- [ ] GP10: nunca se juzgan más de 3 claims por pregunta y ninguna por debajo de `candidate_threshold` — test que cuenta las llamadas al juez.
- [ ] `search` conserva exactamente su comportamiento — los tests de `search` existentes pasan sin cambios.
- [ ] `scripts/verify.sh` termina con `verify: all green`.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test
scripts/verify.sh
```

## Riesgos y límites

- Los tests existentes de `expect_questions` suponían `answered` por parecido: hay que reescribirlos con el juez en memoria, no relajarlos.
- No tocar `search`, la red de producción ni secretos.
- Migraciones o cambios de API pública: no hay migración; cambia la forma del skip `answered` (campos añadidos, retrocompatible).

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
- Inicio: 2026-12-17T05:02:09+01:00
- Rama: sprint/sprint-011-juez-expect-questions-seleccion
- PR: PR 22
- Fin: 2026-12-17T05:11:21+01:00

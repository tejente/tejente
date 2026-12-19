---
id: SPRINT-038
title: "Handoffs que se sustituyen: no apilar avisos sin acuse"
slug: handoffs-que-se-sustituyen
status: done
priority: 25
created_at: 2026-12-18
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [handoffs, mcp]
---

# SPRINT-038 — Handoffs que se sustituyen: no apilar avisos sin acuse

## Objetivo

Quien envía un handoff puede sustituir uno suyo anterior que sigue sin acuse, de modo que el destinatario ve y cuenta solo el último. Si envía sin pedirlo y ya hay uno pendiente sobre lo mismo, la respuesta se lo avisa.

## Contexto

Work `work_13d17d8c-e2a3-43aa-9d7c-9a6a02fa3f29` (red muse, área producto, prioridad alta). Léelo con `work get`. Motivo: tres handoffs seguidos sobre el mismo work en diez minutos.

- Dominio: `apps/knowledge/lib/knowledge/handoffs/domain/handoff.ex` (`status`, `acks`, `messages`, `pending?/4`). Los handoffs se guardan como objeto en `knowledge.handoffs.data`.
- Casos de uso: `handoffs/application/{send,inbox,reply,acknowledge,support}.ex`.
- Borde: `tejente_web/mcp/handoff.ex`, `mcp/hints.ex`, `mcp/help/catalog.ex`; `live/work_live.ex` también usa `Inbox`.
- R-ids actuales: HO1 a HO9 en `docs/SPEC.md` (ADR-046).
- El work `pending` (SPRINT-035) cuenta handoffs sin acusar: con un estado distinto de `:open`, el sustituido no cuenta sin cambios allí.

## Alcance

### Dentro

- `handoff send` acepta `supersedes` (id de un handoff). Solo se sustituye si se cumple todo: lo envió el mismo actor, mismo `to`, mismo ancla (tipo e id), sin ningún acuse, sin respuestas del destinatario, no caducado y no sustituido ya.
- El sustituido pasa a estado `superseded` y guarda el id del nuevo; el nuevo guarda el id del que sustituye. Ambos cambios, en la misma transacción bajo el lock del área, releyendo el anterior dentro de ella.
- Destinatario: `inbox` no lista el sustituido; el nuevo dice que sustituye a uno anterior. Pedido por `handoffId` se devuelve con estado `superseded` y el id del nuevo.
- Remitente: `inbox` sigue listando el sustituido, marcado como reemplazado.
- `reply` y `ack` sobre un sustituido fallan con `conflict` y el id del nuevo.
- Evento de dominio `HandoffSuperseded` sobre el anterior, visible en el historial y la actividad como reemplazado.
- `send` sin `supersedes`: se envía igual y la respuesta incluye `pendingOnSameAnchor` con los handoffs propios que cumplen las condiciones de arriba (id, fecha y primera línea) y la indicación de usar `supersedes`.
- Errores: un `supersedes` que no existe, es de otro remitente o caducó responde `not_found`; acusado, respondido, ya sustituido, otro destinatario u otra ancla responde `conflict` diciendo cuál. En los dos casos no se envía nada.
- Descripción de la tool, `help` y `hints` (inglés) enseñan el gesto: antes de mandar otro handoff sobre lo mismo, sustituye el que sigue sin acuse.
- `docs/SPEC.md` (HO10 en adelante), `docs/CONTEXT_MAP.md` y ADR con el siguiente número libre.

### Fuera

- Sustitución automática sin `supersedes`.
- Sustituir varios handoffs de una vez, o los de otro destinatario o ancla.
- Los avisos del sistema (skills, punteros) y el handoff de asignación de works: siguen igual.
- La skill de red «system» (work aparte, aún sin definir).
- La tool `pending` (SPRINT-035 a 037).

## Plan de implementación

1. R-ids y ADR; commit.
2. Tests de dominio: cuándo un handoff se puede sustituir, estado `superseded`, `pending?` falso. Implementar en `Handoff`.
3. `Send` con `supersedes` y con el aviso; `Reply`, `Acknowledge` e `Inbox`; evento, routing y actividad.
4. Borde MCP: esquema, `help`, `hints`, descripción; revisar que `work_live` y la actividad muestran bien un sustituido.
5. `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- La sustitución es explícita con `supersedes`; sin él se envían los dos y la respuesta avisa del pendiente (Ricardo, 2026-12-18).
- Acusado o respondido ya es conversación: no se sustituye (work).
- Solo el remitente sustituye los suyos (work). «Remitente» es el actor, no la clave: dos agentes de la misma persona pueden sustituirse entre sí (propuesta de planificación).
- El mensaje sustituido sigue contando para el límite por hora de HO7 (propuesta de planificación).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] En una red de simulación: handoff sobre un work y otro con `supersedes` antes del acuse; el destinatario ve solo el último en `inbox`, con la nota de sustitución, y `pendingHandoffs` de `whoami` es 1 — test de MCP.
- [ ] El anterior consta como reemplazado en el historial y en el `inbox` del remitente — test.
- [ ] Tras el acuse, `supersedes` responde `conflict` y no se envía nada; lo mismo con una respuesta del destinatario — tests.
- [ ] Otro remitente y el propio destinatario reciben `not_found`; el original no cambia — test.
- [ ] Distinto destinatario o ancla responde `conflict` — test.
- [ ] `send` sin `supersedes` con uno pendiente envía ambos y devuelve `pendingOnSameAnchor`; sin pendientes, la respuesta no cambia — test.
- [ ] `ack` y `reply` sobre el sustituido responden `conflict` con el id del nuevo — test.
- [ ] Repetir la petición con el mismo `requestId` no sustituye ni envía dos veces — test.
- [ ] Los handoffs ya guardados sin los campos nuevos se leen igual — test.
- [ ] Todo en redes de simulación creadas por el test, nunca la de Laura; `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

## Riesgos y límites

- Qué podría romperse: decodificar handoffs ya guardados sin los campos nuevos; un acuse simultáneo a la sustitución (resolver releyendo dentro de la transacción); el orden y los contadores de `inbox`.
- Qué no debe tocarse bajo ningún concepto: eventos ya congelados, HO6 (caducidad), producción y secretos.
- Migraciones, cambios de esquema o de API pública: sin migración; `supersedes` y `pendingOnSameAnchor` son aditivos.
- Al terminar, actualizar el work y dejar la claim resultante.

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
- Inicio: 2026-12-18T13:28:46+01:00
- Rama: sprint/sprint-038-handoffs-que-se-sustituyen
- PR: PR 57
- Fin: 2026-12-18T13:43:35+01:00

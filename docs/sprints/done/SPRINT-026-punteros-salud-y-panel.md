---
id: SPRINT-026
title: "Punteros 3/4: salud, verificación, caducidad por defecto, avisos al dueño y panel"
slug: punteros-salud-y-panel
status: done
priority: 29
created_at: 2026-12-17
depends_on: [SPRINT-025, SPRINT-017]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, pointers, health, web]
---

# SPRINT-026 — Punteros 3/4: salud, verificación, caducidad por defecto, avisos al dueño y panel

## Objetivo

Se sabe si un puntero sigue resolviendo: quien escribe en el área lo marca verificado o roto, un puntero roto o sin verificar en un año avisa a su dueño y, si este no responde en 3 días, abre un hueco; los agentes no usan un puntero roto y el panel enseña la salud de cada uno.

## Contexto

Tercero de cuatro sprints del work `work_727af366-0e23-46a4-8915-c1d090bb7cf1`. Depende del SPRINT-025 (enlaces, respuesta, retirada) y del SPRINT-017 (infraestructura de idioma: el panel nuevo sale por Gettext, msgid en inglés, y `mix gettext.check` sigue verde). Lee `docs/plans/2026-12-17-pointers.md`.

- Regla de la red: si un puntero falla, gap al dueño y nunca inventar el dato (work).
- Precedentes de proceso programado idempotente: `Work.Application.NotifyOverdue` (works vencidos) y el proceso `skill_follow` de la biblioteca (ADR-058), que avisa una vez por skill y versión.
- La caducidad de todas las entidades se abordará en otro sprint distinto (decisión de Ricardo, 2026-12-17): aquí se usa un año por defecto y se deja un único punto de configuración para sustituirlo.
- Anclas de handoff existentes: claim, documento, gap, área, work y skill. Para avisar del puntero se usa el ancla de área del puntero con el texto del aviso (ver Decisiones).

## Alcance

### Dentro

- Campos de salud en `Pointer` (migración expand): `health` (`ok`, `broken`, `stale`), `last_verified_at`, `verified_by`, `broken_reason`, `broken_at`; los que ya reservó SPRINT-024 se rellenan.
- `pointer verify` (`outcome`: `ok` o `broken`; `reason` obligatorio si `broken`; `requestId`): solo quien tiene escritura en el área del puntero (decisión de Ricardo, 2026-12-17). Marcar `ok` pone `last_verified_at`, quita `broken` y cierra el hueco abierto si lo hay; marcar `broken` guarda motivo, quién y cuándo. Todo queda en el historial.
- Caducidad por defecto: un puntero cuyo `last_verified_at` (o su aprobación si nunca se verificó) tenga más de 365 días pasa a `stale`. El valor sale de un único ajuste de red sin pantalla (`pointer_freshness_days`, 365 por defecto) para que el sprint de caducidad lo sustituya; no se diseña nada más de caducidad aquí.
- Proceso programado `pointer_health` (idempotente, como `skill_follow`): al detectar un puntero `broken` o `stale` avisa una vez por episodio al dueño del área con un handoff (ancla de área, texto con nombre del puntero y motivo); si pasados 3 días el dueño no ha respondido (verificar `ok`, retirar o enviar una revisión), abre un gap en el área del puntero con la pregunta de cómo se resuelve ahora el dato; el plazo es un ajuste de red (`pointer_unanswered_days`, 3 por defecto). Un fallo del aviso nunca deshace el marcado.
- Respuesta de conocimiento: un puntero `broken` sigue saliendo en `search`/`get_claim` pero con `status: broken`, el motivo y un `instruction` que dice no usarlo y avisar al dueño (nunca inventar el valor); uno `stale` sale con `status: stale` y la guía de verificarlo tras comprobarlo. Uno retirado no sale.
- Panel web `/n/:network/pointers`: lista con filtros (estado: ok, roto, caducado, pendiente de aprobación; área; texto), indicador de salud, ficha con instrucciones vigentes, destino, claims y entidades enlazadas, historial, y acciones de verificar, marcar roto con motivo y retirar para quien puede; las revisiones pendientes se aprueban desde la cola de revisión que ya existe. Estilo y accesibilidad del resto de pantallas (390 px, foco visible, contraste), textos por Gettext, entrada en el menú.
- Eventos `PointerVerified`, `PointerBroken`, `PointerStale`; HELP/hints; SPEC `PT…`.

### Fuera

- Sugerencias de punteros al proponer una claim, handoff entre personas por la respuesta, purga del contacto al borrar la entidad y aceptación completa (SPRINT-027).
- Caducidad como concepto global para todas las entidades (otro sprint).
- Comprobar automáticamente que un puntero resuelve (Tejente no se conecta a sistemas; lo comprueban las personas y sus agentes).
- Un ancla de handoff propia para punteros.

## Plan de implementación

1. Tests de dominio de la salud (transiciones ok, broken, stale; motivo obligatorio; cierre del hueco al verificar) y del cálculo de `stale`.
2. Migración expand de los campos de salud y de los ajustes de red.
3. Casos de uso `Verify` y `Health` (el proceso), con autorización en el borde y reglas de dominio dentro.
4. Respuestas de `search`/`get_claim` con `status` e `instruction` por salud; tests existentes sin cambios cuando todo está `ok`.
5. Proceso `pointer_health`, su registro y sus pruebas con reloj inyectado.
6. Tool `pointer` (`verify`), `help`, `hints`.
7. Panel web con sus tests LiveView, Gettext, SPEC y `scripts/verify.sh`.

## Decisiones ya tomadas

- Verificar o marcar roto: solo quien tiene escritura en el área (Ricardo, 2026-12-17).
- Marcar roto exige motivo; aviso por handoff al dueño; gap solo si el dueño no responde en 3 días, ajustable por red (Ricardo, 2026-12-17).
- Caducidad: un año por defecto en un único ajuste; la caducidad global de entidades se trata en otro sprint (Ricardo, 2026-12-17).
- Un puntero roto nunca se usa ni se inventa su dato; el agente avisa al dueño.
- `link` y `unlink` de punteros (incluido cambiar o quitar la `use_note`) quedan limitados al dueño del área del puntero o sus delegados, con la misma autorización que `retire`, además de `knowledge.pointer.write`; quien ve pero no puede recibe `forbidden`, quien no ve sigue recibiendo `not_found`; `entity link` no cambia (Ricardo, 2026-12-18; añadido durante la ejecución).
- El handoff de aviso se ancla al área del puntero (no se añade un ancla nueva). (Decisión de planificación; revisable en la revisión del sprint.)

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Quien escribe en el área marca un puntero `broken` con motivo y `ok` después; quien solo lee no puede; marcar `broken` sin motivo falla — tests.
- [ ] Un puntero roto se marca en las respuestas con `status: broken` y un `instruction` que prohíbe usarlo, y deja de ofrecerse como vía válida — tests.
- [ ] Con el reloj adelantado más de 365 días, el puntero pasa a `stale`, sale con `status: stale` y se avisa una sola vez al dueño — test del proceso.
- [ ] El dueño recibe un handoff al marcarse roto o caducado; si pasan 3 días sin respuesta se abre un gap en el área del puntero, y verificar `ok` lo cierra; ejecutar el proceso dos veces no duplica avisos ni gaps — tests.
- [ ] Cambiar `pointer_freshness_days` o `pointer_unanswered_days` en los ajustes de red cambia el comportamiento sin tocar código — test.
- [ ] El panel muestra la salud de cada puntero con filtros, permite verificar, marcar roto con motivo y retirar a quien puede, y funciona a 390 px con foco visible; `mix gettext.check` pasa — tests LiveView.
- [ ] Todo se hace en redes de simulación creadas por el test, nunca la de Laura; la migración es solo expansión y `mix ddd.check_migrations` pasa; los tests de SPRINT-024 y 025 pasan sin cambios; `scripts/verify.sh` verde.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix gettext.check
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar en una red de pruebas: marcar roto un puntero y ver la respuesta de una claim enlazada; adelantar el reloj y ejecutar el proceso.
- Resultado esperado: el agente recibe «no usar, avisa al dueño», el dueño un handoff, y a los 3 días un gap.

## Riesgos y límites

- Qué podría romperse: el ruido de avisos si el proceso no es idempotente por episodio; la forma de los resultados de `search` (solo se añaden `status` e `instruction`).
- Qué no debe tocarse bajo ningún concepto: el modelo de caducidad de claims, `skill_follow`, los handoffs existentes; eventos congelados; producción y secretos.
- Migraciones, cambios de esquema o de API pública: sí, columnas nuevas nullable en `pointers` y dos ajustes de red; se revierte quitándolos en una release posterior.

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
- Inicio: 2026-12-18T04:41:29+01:00
- Rama: sprint/sprint-026-punteros-salud-y-panel
- PR: PR 48
- Fin: 2026-12-18T05:18:55+01:00

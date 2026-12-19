---
id: SPRINT-024
title: "Punteros 1/4: núcleo, tool pointer y aprobación con decide"
slug: punteros-nucleo-tool-y-aprobacion
status: done
priority: 31
created_at: 2026-12-17
depends_on: [SPRINT-023]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [knowledge, pointers, mcp, decide, permissions]
---

# SPRINT-024 — Punteros 1/4: núcleo, tool pointer y aprobación con decide

## Objetivo

Quien escribe en un área puede proponer un puntero (una flecha hacia una entidad destino con instrucciones de resolución) y el dueño del área lo aprueba con `decide`; cambiar sus instrucciones es otra propuesta que se aprueba aparte y, mientras, rige la versión anterior; descripción y verificación se editan directo. Enlaces con claims, respuesta en `search`, migración, salud y sugerencias vienen después (SPRINT-025 a 027).

## Contexto

Primero de cuatro sprints del work `work_727af366-0e23-46a4-8915-c1d090bb7cf1` («Punteros de primera clase»; red muse, área producto). Lee el work con `work get` (la red es la fuente de verdad) y el plan y ADR de entidades (`docs/plans/2026-12-17-entities.md`, SPRINT-021 a 023, ya en `done/`): este sprint sigue su patrón.

- Principio de Ricardo: «Tejente es el mapa y el criterio. Los agentes son las manos ejecutoras.» Tejente nunca guarda credenciales ni se conecta a sistemas externos.
- Hoy el puntero es un tipo de claim (`type: pointer`, `system` + `locator`; ADR-040, SE8, DE7). Sigue funcionando sin cambios en este sprint.
- Patrón de versiones y aprobación: `skills` (ADR-058, `SPRINT-013`): una versión nace `pending`, solo `decide` la cambia, y hasta aprobarla rige la anterior; `Decide` conoce un cuarto tipo de objetivo (`skillv_`) y la cola de revisión una lista más.
- Regla de la red (claim `claim_b6f5a277…`): una intención por tool; se crea la tool `pointer`, no se toca `propose`, `search` ni `link`.
- Un puntero es un canal de instrucciones para agentes: por eso lo que ejecutan los agentes (instrucciones) se reaprueba, aunque el resto de la ficha se edite directo.
- Leer `tejente/CLAUDE.md` y `AGENTS.md`.

## Alcance

### Dentro

- Plan `docs/plans/2026-12-17-pointers.md` con los cuatro cortes, R-ids `PT1…` en `docs/SPEC.md`, `docs/CONTEXT_MAP.md` y ADR con el siguiente número libre en el momento de escribirlo.
- Módulo `pointers` dentro del contexto `knowledge` (boundary respetado): agregados `Pointer` y `PointerRevision`, puerto `PointerStore`, adaptadores Ecto y en memoria, tablas `knowledge.pointers` y `knowledge.pointer_revisions` (`network_id` primero, RLS), migración expand y `migrations.lock`.
- `Pointer`: `id` (`pointer_<uuid>`), `area`, `name` (≤200), `description` (≤1000; qué información vive ahí y para qué preguntas sirve), `destination` (id de una entidad que el actor ve), `owner` (el del área, leído en el momento), `state` (`proposed`, `active`, `retired`, `rejected`), `last_verified_at` y `health` (se rellenan en SPRINT-026), historial de cada cambio.
- `PointerRevision` (`ptrr_<uuid>`): las instrucciones de resolución, versionadas: `mcp` (nombre y dónde conseguirlo), `locator` (URL o ruta), `tool`, `params` (mapa de texto), `skill` (referencia a una skill de la biblioteca por nombre y área, canal estable por defecto; debe existir, ser visible y no estar archivada al escribir), `procedure` (texto), `access_note` (con qué cuenta se entra y quién puede, en texto) y `contact` (correo o canal de una persona externa; campo marcado como dato personal). Estado `pending`, `approved` o `rejected`.
- Reglas por tipo de la entidad destino (el tipo lo declara cada área, `kind` de la entidad): sistema exige `mcp` y `tool`; persona miembro no exige nada (la vía es handoff); persona externa exige `contact` y `skill` o `procedure`; documento de custody no exige nada (se lee con `custody get`); documento externo exige `skill` o `procedure`; genérico exige `procedure`.
- Detector de datos prohibidos del área sobre `name`, `description`, `params`, `procedure` y `access_note` (nunca secretos ni credenciales); `contact` queda fuera del detector pero se marca como dato personal.
- Crear un puntero es una propuesta: nace `proposed` con su primera revisión `pending`, no existe para nadie más hasta que el dueño del área lo aprueba con `decide` (la política del área, como una claim); rechazar lo deja `rejected` con motivo. Quien propone ve su propuesta; el dueño la ve en su cola de revisión.
- Editar `name` y `description` se hace directo, con historial. Cambiar instrucciones crea una `PointerRevision` nueva `pending` que aprueba el dueño; hasta aprobarla rige la última aprobada. Solo hay una revisión `pending` por puntero.
- `Decide` y la cola de revisión del dueño aceptan `pointer` (propuesta de puntero) y `ptrr_` (propuesta de cambio de instrucciones), de uno en uno como las skills.
- Visibilidad: lo invisible no existe. Un puntero es invisible para quien no ve su área o no ve la entidad destino (mismo `not_found` que un inexistente).
- Tool MCP `pointer` con acciones `create` (propone, con `requestId`), `get` (ficha, revisión vigente y, solo al autor y a quien puede aprobar, la pendiente), `search` (por nombre, texto de la descripción, área y estado; `limit` ≤ 20, `nextCursor`, `total`), `update` (nombre y descripción) y `revise` (propone nuevas instrucciones). Permisos `knowledge.pointer.read` y `knowledge.pointer.write` declarados en `Application.Permissions` y en `config :shared, Shared.Permissions`, con etiquetas en la pantalla de claves; las claves existentes no los ganan solas.
- Historial y eventos (`PointerProposed`, `PointerApproved`, `PointerRejected`, `PointerRevised`) sin texto de instrucciones en la carga.
- Descripciones de la tool, `help` y `hints` claros (inglés), con errores de entrada que dicen el campo y la vía correcta (ADR-049).

### Fuera

- Enlazar claims o entidades a punteros, nota de uso, respuesta en `search`/`get_claim`, ficha de entidad, retirar, migración de los punteros antiguos y `close_gap` (SPRINT-025).
- Verificar, roto, caducidad, avisos, gap y panel (SPRINT-026).
- Sugerencias al proponer una claim, handoff, purga del contacto al borrar la entidad y aceptación completa (SPRINT-027).
- Cambiar nada del tipo de claim `pointer` actual.

## Plan de implementación

1. Plan, R-ids `PT1…`, CONTEXT_MAP y ADR (sin código) y commit; dejar escrito cómo se extiende `Decide` y qué anclas de handoff usarán los sprints siguientes.
2. Tests de dominio primero: estados, reglas por tipo de destino, una sola revisión pendiente, rige la última aprobada; luego los agregados puros.
3. Migración expand, adaptadores Ecto y en memoria; `mix ddd.check_migrations --lock` tras revisar.
4. Casos de uso `Propose`, `Get`, `Search`, `Update` y `Revise` con autorización en el borde (`Mcp.ToolKit`) y reglas de dominio dentro; referencia a skill validada contra `skills`.
5. Extender `Decide` y la cola de revisión a `pointer` y `ptrr_`.
6. Tool `pointer`, esquemas, `help`, `hints`, permisos y etiquetas de la pantalla de claves.
7. SPEC, CONTEXT_MAP, `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- Crear un puntero es una propuesta que aprueba el dueño del área con `decide`; descripción, notas y verificación se editan directo; cambiar las instrucciones de resolución crea una propuesta de cambio y mientras rige la versión anterior (Ricardo, 2026-12-17).
- Skill de resolución: referencia a la biblioteca más procedimiento en texto (Ricardo, 2026-12-17).
- El puntero es una flecha hacia una entidad destino; el tipo de la entidad decide la vía (handoff, MCP, custody, skill); si el lector no ve la entidad destino, no ve el puntero (Ricardo, 2026-12-17).
- Nunca secretos ni credenciales; el contacto de persona externa vive en las instrucciones del puntero, marcado como dato personal (Ricardo, 2026-12-17).
- Módulo `pointers` de `knowledge`, una tool `pointer` con `action`, permisos read/write, historial e idempotencia por `requestId`, como `work`, `skills` y `entity`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Quien escribe en el área propone un puntero a una entidad de tipo sistema con `mcp` y `tool`; no existe para otros (ni en `search`) hasta que el dueño lo aprueba con `decide`; tras aprobarlo aparece activo — tests.
- [ ] Rechazar con motivo lo deja `rejected`; quien no es dueño no puede aprobar — tests.
- [ ] Cambiar `description` es directo y queda en el historial; cambiar `procedure` o `skill` crea una revisión `pending`, y `get` sigue devolviendo la anterior a todos salvo al autor y al dueño — tests.
- [ ] Una segunda revisión mientras hay una pendiente se rechaza con un error que lo dice — test.
- [ ] Las reglas por tipo de destino se cumplen (sistema sin `tool` falla; persona externa sin `contact` falla; persona miembro no exige instrucciones) — tests.
- [ ] Una referencia a una skill inexistente, invisible o archivada se rechaza — test.
- [ ] Un secreto en `params`, `procedure` o `access_note` se rechaza con la clase de dato; el `contact` se acepta y queda marcado como dato personal — tests.
- [ ] Quien no ve la entidad destino (o el área) recibe `not_found` y nada en `search` — tests de visibilidad.
- [ ] Los permisos nuevos aparecen en la pantalla de claves y las claves existentes no los ganan solas; ningún evento lleva texto de instrucciones — tests.
- [ ] La migración es solo expansión y `mix ddd.check_migrations` pasa; los tests de `decide`, `search` y `propose` existentes no cambian; todo en redes de simulación creadas por el test, nunca la de Laura; `scripts/verify.sh` verde.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: declarar el tipo sistema, crear la entidad ERP, proponer el puntero y aprobarlo; después revisar sus instrucciones.
- Resultado esperado: el puntero activo conserva las instrucciones aprobadas mientras la revisión espera al dueño.

## Riesgos y límites

- Qué podría romperse: la extensión de `Decide` (ya hay cuatro tipos de objetivo y un lote no debe aprobar varios a la vez) y la regla de visibilidad doble (área y entidad destino).
- Qué no debe tocarse bajo ningún concepto: el tipo de claim `pointer` y su `instruction` (ADR-040), `search`, `propose`, `link`; eventos congelados; producción y secretos.
- Migraciones, cambios de esquema o de API pública: sí, dos tablas nuevas; se revierte quitándolas en una release posterior.
- Si el ejecutor ve que no cabe en dos rondas (es talla L, como SPRINT-013), debe bloquear y proponer partirlo en lugar de recortar el alcance en silencio.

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
- Inicio: 2026-12-17T23:39:54+01:00
- Rama: sprint/sprint-024-punteros-nucleo-tool-y-aprobacion
- PR: PR 46
- Fin: 2026-12-18T00:09:42+01:00

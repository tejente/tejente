---
id: SPRINT-025
title: "Punteros 2/4: enlaces con nota de uso, respuesta en search, retirada y migración de los antiguos"
slug: punteros-enlaces-respuesta-y-migracion
status: done
priority: 30
created_at: 2026-12-17
depends_on: [SPRINT-024]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [knowledge, pointers, search, migration]
---

# SPRINT-025 — Punteros 2/4: enlaces con nota de uso, respuesta en search, retirada y migración de los antiguos

## Objetivo

Una claim o una entidad se enlaza a un puntero con una nota de uso propia; cuando un agente pregunta, la respuesta lleva la claim (el criterio) más el puntero (dónde buscar el dato vivo) y su nota; el puntero se puede retirar sin dejar enlaces colgando; y los 2 punteros antiguos (tipo de claim) pasan al modelo nuevo.

## Contexto

Segundo de cuatro sprints del work `work_727af366-0e23-46a4-8915-c1d090bb7cf1`. Depende del SPRINT-024 (módulo `pointers`, tool `pointer`, revisiones aprobadas con `decide`) y de entidades (SPRINT-021 a 023). Lee los planes `docs/plans/2026-12-17-pointers.md` y `2026-12-17-entities.md` y sus ADR.

- Es talla L: si el ejecutor ve que no cabe en dos rondas, debe bloquear y proponer partirlo (enlaces y respuesta / retirada y migración), no recortar en silencio.
- ADR-040 y SE8: hoy `search` y `get_claim` añaden un `instruction` a los resultados de tipo `pointer`. DE7: `close_gap` con motivo `live_data` exige un puntero activo (claim de tipo `pointer`). ADR-052: un `change` no actualiza el `locator` de un puntero.
- Los 2 punteros antiguos (claims de tipo `pointer` en la red muse, área producto): `claim_25380f9a-bf0d-4bc9-b7c3-054e042121e0` (roles, se lee con `manage_areas action list`) y `claim_826a25a1-29b7-4204-8c77-5360abd9ec28` (suscripciones, se lee con `list_subscriptions`). Apuntan a tools del propio Tejente.
- `entity get` (SPRINT-022) ya reserva el campo de punteros vacío; este sprint lo rellena.
- Decisión de la red: nunca copiar el dato vivo; el puntero solo dice dónde y cómo.

## Alcance

### Dentro

- Tabla `knowledge.pointer_links` (`network_id`, `pointer_id`, `from_type` `claim` o `entity`, `from_id`, `use_note` ≤1000, RLS), migración expand y `migrations.lock`. Relación muchos a muchos: una claim puede usar varios punteros y un puntero sirve a muchas claims y entidades.
- `pointer link` y `pointer unlink` (con `requestId`): enlaza un puntero activo y visible con una claim o entidad que el actor ve y puede enlazar (escritura en su área); la `use_note` lleva el criterio concreto de esa claim («divide m² entre camas y excluye los anteriores a 2020»). `link` repetido actualiza la nota, no duplica.
- Respuesta de conocimiento: `search` y `get_claim` añaden en cada resultado `pointers` (hasta 5 punteros activos, visibles para el actor —lo invisible no existe, también por entidad destino—) con `id`, `name`, `kind` del destino, `use_note`, la entidad destino (id, nombre, tipo) y las instrucciones de la última revisión aprobada, más un `instruction` en inglés e imperativo generado por tipo de destino (sistema: leer con la tool indicada del MCP y la skill; persona miembro: pedirlo por handoff a esa persona; persona externa: contactar con el canal indicado usando la skill; documento de custody: `custody get`; documento externo: skill). Nunca el dato vivo ni credenciales. Solo salen con puntero las claims enlazadas.
- `entity get` completa el campo de punteros: los enlazados desde la entidad y los que la tienen como destino, con la misma regla de visibilidad.
- `pointer retire` (dueño del área, con motivo, `requestId`): el puntero pasa a `retired` y desaparece de las respuestas; sus enlaces se eliminan automáticamente y el historial guarda qué se desenlazó. Un puntero no se borra: se retira con historial. Retirar no se puede deshacer; para volver se propone uno nuevo.
- Deprecar el tipo de claim `pointer` en `propose`: las propuestas nuevas de `type: pointer` se rechazan con un error que remite a la tool `pointer`; los ya existentes siguen respondiendo con su `instruction` hasta migrarse.
- `close_gap` con motivo `live_data` acepta como `pointer` un id de puntero nuevo y activo (además del id de claim antiguo mientras exista).
- Migración explícita e idempotente (tarea `mix kn.migrate_pointers` sobre el caso de uso `MigrateLegacyPointers`, con `--network` y `--dry-run`): por cada claim de tipo `pointer` activa, si no existe ya su equivalente, crea —como propuestas, no activas— el tipo «sistema» en su área si falta, la entidad «Tejente MCP» y el puntero hacia ella con las instrucciones deducidas de su `system`/`locator` y el texto; el dueño del área aprueba con `decide`. Tras aprobarse el puntero nuevo, la claim antigua queda `archived` con motivo «migrada» y se crea (como propuesta) una claim de tipo `fact` con el mismo texto y preguntas enlazada al puntero nuevo, para que `search` siga respondiendo por la pregunta con el criterio y el puntero. Dejar el diseño exacto en el plan; repetir la migración no duplica nada.
- Eventos `PointerLinked`, `PointerUnlinked`, `PointerRetired` sin texto de instrucciones; historial; SPEC `PT…`, CONTEXT_MAP, `help` y `hints`.

### Fuera

- Verificar, roto, caducidad, avisos, gap y panel (SPRINT-026).
- Sugerencias de punteros al proponer una claim, handoff de aviso al dueño, purga del contacto al borrar la entidad y aceptación completa (SPRINT-027).
- Cambiar el tipo `pointer` de claims existentes con `change`; migrar claims de otras redes distintas de las que ejecuten el comando.
- La skill de red `system`.

## Plan de implementación

1. Tests de dominio de enlaces y notas, generación del `instruction` por tipo de destino y retirada con desenlazado.
2. Migración expand de `pointer_links`, adaptadores y stores en memoria.
3. Casos de uso `Link`, `Unlink`, `Retire` y la extensión de `Search`/`GetClaim`/`entity get`, con autorización en el borde y reglas de dominio dentro; los tests de `search` existentes sin cambios cuando no hay punteros.
4. Deprecación de `propose type: pointer` y aceptación del puntero nuevo en `close_gap`.
5. `MigrateLegacyPointers` y su tarea Mix con `--dry-run`, probados sobre las dos claims antiguas en una red de simulación.
6. Tool `pointer` (`link`, `unlink`, `retire`), `help`, `hints`, SPEC y `scripts/verify.sh`.

## Decisiones ya tomadas

- Un puntero es reutilizable y muchos a muchos; la nota de uso es del enlace, el destino es compartido (work).
- Solo salen con puntero las claims enlazadas (Ricardo, 2026-12-17).
- Un puntero no se borra: se retira con historial, desenlazando; si se borra la entidad destino el retiro será automático (se implementa en SPRINT-027) (Ricardo, 2026-12-17).
- Migración explícita e idempotente de los 2 punteros actuales a la entidad sistema «Tejente MCP», con aprobación del dueño del área; el tipo `pointer` de `propose` queda obsoleto (Ricardo, 2026-12-17).
- La respuesta lleva el criterio (claim) más dónde buscar (puntero) y su nota; nunca el dato vivo.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Enlazar un puntero a dos claims con notas distintas y preguntar por cada una: la respuesta incluye el mismo puntero con la nota de esa claim — test.
- [ ] Cambiar la `description` o la última revisión aprobada del puntero en un solo sitio se ve en ambas claims; una revisión pendiente no aparece — test.
- [ ] Una claim sin puntero enlazado no lleva `pointers`; quien no ve la entidad destino no ve el puntero ni sabe que existe — tests.
- [ ] El `instruction` generado cambia según el tipo del destino: sistema, persona miembro (handoff), persona externa (contacto y skill), documento de custody y documento externo — tests.
- [ ] `entity get` lista los punteros enlazados y los que la tienen de destino — test.
- [ ] Retirar un puntero lo quita de las respuestas, elimina sus enlaces y deja el historial de lo desenlazado; solo el dueño del área puede — tests.
- [ ] `propose` con `type: pointer` se rechaza con el error que remite a la tool `pointer`; los 2 antiguos siguen respondiendo hasta migrar — tests.
- [ ] `close_gap` con `live_data` acepta un puntero nuevo activo y sigue rechazando uno inexistente o retirado — tests.
- [ ] La migración de las 2 claims antiguas, ejecutada dos veces, crea una sola vez el tipo, la entidad «Tejente MCP», los punteros y las claims `fact`; tras aprobarlos, `search` por «¿qué roles existen…?» devuelve la claim con el puntero y no el tipo antiguo; `--dry-run` no cambia nada — tests en red de simulación.
- [ ] Los tests de `search`, `get_claim`, `propose`, `decide` y `link` existentes pasan; la migración es solo expansión y `mix ddd.check_migrations` pasa; `scripts/verify.sh` verde.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar en una red de pruebas con copias de las 2 claims antiguas: `mix kn.migrate_pointers --dry-run`, luego real y aprobar.
- Resultado esperado: dos punteros activos hacia «Tejente MCP», las claims antiguas archivadas y `search` responde con criterio y puntero.

## Riesgos y límites

- Qué podría romperse: la forma de los resultados de `search` y `get_claim` (solo se añade `pointers`), la compatibilidad de `close_gap` y la migración si un puntero antiguo no tiene área visible para su dueño.
- Qué no debe tocarse bajo ningún concepto: el comportamiento de `search`/`get_claim` para claims sin punteros; ADR-040 para los antiguos hasta migrar; eventos congelados; la red de Laura y producción (la migración se ejecuta a mano y la lanza Ricardo, no el sprint).
- Migraciones, cambios de esquema o de API pública: sí, una tabla nueva y un campo añadido a respuestas existentes; se revierte quitando la tabla y el campo en una release posterior.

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
- Inicio: 2026-12-18T04:00:43+01:00
- Rama: sprint/sprint-025-punteros-enlaces-respuesta-y-migracion
- PR: PR 47
- Fin: 2026-12-18T04:34:09+01:00

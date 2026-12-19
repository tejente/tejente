---
id: SPRINT-021
title: "Entidades 1/3: registro, tipos por área, alias, identificador externo y tool entity básica"
slug: entidades-registro-y-tipos
status: done
priority: 34
created_at: 2026-12-17
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, entities, mcp, permissions]
---

# SPRINT-021 — Entidades 1/3: registro, tipos por área, alias, identificador externo y tool entity básica

## Objetivo

Quien escribe en un área puede crear y editar entidades ligeras (cliente, proyecto, sistema, persona, documento…) de los tipos que el dueño del área ha declarado, y buscarlas por nombre, alias o identificador externo con la tool `entity`. Enlaces, deduplicación, fusión, catálogo, panel y borrado vienen en SPRINT-022 y SPRINT-023.

## Contexto

Primero de tres sprints del work `work_bd30a1d9-b77a-4224-a990-c5c03d014b43` («Entidades ligeras»; red muse, área producto). Va antes que el work de punteros `work_727af366-0e23-46a4-8915-c1d090bb7cf1`, cuyo destino serán entidades. Lee ambos con `work get` (la red de Tejente es la fuente de verdad del alcance).

- Principio de Ricardo: «Tejente es el mapa y el criterio. Los agentes son las manos ejecutoras.» La entidad guarda lo mínimo para identificar y colgar conocimiento; nunca datos personales ni cambiantes (viven en su sistema).
- Patrón a copiar: el módulo `work` (`apps/knowledge/lib/knowledge/work/`, plan `docs/plans/2026-12-15-work-tools.md`) y `skills` (ADR-058): módulo propio del contexto `knowledge` con `Domain` / `Application` / `Infrastructure`, tabla propia con `network_id` y RLS, una tool con `action`, permisos read/write, historial e idempotencia por `requestId`.
- Regla de la red (claim `claim_b6f5a277…`): una intención por tool. Se crea la tool `entity`; no se toca `search`, `link` ni `propose`.
- Precedente: `link` ya acepta nodos externos `"kind:id"` (p. ej. `project:benimaclet`) sin ficha. Este sprint no los toca; SPRINT-022 los asocia a entidades.
- Leer `tejente/CLAUDE.md` y `AGENTS.md`.

## Alcance

### Dentro

- Plan `docs/plans/2026-12-17-entities.md` con los tres cortes, R-ids `EN1…` en `docs/SPEC.md`, `docs/CONTEXT_MAP.md` y un ADR con el siguiente número libre en el momento de escribirlo.
- Módulo `entities` dentro del contexto `knowledge` (boundary respetado): agregado `Entity` puro, puerto `EntityStore`, adaptadores Ecto y en memoria, tabla `knowledge.entities` y `knowledge.entity_types` (`network_id` primero, RLS), migración expand y `migrations.lock`.
- Campos de la entidad: `id` (`entity_<uuid>`), `area`, `type` (nombre del tipo declarado en el área), `name` (≤200), `aliases` (hasta 10, ≤200 cada uno), `external_id` (≤200, opcional; único por área y tipo), `responsible` opcional (un actor, solo como excepción), y campos por clase de tipo:
  - sistema: `webhook_url` y `trusted` (por defecto `false`).
  - persona: `person_kind` (`member` con `member_id`, o `external`; sin datos de contacto: el contacto vive en el puntero).
  - documento: `document_kind` (`custody` con `document_id`, o `external`).
- Tipos por área: cada tipo tiene `name`, `kind` (`generic`, `system`, `person`, `document`) y descripción. Solo el dueño del área declara y retira tipos; un tipo con entidades no se retira. Los tipos son del área donde se declaran; no se heredan por subáreas en esta versión.
- Autorización: quien puede escribir en el área crea, edita y busca sin aprobación, con historial por cambio (quién, cuándo, qué, motivo si lo hay). Quien no ve el área obtiene `not_found` idéntico al de inexistente (nunca se revela que hay clientes).
- Excepción de seguridad: `trusted` y `webhook_url` solo los modifica quien tiene el permiso nuevo `knowledge.entity.trust`, que solo posee el administrador de la red. Si cambian el `type`, el `webhook_url` o se pasa a un tipo que no es sistema, `trusted` vuelve a `false` hasta que el administrador lo declare otra vez. Este sprint no lanza ningún webhook.
- Los textos (`name`, `aliases`, `external_id`) pasan por el detector de datos prohibidos del área, como un work; un acierto se rechaza diciendo la clase de dato.
- Tool MCP `entity` con acciones `search` (filtros nombre/alias/identificador externo exactos o por palabras, tipo, área; `limit` ≤ 20, `nextCursor`, `total`), `get` (ficha y su historial; los enlaces se completan en SPRINT-022), `create` (con `requestId`), `update` y `types` (con `op`: `list`, `declare`, `retire`). Permisos `knowledge.entity.read`, `knowledge.entity.write` y `knowledge.entity.trust` declarados en `Application.Permissions` y en `config :shared, Shared.Permissions`, con etiquetas en la pantalla de claves. Las claves existentes no los ganan solas.
- Descripciones de la tool, `help` y `hints` claros para el agente; errores de entrada con el campo y la vía correcta (ADR-049). Descripciones en inglés.

### Fuera

- Enlazar claims, works, gaps o punteros, avisos de similares, fusión y aviso en `search` (SPRINT-022).
- Catálogo en `whoami`/`list_areas`, panel web, borrado y purga, skill `system` (SPRINT-023, y el work `work_7ff6d460…`).
- Lanzar webhooks (work de pipelines) y cualquier dato de contacto de persona (work de punteros).
- Herencia de tipos por subáreas, relaciones entre entidades, importación masiva.

## Plan de implementación

1. Plan, R-ids `EN1…`, CONTEXT_MAP y ADR (sin código) y commit.
2. Tests de dominio primero: nombre y alias válidos, unicidad de identificador externo por área y tipo, campos por clase, `trusted` que se apaga al cambiar tipo o dirección; luego el agregado `Entity` y `EntityType` puros.
3. Migración expand y adaptadores Ecto y en memoria; `mix ddd.check_migrations --lock` tras revisar.
4. Casos de uso `Create`, `Update`, `Get`, `Search` y de tipos (`ListTypes`, `DeclareType`, `RetireType`) con autorización en el borde (`Mcp.ToolKit`) y reglas de dominio dentro.
5. Detector de datos prohibidos, historial y eventos (`EntityCreated`, `EntityUpdated`), idempotencia por `requestId`.
6. Tool `entity` con esquemas, `help`, `hints`, permisos y etiquetas en la pantalla de claves.
7. SPEC, CONTEXT_MAP, `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- Módulo `entities` del contexto `knowledge`; una tool `entity` con `action` (como `work`, `custody`, `handoff`).
- Crear y editar sin aprobación para quien escribe en el área; declarar tipos, solo el dueño del área (Ricardo, 2026-12-17).
- Declarar sistema confiable y su dirección de webhook: solo el administrador, con atributo propio y permiso propio; perder el tipo o cambiar la dirección apaga la confianza (Ricardo, 2026-12-17).
- Tipos con significado propio: sistema, persona (miembro o externo) y documento (custody o externo). Persona externa: sin contacto en la entidad (vive en el puntero, marcado como dato personal) (Ricardo, 2026-12-17).
- La entidad hereda dueño, visibilidad y permisos del área; lo invisible no existe.
- Los tipos son por área y no se heredan por subáreas; el identificador externo es único por área y tipo. (Decisión de planificación; revisable en la revisión del sprint.)

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] El dueño del área declara el tipo «cliente»; quien solo escribe no puede declarar tipos y recibe un error que lo dice — tests de casos de uso y de la tool.
- [ ] Quien escribe en el área crea y actualiza una entidad cliente con alias e identificador externo sin aprobación y el historial registra quién y cuándo — tests.
- [ ] `entity search` encuentra la entidad por alias y por identificador externo exacto, respeta área y tipo, pagina con `nextCursor` y `total` — tests.
- [ ] Un segundo cliente con el mismo identificador externo en la misma área es rechazado; en otra área se acepta — tests.
- [ ] Quien no ve el área recibe `not_found` en `get` y nada en `search`, igual que para una entidad inexistente — tests de visibilidad.
- [ ] Un editor sin `knowledge.entity.trust` no puede poner `trusted: true` ni cambiar el `webhook_url`; el administrador sí; cambiar el tipo o la dirección apaga `trusted` — tests.
- [ ] Un `name` o alias con un dato prohibido (p. ej. una clave API) se rechaza con la clase de dato — test.
- [ ] Un tipo con entidades no se puede retirar; uno sin entidades sí — tests.
- [ ] La migración es solo expansión y `mix ddd.check_migrations` pasa; los permisos nuevos aparecen en la pantalla de claves y las claves existentes no los ganan solas — tests.
- [ ] Todo ocurre en redes de simulación creadas por el propio test, nunca la de Laura; `scripts/verify.sh` termina con `verify: all green`.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: declarar el tipo, crear una entidad con dos alias y buscarla por cada uno.
- Resultado esperado: aparece con su ficha y su historial; un agente de otra área no la ve.

## Riesgos y límites

- Qué podría romperse: el reparto de permisos nuevos con las claves existentes y la regla «lo invisible no existe» si el detector de visibilidad no se aplica en `search`.
- Qué no debe tocarse bajo ningún concepto: el comportamiento de `search`, `propose`, `link` y `custody`; eventos congelados en `test/fixtures/events/`; producción y secretos.
- Migraciones, cambios de esquema o de API pública: sí, dos tablas nuevas sin referencias de código antiguo; se revierte quitándolas en una release posterior.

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
- Inicio: 2026-12-17T21:06:46+01:00
- Rama: sprint/sprint-021-entidades-registro-y-tipos
- PR: PR 43
- Fin: 2026-12-17T21:42:15+01:00

---
id: SPRINT-013
title: "Biblioteca de skills 1/3: núcleo de versiones, publicar, aprobar y listar"
slug: skills-nucleo-de-versiones
status: done
priority: 45
created_at: 2026-12-17
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [knowledge, skills, custody, mcp]
---

# SPRINT-013 — Biblioteca de skills 1/3: núcleo de versiones, publicar, aprobar y listar

## Objetivo

Un miembro (o agente) con escritura en un área puede publicar una versión de skill como propuesta; el dueño del área la aprueba o rechaza con el flujo de decisiones de las claims; `skill list` y `skill get` solo enseñan lo que el área deja ver; y el dueño puede descargar para revisar una versión aún pendiente. Instalar, avisos, canales y retirar vienen en SPRINT-014; archivar y panel en SPRINT-015.

Este es el primero de tres sprints en cola del work `work_dbe24395-d0d0-49b0-a361-e9b211c5223c` (biblioteca de skills versionadas).

## Contexto

Plan nuevo: `tejente/docs/plans/2026-12-17-skill-library.md` (lo redacta este sprint, cubre los tres). Patrón a seguir: el plan `docs/plans/2026-12-15-work-tools.md` (módulo propio del contexto `knowledge`, una tool con `action`, permisos read/write, historial, idempotencia por `requestId`).

- Work: `work_dbe24395-d0d0-49b0-a361-e9b211c5223c`. Descripción y aceptación completas en la red de Tejente (leerlas con `work get`).
- Custody: el paquete de cada versión se guarda como documento de custody con su hash; no se retuerce custody (`custody` guarda ficheros tal cual).
- Reutilizar: áreas, dueño, visibilidad y política de escritura (`Context.can_see_area?`, `can_decide?`), `decide`, historial (`Context.emit`), regla «lo invisible no existe» (`not_found` igual para inexistente y oculto), idempotencia por `requestId`.
- Regla de CLAUDE.md: ninguna llamada externa (vault incluido) dentro de una transacción con locks.
- La skill de red `system` queda fuera: es el work `work_7ff6d460-a429-4069-a471-c0bfaf3d6669`.

## Alcance

### Dentro

- Plan `docs/plans/2026-12-17-skill-library.md` con los tres cortes, R-ids `SK1…` en `docs/SPEC.md`, `docs/CONTEXT_MAP.md` y ADR nuevo con el siguiente número libre.
- Módulo `skills` dentro del contexto `knowledge` (`Domain` / `Application` / `Infrastructure`, boundary respetado). Agregados `Skill` (nombre, área, dueño heredado del área, nivel, público) y `SkillVersion` (versión semántica validada, notas de cambio, documento de custody con hash, estado `pending` / `approved` / `rejected`).
- Migración expand: tablas `knowledge.skills` y `knowledge.skill_versions` (`network_id` primero, RLS como las demás), `migrations.lock` tras revisar.
- Campos de la skill `level` (`optional` / `recommended` / `required`, por defecto `optional`) y `audience` (por defecto todos los agentes con acceso al área; acotable por rol o por personas). Solo se guardan y se muestran; no tienen consecuencias todavía.
- Tool MCP `skill` con acciones `publish`, `list` y `get`, y permisos `knowledge.skill.read` y `knowledge.skill.write` declarados en `Application.Permissions` y en `config :shared, Shared.Permissions`, con etiquetas en la pantalla de claves.
- `publish`: crea la versión como propuesta, nunca la activa; la hace quien escribe en el área; exige `confirm: true` (la persona ya confirmó el envío en su agente; esa confirmación basta, sin revisión extra de scripts). Una versión nueva de una skill existente solo entra con versión semántica mayor que la última publicada.
- Aprobación con el mismo flujo de `decide` y de áreas: la versión pendiente aparece en la cola de revisión del dueño del área y este la aprueba o la rechaza con la política del área. Hasta aprobar, no hay versión oficial.
- `list` y `get`: solo las skills de áreas visibles; muestran última versión aprobada, dueño, notas de cambio, nivel y público. Una versión sin aprobar nunca aparece como ofrecible.
- Descarga de revisión: `get` de una versión `pending` devuelve el paquete con su hash solo a quien la publicó y a quien puede aprobar en esa área; para cualquier otro es `not_found`. Cada descarga queda en el historial (quién y cuándo). Nunca entra en `install` ni en canales.
- Historial de cada skill y versión (publicada, aprobada, rechazada, descargada para revisión), con motivo cuando lo haya.

### Fuera

- `install`, `report`, canales estable/beta, avisos y handoffs, `retire` (SPRINT-014).
- `archive`, `reactivate`, panel de atrasados, compatibilidad y fechas límite (SPRINT-015).
- Consecuencias de `level` y `audience` (seguimiento, avisos); aquí solo se guardan.
- Acceso de terceros a versiones pendientes, firma criptográfica del paquete, skills entre redes.
- La skill de red `system`.
- Ampliar por sí solas las claves API ya existentes: no reciben `knowledge.skill.*` hasta que su dueño las edite (mismo criterio que W3b del plan de `work`).

## Plan de implementación

1. Plan, R-ids `SK1…` en SPEC, CONTEXT_MAP y ADR. Dejar escrito en el plan cómo se extiende `decide` para versiones de skill y cuál es la identidad del agente que usará SPRINT-014.
2. Tests de dominio de `Skill` y `SkillVersion` primero (versión semántica, estados, transiciones, nivel y público por defecto), luego los agregados puros.
3. Migración expand, adaptadores Ecto y stores en memoria para tests; `mix ddd.check_migrations --lock` tras revisar.
4. Casos de uso `Publish`, `List`, `Get` con autorización en el borde (`Mcp.ToolKit`) y reglas de dominio dentro; custody para el paquete (fuera de transacciones con locks).
5. Extender `decide` y la cola de revisión del dueño a versiones de skill.
6. Tool `skill` (`publish`, `list`, `get`) con descripciones claras para el agente, `help` y `hints` actualizados; permisos y etiquetas en la pantalla de claves.
7. Tests de la descarga de revisión y del historial; SPEC, CONTEXT_MAP y `scripts/verify.sh`.

## Decisiones ya tomadas

- Mismo repo: `tejente`, contexto `knowledge`, módulo nuevo `skills`.
- Publica quien escribe en el área; aprueba el dueño del área con el flujo de `decide`, no hay uno propio.
- La confirmación del envío por la persona basta como aceptación de scripts: sin detección ni revisión extra; la responsabilidad del código es de quien publica y de quien aprueba.
- El dueño (y quien publicó) puede descargar la versión pendiente para probarla; ningún tercero.
- `level` y `audience` los define el dueño del área; en este sprint solo se almacenan.
- «Obligatoria» nunca bloqueará a un agente (se aplica en SPRINT-014).
- Una tool `skill` con `action`, como `work`, `custody` y `handoff`.
- El paquete se guarda en custody; no se modifica el comportamiento de custody.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Quien escribe en el área publica una versión y queda `pending`, sin versión oficial; sin `confirm: true` la publicación se rechaza con un error que lo dice — test del caso de uso y de la tool.
- [ ] Una versión semántica igual o menor que la última publicada se rechaza; una mayor entra — test.
- [ ] El dueño del área aprueba con `decide` y la versión pasa a `approved`; rechazar la deja `rejected`; quien no puede decidir en el área recibe el error de permisos — test.
- [ ] `list` y `get` nunca devuelven skills de un área invisible y responden igual que a una inexistente (`not_found`) — test.
- [ ] `list` ofrece solo la última versión `approved`; una `pending` no aparece como ofrecible — test.
- [ ] Descarga de revisión: quien publicó y el dueño del área reciben el paquete con su hash; cualquier otro actor recibe `not_found`; cada descarga queda en el historial con actor y hora — test.
- [ ] El hash devuelto coincide con el del documento de custody del paquete — test.
- [ ] `level` por defecto `optional` y `audience` por defecto todos los agentes del área; ambos se guardan y se devuelven sin otros efectos — test.
- [ ] Reintentar `publish` con el mismo `requestId` no crea otra versión — test.
- [ ] Las claves API existentes no reciben `knowledge.skill.*` solas — test.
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

Comprobación manual de Ricardo tras el merge (no la hace el ejecutor): en una red de simulación, nunca la de Laura, publicar una skill desde un agente, descargarla para revisión como dueño y aprobarla.

## Riesgos y límites

- Sprint grande (L): si el plan descubre que `decide` no admite otro tipo de objeto sin un cambio profundo, bloquear y avisar en vez de improvisar.
- Una skill puede traer scripts que se ejecutan en el ordenador del empleado; este sprint no instala nada, solo guarda y ofrece la descarga de revisión a dos tipos de actor.
- No tocar la red de Laura, producción, secretos ni despliegue; ninguna llamada real a servicios externos desde el ejecutor ni CI.
- Migración nueva (tablas nuevas sin backfill): se revierte borrando las tablas en un release posterior.
- No cambiar el comportamiento de custody, claims, work ni handoffs existentes.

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
- Inicio: 2026-12-17T15:01:56+01:00
- Rama: sprint/sprint-013-skills-nucleo-de-versiones
- PR: PR 35
- Fin: 2026-12-17T15:27:33+01:00

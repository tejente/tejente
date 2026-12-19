---
id: SPRINT-022
title: "Entidades 2/3: enlaces con claims, works y gaps, deduplicación, fusión y aviso en search"
slug: entidades-enlaces-dedupe-y-fusion
status: done
priority: 33
created_at: 2026-12-17
depends_on: [SPRINT-021]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, entities, links, dedupe, search]
---

# SPRINT-022 — Entidades 2/3: enlaces con claims, works y gaps, deduplicación, fusión y aviso en search

## Objetivo

Un agente que pregunta por un cliente o proyecto recibe, desde la ficha de la entidad, todo lo que cuelga de ella (claims, works abiertos, gaps); dos agentes no crean la misma entidad dos veces, dos entidades duplicadas se fusionan sin perder enlaces, y `search` avisa de que existe la entidad sin cambiar su intención.

## Contexto

Segundo sprint del work `work_bd30a1d9-b77a-4224-a990-c5c03d014b43`. Depende del SPRINT-021 (módulo `entities`, tool `entity`, tipos, permisos). Lee el plan `docs/plans/2026-12-17-entities.md` y su ADR.

- Los nodos externos `"kind:id"` de la tool `link` (p. ej. `project:benimaclet`) existen sin ficha: aquí se asocian a una entidad cuando coinciden (decisión de Ricardo, 2026-12-17: siguen valiendo y no hay migración forzosa).
- Patrón del aviso en `search`: la sección etiquetada del work (W12 en `docs/plans/2026-12-15-work-tools.md`): `search` nunca devuelve entidades como resultados; añade una sección aparte.
- Duplicados de claims en `propose` (`similar`, `possibleDuplicate`, ADR-042) como modelo del aviso al crear.
- Riesgo principal declarado en el work: si una entidad se parte en dos, el conocimiento se parte con ella.

## Alcance

### Dentro

- Tabla `knowledge.entity_links` (`entity_id`, `type` claim/work/gap, `target_id`, `network_id`, RLS), migración expand y `migrations.lock`. Los enlaces con un objetivo que el lector no ve no aparecen en lo que ve y no revelan que existe.
- `entity link` y `entity unlink` (claim, work o gap), con `requestId`; quien escribe en el área de la entidad puede enlazar objetivos que él mismo ve; idempotente (el mismo enlace no se duplica).
- `entity get` completo: ficha, historial y lo que cuelga (hasta 20 claims activas, works abiertos y gaps abiertos que el actor ve, con totales), con la misma regla de visibilidad.
- Deduplicación al crear: error `duplicate_external_id` ya existente (SPRINT-021) y un aviso `similar` (hasta 3 entidades del mismo tipo y área cuyo nombre o alias normalizado —minúsculas, sin acentos ni signos— coincide o contiene al nuevo con un umbral determinista), con `dryRun` como `propose`. Sin llamadas a ningún modelo ni coste.
- `entity merge` (`from`, `into`, motivo obligatorio): solo el dueño del área o quien administra la red; ambas del mismo área y tipo; la superviviente gana los alias de la absorbida (y su nombre como alias), la unión de enlaces sin duplicados, y el historial de ambas queda enlazado. La entidad absorbida queda como redirección: pedir su id devuelve la superviviente con un aviso. Se rechaza si el `external_id` de ambas difiere y ambas lo tienen; si solo una lo tiene, se conserva.
- Nodos externos `kind:id` de `link` (alias de `from`): si `kind` coincide con el nombre de un tipo declarado y `id` con el `external_id` o con un alias de exactamente una entidad visible, `link` asocia además esa entidad (`entity_links` hacia la claim destino) y lo dice en la respuesta; si hay 0 o varias coincidencias, funciona como hasta ahora y, si hay varias, avisa de la ambigüedad sin elegir.
- Aviso en `search`: cuando el texto de la pregunta coincide con el nombre, un alias o el identificador externo de entidades que el actor ve (comparación determinista, sin modelo), la respuesta añade `entities` (hasta 3: id, nombre, tipo, área y recuentos de lo que cuelga) con una guía de leer su ficha con `entity get`. Nunca entra en `results`; no cambia `outcome` ni crea gaps.
- Historial y eventos nuevos (`EntityLinked`, `EntityUnlinked`, `EntityMerged`) sin texto de claims en su carga.
- SPEC `EN…`, CONTEXT_MAP, `help` y `hints`.

### Fuera

- Dividir una entidad (no hay `split`; queda dicho en el ADR como riesgo y límite).
- Enlazar punteros y personas con contacto (work de punteros).
- Catálogo al conectarse, panel web, borrado y purga (SPRINT-023).
- Similitud semántica con embeddings o con un modelo.

## Plan de implementación

1. Tests de dominio de enlaces, normalización de nombres, fusión (alias, enlaces, redirección) y resolución de nodos `kind:id`.
2. Migración expand de `entity_links`, adaptadores y stores en memoria.
3. Casos de uso `Link`, `Unlink`, `Get` completo y `Merge`, con autorización en el borde y reglas de dominio dentro.
4. Aviso `similar` y `dryRun` en `Create`.
5. Asociación de nodos externos en `Graph.Application.Link` sin cambiar su contrato para quien no tenga entidades.
6. Sección `entities` de `search` (sin tocar `results`, `outcome` ni el registro de gaps).
7. Tool `entity` (`link`, `unlink`, `merge`, ampliación de `get` y `create`), `help`, `hints`, SPEC y `scripts/verify.sh`.

## Decisiones ya tomadas

- Gobierno: enlazar, editar y buscar con permiso de escritura en el área; fusionar solo el dueño del área o quien administra la red (Ricardo, 2026-12-17; la fusión es destructiva en el sentido de que una id deja de existir).
- Fusión conserva enlaces e historial y deja redirección; no hay `split`.
- Los nodos externos `kind:id` siguen valiendo; si coinciden con una entidad, se asocian a ella sin migración (Ricardo, 2026-12-17).
- Similares y aviso en `search` son deterministas (sin modelo ni coste). (Decisión de planificación; si el uso real muestra demasiado ruido, se valora una versión semántica en otro sprint.)
- `search` solo avisa: no cambia su intención (regla de una intención por tool).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Enlazar una claim, un work y un gap a una entidad y verlos en `entity get`; quien no ve el área de la claim no la ve en el `get` y no sabe que existe — tests.
- [ ] El mismo enlace dos veces deja uno solo; desenlazar lo quita — tests.
- [ ] Crear «Hospital La Fe» cuando existe «Hosp. La Fe» (o un alias idéntico) devuelve `similar` con la existente; con `dryRun` no crea nada — tests.
- [ ] Fusionar dos entidades duplicadas deja una con los alias y enlaces de ambas sin repetir, un historial que cita la fusión, y el id absorbido devuelve la superviviente con aviso; quien no es dueño del área ni administrador no puede fusionar — tests.
- [ ] Un `link` con origen `project:benimaclet` que coincide con exactamente una entidad la asocia y lo dice; con dos coincidencias avisa de la ambigüedad; sin coincidencias se comporta como antes — tests y los tests existentes de `link` sin cambios.
- [ ] `search` sobre «¿qué sabemos del cliente Hospital La Fe?» devuelve `entities` con su ficha resumida sin añadirla a `results`, sin cambiar `outcome` y sin crear gap; un agente que no ve el área no recibe el aviso — tests.
- [ ] Ningún evento ni historial nuevo contiene texto de claims — test sobre las cargas.
- [ ] La migración es solo expansión y `mix ddd.check_migrations` pasa; los tests de `search`, `link` y `propose` existentes pasan sin cambios — `scripts/verify.sh` verde.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: dos entidades casi iguales, fusionarlas, preguntar por ellas con `search`.
- Resultado esperado: una sola ficha con todo lo enlazado y el aviso en la pregunta.

## Riesgos y límites

- Qué podría romperse: el contrato de `link` para los nodos `kind:id` y el coste de calcular el aviso en cada `search` (debe ser una consulta indexada por nombre normalizado y alias, no un barrido).
- Qué no debe tocarse bajo ningún concepto: `results`, `outcome` y el registro de gaps de `search`; eventos congelados; producción.
- Migraciones, cambios de esquema o de API pública: sí, una tabla nueva y campos añadidos a respuestas existentes (`entities` en `search`); se revierte quitando la tabla y la sección en una release posterior.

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
- Inicio: 2026-12-17T21:48:52+01:00
- Rama: sprint/sprint-022-entidades-enlaces-dedupe-y-fusion
- PR: PR 44
- Fin: 2026-12-17T22:12:54+01:00

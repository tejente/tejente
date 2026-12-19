---
id: SPRINT-023
title: "Entidades 3/3: catálogo al conectarse, panel en árbol, borrado con purga y aceptación"
slug: entidades-catalogo-panel-y-borrado
status: done
priority: 32
created_at: 2026-12-17
depends_on: [SPRINT-022, SPRINT-017]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [knowledge, entities, web, privacy, acceptance]
---

# SPRINT-023 — Entidades 3/3: catálogo al conectarse, panel en árbol, borrado con purga y aceptación

## Objetivo

Los agentes y las personas descubren qué entidades existen (filtrado por permisos), se ven en un panel área → tipo → entidades, y borrar una entidad por protección de datos elimina su ficha y sus claims exclusivas, purga todo texto derivado y deja solo una lápida. Cierra el criterio de aceptación del work.

## Contexto

Tercer sprint del work `work_bd30a1d9-b77a-4224-a990-c5c03d014b43`. Depende del SPRINT-022 y del SPRINT-017 (infraestructura de idioma: los textos nuevos del panel salen por Gettext, msgid en inglés, y `mix gettext.check` debe seguir verde). Lee el plan `docs/plans/2026-12-17-entities.md` y su ADR.

- Es talla L: si el ejecutor ve que no cabe en dos rondas, debe bloquear y proponer partirlo (catálogo y panel / borrado y aceptación), no recortar el alcance en silencio.
- Precedente de purga: `Knowledge.Shared.Application.PurgeNetwork` (borra una red entera; el vault se toca fuera de la transacción). El borrado de una entidad es más fino: purga lo que viene de sus claims exclusivas.
- Tablas del contexto con texto derivado de claims, a inventariar: `events`, `claim_states` (historial), `vector_index`, `lexical_index`, `question_cache`, `answer_verdicts`, `claim_fragments` y `document_fragments` (por posibles enlaces), `usage_log`, `notice_outbox`, `idempotency`, `edges`, `handoffs` y `work_items` (por referencias).
- Decisión previa: Tejente no copia datos personales; el borrado debe poder garantizar que no queda texto de lo borrado.

## Alcance

### Dentro

- Catálogo: `whoami` y/o `list_areas` (decidir en el plan cuál, sin romper sus contratos) devuelven, por área visible, los tipos de entidad declarados y cuántas entidades hay de cada uno, filtrado por permisos: si no ves el área, no sabes que tiene clientes.
- Panel web `/n/:network/entities`: árbol área → tipo → entidades, buscador, ficha con enlaces (de SPRINT-022), alta y edición para quien escribe, gestión de tipos para el dueño, y declaración de sistema confiable solo para el administrador. Estilo y accesibilidad del resto de pantallas (390 px, foco, contraste), textos por Gettext, entrada en el menú y refresco en vivo si el resto del panel lo hace.
- `entity delete` (motivo obligatorio, `requestId`): solo el dueño del área o quien administra la red. Se borra la ficha y las claims que cuelgan solo de esa entidad; las que cuelgan de varias entidades se desenlazan; los works y gaps enlazados se desenlazan sin borrarse. Respuesta que dice qué se borró y qué se desenlazó.
- Purga: del texto de la entidad y de las claims borradas en eventos, historial, índices vectorial y léxico, caché de preguntas y veredictos, usos y avisos pendientes, con el inventario completo de tablas escrito en el plan y un test que falla si una tabla con texto derivado queda fuera. Lo que no se puede reescribir sin romper la cadena de eventos se sustituye por una carga neutra (sin texto).
- Lápida: un registro sin datos (id, tipo, área, quién, cuándo, motivo, recuentos de lo borrado y lo desenlazado); su `entity get` devuelve `gone` con la lápida.
- Vault: si alguna claim borrada tenía fragmentos de documentos, se desenlazan; los documentos de custody no se tocan.
- Skill de red `system` y punteros quedan fuera, pero `entity get` ya muestra el campo de punteros vacío para el work siguiente.
- Aceptación del work completa en una red de simulación (test `EN-ACCEPT`).

### Fuera

- Borrar documentos de custody o a la persona miembro (solo la entidad).
- Punteros, pipelines y webhooks.
- Retención programada o borrado masivo.
- La skill de red `system` (work `work_7ff6d460…`).

## Plan de implementación

1. Inventario de tablas con texto derivado y diseño de la purga en el plan; tests de la purga primero (por tabla).
2. Catálogo en `whoami`/`list_areas` con tests de visibilidad.
3. Caso de uso `Delete` (reglas de exclusividad, desenlazado, lápida), purga fuera de bloqueos largos y sin llamadas externas dentro de la transacción; vault no se toca.
4. Tool `entity` (`delete`), `help`, `hints`, permisos y errores.
5. Panel web (lista/árbol, ficha, alta, edición, tipos, confianza) y sus tests LiveView con Gettext.
6. Test de aceptación `EN-ACCEPT` con Postgres real en una red creada por el propio test.
7. SPEC, CONTEXT_MAP, ADR actualizado, `mix gettext.check`, `scripts/verify.sh`.

## Decisiones ya tomadas

- Borrar: solo claims exclusivas; las compartidas se desenlazan; purga total de texto con lápida sin datos (Ricardo, 2026-12-17).
- Borrar lo hace el dueño del área o quien administra la red, con motivo (Ricardo, 2026-12-17).
- Catálogo filtrado por permisos; el panel es árbol área → tipo → entidades (work).
- Un sistema confiable solo lo declara el administrador, también en el panel (Ricardo, 2026-12-17).
- Los textos de agente (tool `entity`) siguen en inglés fijo; los de pantalla, por Gettext.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Un área declara «cliente» y otra «proyecto»; se crean entidades con alias e identificador externo y se enlazan claims, un work y un gap — test de aceptación en red de simulación.
- [ ] Un agente sin acceso al área de clientes no ve el tipo ni las entidades en el catálogo; uno con acceso las ve en el catálogo y en el panel — tests.
- [ ] `entity search` encuentra por alias y por identificador externo; `entity get` devuelve la ficha completa — test.
- [ ] Una entidad casi duplicada avisa de la similar y la fusión conserva enlaces — test.
- [ ] `search` sobre el cliente avisa de que existe la entidad — test.
- [ ] Borrar la entidad elimina su ficha y solo sus claims exclusivas, desenlaza las compartidas y los works y gaps — test.
- [ ] Tras borrar, una consulta a eventos, historial, índices vectorial y léxico, caché de preguntas y veredictos no encuentra el texto de lo borrado, y existe la lápida sin datos — test que recorre las tablas del inventario.
- [ ] Borrar lo rechaza quien no es dueño del área ni administrador — test.
- [ ] Un sistema confiable solo lo declara el administrador, también desde el panel — test.
- [ ] El panel funciona a 390 px, con foco visible, y `mix gettext.check` pasa — tests y comprobación.
- [ ] `scripts/verify.sh` termina con `verify: all green`; ningún test de paridad ni evento congelado cambia.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix gettext.check
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar en dev con una red de pruebas: panel, alta, enlaces, fusión y borrado; después buscar el texto borrado.
- Resultado esperado: sin rastro del texto en búsqueda ni en historial, y la lápida visible para quien administra.

## Riesgos y límites

- Qué podría romperse: la cadena de eventos si se reescriben cargas (hay que sustituirlas, no borrarlas); índices que se reconstruyen desde claims; filtrar el catálogo en `whoami` si se calcula por red y no por actor.
- Qué no debe tocarse bajo ningún concepto: la cadena de eventos de otros streams, claims no exclusivas, documentos de custody, producción y secretos.
- Migraciones, cambios de esquema o de API pública: posible migración expand para la lápida y campos nuevos en `whoami`/`list_areas`; se revierte quitando lo añadido en una release posterior.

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
- Inicio: 2026-12-17T22:28:29+01:00
- Rama: sprint/sprint-023-entidades-catalogo-panel-y-borrado
- PR: PR 45
- Fin: 2026-12-17T23:14:43+01:00

---
id: SPRINT-027
title: "Punteros 4/4: sugerencias semánticas, retirada al borrar la entidad, purga del contacto y aceptación"
slug: punteros-sugerencias-purga-y-aceptacion
status: done
priority: 28
created_at: 2026-12-17
depends_on: [SPRINT-026]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, pointers, search, privacy, acceptance]
---

# SPRINT-027 — Punteros 4/4: sugerencias semánticas, retirada al borrar la entidad, purga del contacto y aceptación

## Objetivo

Al proponer una claim, el sistema sugiere los punteros existentes que encajan con su texto (sin enlazar nada solo); borrar una entidad retira sus punteros y purga el contacto personal guardado en ellos; y queda comprobada de principio a fin la aceptación completa del work.

## Contexto

Último sprint del work `work_727af366-0e23-46a4-8915-c1d090bb7cf1`. Depende del SPRINT-026 (y por tanto de 024 y 025). Lee `docs/plans/2026-12-17-pointers.md`, el plan de entidades y el inventario de purga que dejó SPRINT-023.

- Las sugerencias son semánticas: usan los embeddings ya existentes, porque el léxico falla con sinónimos como existencias/stock (decisión de Ricardo, 2026-12-17). Esto difiere de entidades, donde el aviso en `search` es léxico: no hay que alinearlos.
- Patrón de la sugerencia: `propose` ya devuelve `similar` (hasta 3 claims, similitud ≥ 0,75, ADR-042) y el import sugiere enlaces (IN13). El vector de la claim que se propone ya se calcula para eso.
- Coste de IA: todo cálculo de embeddings se registra con los sensores (ADR-048); ninguna llamada externa dentro de una transacción con locks.
- Borrado de entidad (SPRINT-023): purga eventos, historial, índices, caché y veredictos y deja lápida; el inventario de tablas con texto derivado debe incluir ahora las de punteros.
- Decisión de privacidad: el contacto de una persona externa vive en el puntero, marcado como dato personal; borrar la entidad persona purga ese contacto (Ricardo, 2026-12-17).

## Alcance

### Dentro

- Vector por puntero: se calcula a partir de `name` + `description` al aprobarse y al editarse la descripción, se guarda en el índice vectorial con `kind: pointer` y el área del puntero, y se quita al retirarlo. El cálculo ocurre fuera de transacciones con locks y registra su coste con la operación `embed_pointer`.
- Sugerencias al proponer una claim: `propose` (también `dryRun`) añade `suggestedPointers` (hasta 3; id, nombre, descripción corta, tipo del destino y similitud, con umbral configurable por red, 0,75 por defecto) comparando el vector de la claim con los punteros activos, visibles para el actor y con destino visible; nunca enlaza solo, no cambia el resultado de la propuesta y un fallo del cálculo deja la lista vacía sin romper nada. Con `pointer link` el autor puede aceptarla.
- Retirada al borrar la entidad destino: el borrado de una entidad (SPRINT-023) llama a un puerto `DestinationPurger` implementado por `pointers` dentro de la misma operación: retira cada puntero cuyo destino es esa entidad (motivo «destino borrado»), elimina sus enlaces, borra su vector y vacía el `contact` y los demás campos personales de sus revisiones, dejando solo una lápida sin datos del puntero (id, quién, cuándo). Al volver el borrado ya no queda contacto en ningún sitio.
- Inventario de purga de entidades ampliado: `pointers`, `pointer_revisions`, `pointer_links` y el vector `kind: pointer` entran en el test que recorre las tablas con texto derivado; el test falla si falta alguna.
- Ajuste de red `pointer_suggestion_threshold` (0,75 por defecto) sin pantalla.
- Prueba de aceptación completa `PT-ACCEPT` con Postgres real en una red de simulación (la del work): declarar el tipo sistema y crear la entidad ERP; proponer y aprobar el puntero; enlazarlo a dos claims con notas distintas y comprobar la respuesta de cada una; cambiar la descripción en un solo sitio y que ambas lo vean; cambiar instrucciones y ver que rige la versión anterior hasta aprobarla; un destino persona miembro que deriva a handoff y uno de sistema que indica MCP y skill; quien no ve la entidad destino no ve el puntero; marcar roto y comprobar panel, aviso y gap; una claim nueva que encaja con la descripción del puntero lo sugiere con un sinónimo; borrar una entidad persona externa que retira el puntero y purga el contacto; la migración de los 2 antiguos y `close_gap` con puntero nuevo.
- ADR y SPEC `PT…` actualizados con el estado final, y la claim resultante del work según la regla general de peticiones (la deja la sesión de planificación al cerrar el work, no este sprint).

### Fuera

- Sugerir punteros en el import (`ingest`) o en `search`.
- Cambiar la caducidad global de entidades (otro sprint) o añadir un ancla de handoff propia.
- Ejecutar nada en la red de Laura o en producción.

## Plan de implementación

1. Tests de la sugerencia (umbral, límite 3, visibilidad por área y por destino, fallo tolerado) y del puerto `DestinationPurger` primero.
2. Vector por puntero: cálculo, almacenamiento `kind: pointer`, coste registrado y baja al retirar.
3. `suggestedPointers` en `Propose` (con `dryRun`) y ajuste de red del umbral.
4. Puerto `DestinationPurger` en entidades y su implementación en `pointers`; ampliar el inventario de purga y su test.
5. `PT-ACCEPT` con Postgres real; ajustes finales de SPEC, CONTEXT_MAP y ADR.
6. `help`/`hints`, `mix gettext.check` si se tocó algún texto de pantalla, `scripts/verify.sh`.

## Decisiones ya tomadas

- Sugerencias semánticas con los embeddings existentes, hasta 3, nunca enlazan solas (Ricardo, 2026-12-17).
- Si se borra la entidad destino, el puntero se retira automáticamente y se purga su contacto personal (Ricardo, 2026-12-17).
- La purga ocurre en la misma operación del borrado (puerto síncrono), para que al terminar no quede contacto; no por un evento posterior. (Decisión de planificación; revisable en la revisión del sprint.)
- El umbral de similitud empieza en 0,75, como los duplicados de claims, y es un ajuste de red.
- El coste de embeddings de punteros se registra con los sensores de IA.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Proponer una claim cuyo texto usa un sinónimo de la descripción de un puntero (existencias/stock) devuelve `suggestedPointers` con ese puntero y no lo enlaza; con `dryRun` no crea nada — tests.
- [ ] Hay como máximo 3 sugerencias, ninguna por debajo del umbral, ninguna de un puntero retirado, invisible o con destino invisible; un fallo del cálculo no rompe `propose` — tests.
- [ ] El coste del embedding de un puntero queda registrado con la operación `embed_pointer` — test.
- [ ] Borrar una entidad persona externa retira los punteros que la tienen de destino, elimina sus enlaces y su vector, y deja vacío el `contact` en todas sus revisiones; una consulta a todas las tablas del inventario no encuentra el contacto — test.
- [ ] El test de inventario de purga falla si se añade una tabla de punteros con texto sin incluirla — test.
- [ ] `PT-ACCEPT` recorre los pasos del work (alta, aprobación, dos claims con notas distintas, un solo sitio de cambio, revisión pendiente, handoff y MCP+skill, visibilidad, roto con aviso y gap, sugerencia, borrado con purga, migración y `close_gap`) en una red creada por el propio test, nunca la de Laura — test de aceptación.
- [ ] Los tests de SPRINT-021 a 026 pasan sin cambios; `mix ddd.check_migrations` pasa; `scripts/verify.sh` termina con `verify: all green`.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix gettext.check
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar en una red de pruebas: puntero con descripción «existencias de material», proponer una claim con «stock»; borrar la entidad de una persona externa.
- Resultado esperado: la sugerencia aparece, el puntero se retira al borrar la entidad y ninguna tabla conserva el correo.

## Riesgos y límites

- Qué podría romperse: el coste de embeddings en cada edición de descripción, la sincronía entre el borrado de la entidad y la retirada de punteros (debe ser atómica o reintentable sin dejar contacto), y el límite de transacciones sin llamadas externas.
- Qué no debe tocarse bajo ningún concepto: la forma de los resultados de `propose` más allá de añadir `suggestedPointers`; el índice vectorial de claims y fragmentos; eventos congelados; producción, secretos y la red de Laura.
- Migraciones, cambios de esquema o de API pública: posible migración expand para el ajuste del umbral y la lápida de puntero, y un campo añadido a la respuesta de `propose`; se revierte quitándolos en una release posterior.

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
- Inicio: 2026-12-18T05:25:54+01:00
- Rama: sprint/sprint-027-punteros-sugerencias-purga-y-aceptacion
- PR: PR 49
- Fin: 2026-12-18T05:56:41+01:00

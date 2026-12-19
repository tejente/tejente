---
id: SPRINT-035
title: "Pending 1/3: tool pending de solo lectura con sus fuentes de pendientes"
slug: pending-tool-y-fuentes
status: done
priority: 20
created_at: 2026-12-17
depends_on: [SPRINT-034]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [pending, mcp, handoffs, read-only]
---

# SPRINT-035 — Pending 1/3: tool pending de solo lectura con sus fuentes de pendientes

## Objetivo

Un agente o una persona llama a la tool `pending` al conectarse y recibe, en una sola respuesta ordenada y agrupada, todo lo que le espera (handoffs sin acusar, propuestas y disputas que decidir, gaps, works asignados, documentos sin leer y lo que caduca pronto), cada elemento con la acción que lo cierra, sin ejecutar nada.

## Contexto

Primero de tres sprints del work `work_f3e1d1ba-9cfc-4cfa-bf2f-96b7d48aab48` («Tool pending: qué me espera a mí, sin abusar de los handoffs»; red muse, área producto). Lee el work con `work get` (la red es la fuente de verdad): su descripción fija el modelo.

- Problema de Ricardo: se abusa de los handoffs como bandeja universal. Un agente que entra pesca sus pendientes en cinco sitios (`inbox`, `explore to_review`, gaps, works, custody) y entra a ciegas. El handoff es pasar el testigo, no la lista de pendientes.
- Hoy ya existen las piezas, cada una por su lado: `Knowledge.Handoffs.Application.PendingHandoffs` e `Inbox` (HO4, HO8), `Knowledge.Search.Application.ListPending` y `ReviewQueue` (propuestas, disputas, gaps y caducidades de las áreas que decide el actor), `Knowledge.Documents.Application.PendingDocuments` (CU15), `Knowledge.Work.Application.Search` y `whoami` (que ya devuelve `pending_handoffs` y `pending_documents`).
- Este sprint hace la tool con sus fuentes leyendo directamente de esas piezas (correcta y simple); SPRINT-036 le pone debajo la bandeja preparada por eventos para que sea barata en cada conexión.
- Regla de la red (claim `claim_b6f5a277…`): una intención por tool; se crea la tool `pending` (aparte de `whoami`), solo lectura. No se tocan `handoff`, `decide`, `work` ni `custody`: pending ordena y apunta, no decide ni acusa.
- Lo invisible no existe: solo pendientes de áreas y entidades que quien llama ve (`Context.can_see_area?`).
- Leer `tejente/CLAUDE.md` y `AGENTS.md`, y el patrón de tool de solo lectura de `work`/`skills`.

## Alcance

### Dentro

- Plan `docs/plans/2026-12-17-pending.md` con los tres cortes, R-ids `PN1…` en `docs/SPEC.md`, `docs/CONTEXT_MAP.md` y ADR con el siguiente número libre al escribirlo, que fije el modelo de ítem y la extensibilidad.
- Módulo `pending` dentro del contexto `knowledge` (boundary respetado): caso de uso `Pending` y un comportamiento `PendingSource` (cada fuente da sus ítems para un actor y una clave y declara los eventos que la afectan; SPRINT-036 lo usa para mantener la bandeja). Fuentes nuevas se añaden registrándolas, sin tocar el caso de uso.
- Ítem: `type`, `id` del objeto, `summary` (una línea, solo lo que quien llama ya puede ver), `area` si la hay, `since` y antigüedad, `urgency` (`blocks`: bloquea a otros; `expires`: caduca pronto, con fecha; `normal`) y `closes_with`: la tool, acción y argumentos que lo cierran (`decide`, `handoff` con acuse, `work`, `custody get`, `report_gap`...). Nada se ejecuta dentro de `pending`.
- Fuentes de este sprint:
  - `handoff`: handoffs recibidos sin acusar por esta clave (HO4); los enviados por quien llama no cuentan.
  - `decision`: propuestas de claims, cambios, movimientos y disputas de las áreas que decide quien llama (misma regla de quién decide que `ReviewQueue`); solo si es dueño o tiene delegación.
  - `gap`: gaps asignados a quien llama o abiertos en sus áreas.
  - `work`: works asignados a quien llama en estado `open`, `in_progress` o `blocked`; si el work tiene un handoff de asignación sin acusar, es **un solo ítem** (el work) y no dos.
  - `document`: documentos de custody dirigidos o compartidos que esta clave no ha descargado (CU15).
  - `expiring`: claims de sus áreas que caducan dentro de la ventana (la de `ReviewQueue`) y handoffs próximos a vencer.
- Orden: primero lo que bloquea a otros (decisiones y handoffs), después lo que caduca (por fecha), después el resto (por antigüedad). Agrupado por tipo con `totals` completos por tipo y total general; `types` y `area` como filtros opcionales; `limit` ≤ 20 por página y `nextCursor` coherente con el orden; los totales no dependen de la página.
- Resumen sin lista: `summary: true` devuelve solo los totales (por tipo, por urgencia y general), el ítem más antiguo y el de caducidad más cercana de cada tipo, y ningún ítem; es la llamada barata pensada para el arranque de cada conexión, y el agente pide después la lista (o un tipo) si le hace falta. Los totales son exactos con miles de ítems y no se recortan: nunca hay un tope que oculte pendientes, solo páginas.
- Pista de lote: cuando un grupo de ítems admite cierre en lote (hoy, `decide` de propuestas que el sistema marca como aprobables en lote, DQ4), `closes_with` lo dice (`batch: true` con los ids que caben) y `pending` no ejecuta nada; los tipos que se deciden uno a uno (versiones de skill, punteros) no llevan la pista.
- Visibilidad comprobada al leer: ni ítems ni totales cuentan lo que quien llama no ve; un agente sin acceso al área no ve sus pendientes (incluidos los de su persona fuera de su clave, SPRINT-029).
- Permiso `knowledge.pending.read` declarado en `Application.Permissions` y en `config :shared, Shared.Permissions`, con etiqueta en la pantalla de claves; las claves existentes no lo ganan solas. Cada fuente exige además el permiso de lo que lista (un agente que no puede leer works no recibe ítems de works).
- `whoami` conserva `pending_handoffs` y `pending_documents` tal cual (compatibilidad) y su texto de ayuda recomienda llamar a `pending` al entrar.
- Descripciones de la tool, `help` (`mcp/help/catalog.ex`) y `hints` (inglés), operaciones en inglés, con errores de entrada que dicen el campo y la vía correcta (ADR-049).

### Fuera

- La bandeja preparada por eventos y su reconstrucción (SPRINT-036).
- Pendientes de otros agentes y la suma por persona en el panel; fuentes de skills atrasadas, punteros y peticiones de acceso; pantalla «Hoy» (SPRINT-037).
- Fases de workflow con responsable (work «Pipelines de works»; aún no existe).
- Decidir, acusar o cerrar desde `pending`; notificaciones push (`listen`, eventos MCP).
- Cambiar que asignar un work envíe un handoff (acusarlo lo arranca; no se toca aquí).

## Plan de implementación

1. Plan, R-ids `PN1…`, CONTEXT_MAP y ADR (sin código) y commit; dejar escrito el comportamiento `PendingSource` y cómo se añade una fuente.
2. Tests de dominio primero: orden, urgencia, agrupación y totales, un solo ítem para work con handoff, ítem sin ejecutar nada.
3. Fuentes una a una sobre los casos de uso existentes, sin duplicar sus reglas de quién decide ni de visibilidad.
4. Caso de uso `Pending` con filtros, paginación y totales; autorización en el borde (`Mcp.ToolKit`).
5. Tool `pending`, esquema, `help`, `hints`, permiso y etiqueta de la pantalla de claves; ajuste del texto de `whoami`.
6. SPEC, CONTEXT_MAP, `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- `pending` es solo lectura, aparte de `whoami`, con operaciones en inglés; ordena y apunta, no decide ni acusa (Ricardo, 2026-12-17).
- Devuelve la lista completa y ordenada de lo que espera: handoffs sin acusar, propuestas por decidir si es dueño, gaps asignados o de sus áreas, works asignados, documentos en custody sin leer y elementos que caducan pronto; cada uno con tipo, antigüedad, urgencia y qué acción lo cierra (Ricardo, 2026-12-17).
- Orden: primero lo que bloquea a otros (decisiones, handoffs), después lo que caduca, después el resto; agrupado por tipo con totales; filtros opcionales por tipo y área (Ricardo, 2026-12-17).
- Lo invisible no existe: solo pendientes de áreas y entidades visibles para quien llama (Ricardo, 2026-12-17).
- Los handoffs vuelven a ser solo relevo (Ricardo, 2026-12-17): `pending` es el lugar donde se mira qué espera.
- Con miles de pendientes no se devuelven todos de golpe: totales exactos siempre, páginas de hasta 20 en el orden de urgencia y un resumen barato para el arranque; no hay tope que oculte pendientes (Ricardo, 2026-12-17).
- Propuestas de planificación: este sprint lee de las fuentes existentes (la bandeja llega en SPRINT-036); un work con handoff de asignación sin acusar es un solo ítem; se conservan los contadores de `whoami`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] En una red de simulación: un handoff sin acusar, una propuesta en un área de la que el agente es dueño, un gap asignado, un work asignado y un documento en custody sin leer; `pending` devuelve los cinco agrupados con totales, antigüedad y la acción que cierra cada uno — test de MCP.
- [ ] Tras acusar el handoff y decidir la propuesta con sus tools, `pending` ya no los lista — test.
- [ ] `pending` no cambia estado ni emite eventos de dominio — test.
- [ ] Un agente sin acceso al área no ve sus pendientes ni cuentan en los totales; el mismo `not_found` en un filtro por un área que no ve — tests de visibilidad.
- [ ] Un work asignado con handoff de asignación sin acusar aparece una sola vez — test.
- [ ] El orden es decisiones y handoffs, después lo que caduca por fecha, después el resto por antigüedad; los totales no cambian con `limit` ni con el filtro de página y `nextCursor` no repite ni omite ítems — tests.
- [ ] `summary: true` devuelve solo totales, el más antiguo y el que caduca antes de cada tipo y ningún ítem; con varios miles de ítems los totales son exactos y la respuesta no crece con ellos — test.
- [ ] Con varios miles de pendientes, la primera página trae los 20 más urgentes, `nextCursor` recorre el resto sin repetir ni omitir y la suma de las páginas es el total — test.
- [ ] Un grupo de propuestas aprobables en lote lo indica en `closes_with` con los ids; las versiones de skill y los punteros no — test; `pending` no ejecuta el lote.
- [ ] Una clave sin el permiso de una fuente no recibe sus ítems; las claves existentes no ganan `knowledge.pending.read` solas — tests.
- [ ] `whoami`, `inbox`, `explore to_review` y `work search` responden igual que antes — tests de contrato existentes.
- [ ] Todo en redes de simulación creadas por el test, nunca la de Laura; `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: dejar un pendiente de cada tipo para un agente y llamar a `pending`; resolver dos con sus tools y volver a llamar.
- Resultado esperado: la primera llamada los lista agrupados con la acción de cierre; la segunda ya no incluye los resueltos.

## Riesgos y límites

- Qué podría romperse: duplicar reglas de quién decide o de visibilidad en vez de reutilizarlas (divergiría de `ReviewQueue` e `Inbox`); contar dos veces un mismo asunto (work más handoff); revelar por un total la existencia de algo que no se ve.
- Qué no debe tocarse bajo ningún concepto: el comportamiento de `handoff`, `decide`, `work`, `custody`, `explore` y `whoami` salvo su texto de ayuda, eventos congelados, producción y secretos.
- Migraciones, cambios de esquema o de API pública: no; tool nueva.
- Talla L: si el ejecutor ve que no cabe en dos rondas, debe parar tras tres fuentes (handoff, decisión y work) con la tool funcionando, y bloquear indicándolo.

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
- Inicio: 2026-12-18T15:31:51+01:00
- Rama: sprint/sprint-035-pending-tool-y-fuentes
- PR: PR 59
- Fin: 2026-12-18T18:38:47+01:00

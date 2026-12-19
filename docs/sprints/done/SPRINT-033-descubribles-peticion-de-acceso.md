---
id: SPRINT-033
title: "Descubribles 2/3: petición de acceso gobernada con acceso temporal"
slug: descubribles-peticion-de-acceso
status: done
priority: 22
created_at: 2026-12-17
depends_on: [SPRINT-032, SPRINT-031]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [permissions, discoverable, access, decide, mcp]
---

# SPRINT-033 — Descubribles 2/3: petición de acceso gobernada con acceso temporal

## Objetivo

Quien ve la puerta de un área descubrible pide acceso con un motivo, el dueño lo aprueba o rechaza con `decide` (también por tiempo limitado), y queda registrado quién, para qué y hasta cuándo; al caducar el acceso, vuelve a no ver.

## Contexto

Segundo de tres sprints del work `work_84380c3e-771b-4021-b968-ed8c46f836d6` («Permisos descubribles»). Depende de SPRINT-032 (la puerta ofrece «pedir acceso») y de SPRINT-031 (`effective` y `preview` deben explicar y simular este acceso).

- Del work: «Petición de acceso gobernada: pide con motivo, el dueño aprueba o rechaza (workflow sencillo o decide), queda registrado quién, para qué y hasta cuándo; acceso temporal posible». «`pending` del dueño lista peticiones de acceso.»
- Patrón de aprobación: `Decide` (`Knowledge.Claims.Application.Decide`) ya decide claims, gaps, disputas y versiones de skills (`skillv_`) y los punteros (SPRINT-024) uno a uno; un tipo de objetivo más sigue ese patrón. `valid_until` ya existe en su comando y sirve para el acceso temporal.
- Cola del dueño: `ListPending` y `explore to_review` (`ReviewQueue`) con sus tipos de ítem.
- El cálculo único de nivel efectivo es el de SPRINT-029; este sprint le añade una fuente más (concesiones por petición) sin crear un segundo camino. Los agentes nunca superan a su persona (SPRINT-029).
- Regla de la red (claim `claim_b6f5a277…`): una intención por tool; se crea la tool `access`; no se toca `decide`, `search` ni la tool `role` más que para extender sus salidas.
- Leer `tejente/CLAUDE.md` y el plan y ADR de SPRINT-032.

## Alcance

### Dentro

- Módulo `access_requests` dentro del contexto `knowledge` (boundary respetado): agregados `AccessRequest` y `AccessGrant`, puerto, adaptadores Ecto y en memoria, tablas con `network_id` primero y RLS, migración expand y `migrations.lock`.
- `AccessRequest` (`areq_<uuid>`): `area` (descubrible y no legible por quien pide), `requester` (quien pregunta; si es un agente, también su persona), `reason` (obligatorio, ≤ 1000, pasa por el detector de datos prohibidos del área), `level` pedido (`read` por defecto; hasta `propose`), `until` pedido opcional, `state` (`pending`, `approved`, `rejected`, `cancelled`, `expired`) e historial.
- `AccessGrant` (`agrant_<uuid>`): `area`, beneficiario (la persona; ver decisiones), `level`, `until` opcional, `granted_by`, `reason`, `request` de origen; la fuente más del cálculo de nivel efectivo, que compara `until` con el reloj de la red en cada consulta (sin barrido). Revocable por el dueño.
- Tool MCP `access` con acciones `request` (área, motivo, nivel y fin opcionales, `requestId`), `list` (las mías: pedidas y concedidas; el dueño ve además las de sus áreas), `get` y `cancel` (solo mientras esté `pending`). Solo se puede pedir sobre un área descubrible que se ve como puerta; en una invisible o inexistente, `not_found` idéntico. Una sola petición abierta por persona y área.
- `decide` acepta `areq_` (uno a uno, nunca en lote): `approve` con `valid_until` opcional (acceso temporal; si lo pedido traía fin y no se indica otro, rige el pedido), `reject` con motivo. Aprobar crea el `AccessGrant` y notifica al que pidió con un handoff anclado a la petición; rechazar también, con el motivo.
- Cola del dueño: las peticiones pendientes aparecen en `explore to_review` y en `ListPending` como un tipo nuevo de ítem (`access`), con área, quién, para qué, nivel y fin pedido; quien no es dueño de esa área no las ve.
- Quién puede aprobar: el dueño del área (el mismo `can_decide?`), nunca el que pide ni un agente sin delegación.
- Alcance de la concesión: cubre el área concedida y sus subáreas abiertas, al nivel concedido. No abre las subáreas que el dueño haya restringido o puesto invisibles (se piden y aprueban por separado) y no salta la audiencia propia de una claim (\`role:x\`): esa claim sigue exigiendo su rol. No hay concesión parcial dentro de un área; si el dueño quiere dar menos, rechaza y aconseja pedir la subárea concreta. El cálculo de nivel efectivo aplica esta regla en un solo sitio.
- Registro: quién pidió, quién decidió, para qué, hasta cuándo y cuándo se concedió, caducó o se revocó; `role effective` y `role preview` (SPRINT-031) explican y simulan estas concesiones («lee finanzas por una concesión de Ana hasta el 2027-03-10»).
- Eventos (`AccessRequested`, `AccessGranted`, `AccessRejected`, `AccessExpired`, `AccessRevoked`) solo con ids, sin el texto del motivo; payloads congelados. Un proceso periódico cierra el historial y avisa al interesado de que caducó, pero el acceso ya está cerrado por el cálculo.
- Permisos `knowledge.access.read` y `knowledge.access.write` en `Application.Permissions` y en `config :shared, Shared.Permissions`, con etiquetas en la pantalla de claves; las claves existentes no los ganan solas.
- Descripciones de `access`, `help` y `hints` (inglés), con errores de entrada que dicen el campo y la vía correcta (ADR-049); la `guidance` de la puerta de SPRINT-032 ya nombra `access request`.

### Fuera

- Cambiar el nivel de visibilidad de un área (SPRINT-032) o las matrices de roles (SPRINT-028).
- Pedir acceso a áreas invisibles (por definición no se conocen).
- Roles temporales por persona (ya existen en SPRINT-030).
- Pantalla web de peticiones.
- Aprobación en lote de peticiones de acceso.

## Plan de implementación

1. Plan (actualiza el de SPRINT-032), R-ids, CONTEXT_MAP y ADR de las concesiones; sin código.
2. Tests de dominio primero: estados, una petición abierta por persona y área, concesión temporal, caducidad por reloj, revocación.
3. Migración expand, adaptadores Ecto y en memoria; `mix ddd.check_migrations --lock`.
4. Casos de uso `Request`, `List`, `Get`, `Cancel` y la concesión; el nivel efectivo lee las concesiones vigentes.
5. Extender `Decide` (`areq_`) y la cola del dueño (`access`).
6. Tool `access`, esquemas, `help`, `hints`, permisos y etiquetas.
7. Explicación y vista previa de concesiones en `role effective` y `role preview`.
8. SPEC, CONTEXT_MAP, `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- Petición de acceso gobernada: pide con motivo, el dueño aprueba o rechaza, queda registrado quién, para qué y hasta cuándo; acceso temporal posible (Ricardo, 2026-12-17).
- La aprobación pasa por `decide`, como el resto de aprobaciones del dueño (el work admite «workflow sencillo o decide»).
- El dueño de cada área decide; el que pregunta nunca fija nivel ni aprueba (Ricardo, 2026-12-17).
- Alcance acordado con Ricardo (2026-12-17): la concesión es por área entera y por nivel, sin subáreas restringidas ni claims con audiencia propia.
- Propuestas de planificación: la concesión se hace a la persona (si pide un agente, se concede a su persona y el agente la usa dentro de su clave, porque un agente nunca supera a su persona) y el dueño ve quién pidió y por qué agente; nivel máximo pedible `propose`; una petición abierta por persona y área; caducidad por reloj en cada consulta, sin barrido.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Un agente sin permiso ve la puerta de un área descubrible, pide acceso con motivo y el dueño lo ve en `explore to_review` y en `ListPending` con quién, para qué y qué nivel — tests.
- [ ] El dueño aprueba con `decide` temporal (`valid_until`) y el agente ya lee; al llegar el fin, deja de leer aunque el proceso periódico no haya corrido — test con reloj controlado.
- [ ] Rechazar con motivo avisa al que pidió y no concede nada; quien no es dueño no puede aprobar ni ver la petición — tests.
- [ ] Pedir acceso a un área invisible o inexistente da el mismo `not_found`; una segunda petición abierta por la misma persona y área se rechaza diciendo cuál — tests.
- [ ] Una concesión sobre \`comercial\` no abre una subárea \`nominas\` que el dueño puso invisible ni restringida, pero sí una subárea abierta; y no deja leer una claim restringida a un rol que el beneficiario no tiene — tests.
- [ ] Un agente con acceso concedido a su persona no supera lo que su clave permite — test de intersección.
- [ ] El historial muestra quién pidió, quién decidió, para qué, hasta cuándo y cuándo caducó o se revocó; el dueño puede revocar una concesión vigente — tests.
- [ ] `role effective` explica el acceso por concesión con su fin y `role preview` lo contempla — tests.
- [ ] Ningún evento lleva el texto del motivo; payloads congelados; permisos nuevos en la pantalla de claves sin darse solos a las claves existentes — tests.
- [ ] La migración es solo expansión y `mix ddd.check_migrations` pasa; `decide`, `search` y `explore` existentes no cambian de contrato; todo en redes de simulación creadas por el test, nunca la de Laura; `scripts/verify.sh` verde.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: agente pide acceso a `comercial`, el dueño aprueba por una hora, se comprueba la lectura y después se avanza el reloj.
- Resultado esperado: lee mientras dura la concesión, deja de leer al vencer y el historial lo cuenta.

## Riesgos y límites

- Qué podría romperse: la extensión de `Decide` (otro tipo de objetivo, siempre uno a uno) y de la cola del dueño; que la concesión abra más de lo pedido o sobreviva a su fin; que una petición revele la existencia de un área invisible.
- Qué no debe tocarse bajo ningún concepto: el cálculo único de nivel efectivo salvo añadirle la fuente de concesiones, `search`, `propose`, `link`, eventos congelados, producción y secretos.
- Migraciones, cambios de esquema o de API pública: sí, tablas nuevas; se revierte quitándolas en una release posterior.
- Talla L: si no cabe en dos rondas, parar tras el paso 5 (dominio, migración, `access`, concesión y `decide`, sin explicación en `effective`) y bloquear indicándolo.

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
- Inicio: 2026-12-18T12:37:23+01:00
- Rama: sprint/sprint-033-descubribles-peticion-de-acceso
- PR: PR 55
- Merge (commit): e8167851eb74d2fc04eaa7afd2b6e75f2cb1f95b
- Fin: 2026-12-18T13:12:33+01:00

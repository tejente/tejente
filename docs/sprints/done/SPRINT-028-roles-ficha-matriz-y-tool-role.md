---
id: SPRINT-028
title: "Roles 1/4: ficha del rol, matriz por área y tool role"
slug: roles-ficha-matriz-y-tool-role
status: done
priority: 27
created_at: 2026-12-17
depends_on: [SPRINT-023]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [roles, permissions, mcp, networks]
---

# SPRINT-028 — Roles 1/4: ficha del rol, matriz por área y tool role

## Objetivo

Cada empresa define sus roles como fichas con una matriz de nivel por área, creadas desde plantillas de nacimiento (admin, miembro, lector, colaborador externo) y gestionadas con la tool MCP `role` (`list`, `get`, `create`, `update`, `archive`); la matriz es ya lo que decide quién ve y quién decide en cada área, con el mismo comportamiento que hoy tras el backfill.

## Contexto

Primero de cuatro sprints del work `work_55df40b2-eca7-4a6a-bf35-919d4284127b` («Roles y permisos»; red muse, área producto). Lee el work con `work get` (la red es la fuente de verdad). Los sprints siguientes: SPRINT-029 (herencia y capas), SPRINT-030 (caducidad y candados), SPRINT-031 (permisos efectivos y vista previa).

- Hoy existe el catálogo de roles de SPRINT-005 (RO1): `Networks.Roles` con id `role:<slug>`, nombre y descripción, gestionado con las acciones `create_role`, `update_role` y `delete_role` de `manage_members` y con pantallas en `/n/:network/roles`. Este sprint lo amplía; no lo duplica.
- Hoy el acceso por área sale de la configuración de la red (`Knowledge.Shared.Infrastructure.ConfigAccessControl`): `area.owner` (un rol) lee y decide, `policy.default_visibility` (`public`, `internal` o `role:x`) decide quién lee, y `policy.delegations` da acciones a un actor con fecha de fin. Los agentes nunca deciden como dueños, solo por delegación.
- Regla de la red (claim `claim_b6f5a277…`): una intención por tool; se crea la tool `role`. Asignar roles a personas sigue siendo intención de `manage_members` (`grant_role`, `revoke_role`; SPRINT-030).
- Enlaza con el work «Permisos descubribles» (`work_84380c3e-771b-4021-b968-ed8c46f836d6`): este sprint solo guarda el nivel de visibilidad; el aviso de «descubrible» y la petición de acceso son de ese work.
- Leer `tejente/CLAUDE.md` y `AGENTS.md`; seguir el patrón de SPRINT-005 y SPRINT-021 a 023.

## Alcance

### Dentro

- Plan `docs/plans/2026-12-17-roles-permissions.md` con los cuatro cortes, R-ids `RP1…` en `docs/SPEC.md`, nota en `docs/CONTEXT_MAP.md` y ADR con el siguiente número libre al escribirlo, que fije dónde vive la matriz y cómo la lee `knowledge` sin llamar a `networks` en caliente.
- Ficha del rol ampliada (`Networks.Roles`): además de nombre y descripción, `state` (`active` o `archived`), `template` de origen (`admin`, `member`, `reader`, `external_collaborator` o ninguna) y `archived_at`. El id `role:<slug>` no cambia nunca.
- Matriz por área: para cada rol y área, un nivel entre `read`, `propose`, `write`, `decide` y `owner`; los niveles son acumulativos (cada uno incluye los anteriores) y no existen denegaciones: lo no concedido no existe. Sin celda = sin acceso.
- Nivel de visibilidad de cada área (`invisible`, `discoverable`, `open`), guardado junto a la matriz. En este sprint solo `invisible` y `open` cambian el comportamiento; `discoverable` se guarda y se trata como `invisible` hasta que llegue el work de permisos descubribles.
- Plantillas de nacimiento (datos, no código fijo): `admin` (`owner` en todas las áreas, presente y futuras), `member` (`write` en las áreas internas), `reader` (`read`), `external_collaborator` (sin nada hasta que se le conceda). Una red nueva las recibe; las redes existentes las reciben en el backfill sin pisar roles ya creados.
- Backfill idempotente que traduce la configuración actual a matriz sin cambiar quién ve ni quién decide: `owner` del área → nivel `owner`; `steward` → `decide`; `default_visibility: role:x` → `read` para `role:x`; `internal` → `read` para los roles de personas; `public` → nivel `open`. Las delegaciones por actor no se tocan.
- `ConfigAccessControl` (`can_see?`, `can_decide?`) lee la matriz; la lectura llega a `knowledge` por el mismo camino que hoy recibe la configuración de la red (sin llamadas entre contextos en caliente). Cada test de acceso existente sigue pasando sin cambios.
- Tool MCP `role` con acciones:
  - `list`: roles con `state`, plantilla, recuento de personas y de áreas; filtros por `state`; `limit` ≤ 20, `nextCursor`, `total`.
  - `get`: la ficha con su matriz completa, quién la tiene y de qué áreas es dueño.
  - `create`: `name`, `description`, `template` opcional y `matrix` opcional (lista de `{area, level}`), con `requestId`.
  - `update`: `id` y cambios en nombre, descripción y matriz (`set` y `unset` de celdas y del nivel de visibilidad por área), con `requestId`.
  - `archive`: `id` y `reason`; no borra historial; se rechaza mientras el rol tenga personas o sea dueño de un área, con un error que dice cuáles.
  - Un rol archivado no se puede conceder; sus datos y su historial siguen consultables.
- Permisos `networks.role.read` y `networks.role.write` declarados en `Networks.Roles.Application.Permissions` y en `config :shared, Shared.Permissions`, con etiquetas en la pantalla de claves; las claves existentes no los ganan solas. Solo el admin de la red escribe; lo que no se ve no existe (`not_found`).
- Eventos `networks.role.*` (creado, actualizado, archivado, matriz cambiada) solo con ids; payloads congelados en `test/fixtures/events/`. Historial por rol de quién cambió qué y por qué.
- Descripciones de la tool, `help` (`mcp/help/catalog.ex`) y `hints` claros (inglés), con errores de entrada que dicen el campo y la vía correcta (ADR-049). Las acciones `create_role`, `update_role` y `delete_role` de `manage_members` siguen funcionando igual y su `help` apunta a `role`.
- La pantalla de edición de rol (`/n/:network/roles/:slug`) muestra la matriz y el nivel de visibilidad en solo lectura, con el aviso de que se edita por MCP; las pantallas de roles siguen funcionando.

### Fuera

- Subáreas que heredan, intersección persona-agente y niveles `propose`/`write` aplicados a la escritura (SPRINT-029; aquí `read`, `decide` y `owner` son los que se aplican).
- Caducidad de la asignación, historial de asignaciones y candados de admin (SPRINT-030).
- `effective` y vista previa (SPRINT-031).
- El aviso de área descubrible y la petición de acceso (work `work_84380c3e…`).
- Editar la matriz desde la web (la web es panel de lectura; todo por MCP).
- Retirar las acciones de rol de `manage_members`.

## Plan de implementación

1. Plan, R-ids `RP1…`, CONTEXT_MAP y ADR (sin código) y commit; dejar dicho cómo llega la matriz a `knowledge`.
2. Tests de dominio primero: niveles acumulativos, sin celda no hay acceso, plantillas, archivar con tenedores, ficha inmutable en el id; luego los agregados puros.
3. Migración expand (columnas de la ficha y tabla de la matriz con `network_id` primero y RLS), backfill idempotente de matriz y plantillas, `mix ddd.check_migrations --lock` tras revisar.
4. Casos de uso `ListRoles`, `GetRole`, `CreateRole`, `UpdateRole` y `ArchiveRole` con autorización en el borde y reglas dentro; reutilizar y no romper los de SPRINT-005.
5. `ConfigAccessControl` leyendo la matriz; comprobar que toda la batería de acceso existente pasa igual.
6. Tool `role`, esquemas, `help`, `hints`, permisos y etiquetas de la pantalla de claves; `help` de `manage_members` apuntando a `role`.
7. Pantalla de rol en solo lectura con la matriz.
8. SPEC, CONTEXT_MAP, `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- Roles creados por cada empresa desde plantillas de nacimiento (admin, miembro, lector, colaborador externo) (Ricardo, 2026-12-17).
- Sin denegaciones explícitas: lo que no se concede no existe (Ricardo, 2026-12-17).
- Una intención por tool: tool `role` nueva con `list`, `create`, `update`, `archive` (Ricardo, 2026-12-17); `get` se añade para leer una ficha completa.
- Archivar un rol no borra historial (Ricardo, 2026-12-17).
- Matriz por área con los niveles leer, proponer, escribir, decidir y dueño, y nivel de visibilidad invisible, descubrible o abierto (Ricardo, 2026-12-17).
- Propuestas de planificación, a confirmar en la revisión del plan: niveles acumulativos; archivar exige que nadie tenga el rol ni sea su dueño (misma regla que borrar hoy); la matriz y la visibilidad se editan solo por MCP; las acciones de rol de `manage_members` se conservan sin cambios.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] El admin crea un rol desde la plantilla `reader` con una matriz por área por MCP; `get` devuelve la matriz y `list` el recuento de personas — tests de MCP.
- [ ] Una persona con ese rol lee las áreas con celda y no ve (`not_found`) las que no tienen celda — test de acceso.
- [ ] Tras el backfill, para una red con `owner`, `steward`, `role:x`, `internal` y `public` configurados, quien veía y quien decidía antes sigue igual — test de equivalencia; toda la batería de acceso existente pasa sin cambios.
- [ ] Un área `discoverable` se comporta como invisible para quien no tiene celda — test.
- [ ] Archivar un rol con personas o dueño de un área falla con el detalle; archivar uno libre lo deja `archived`, no concedible y consultable — tests.
- [ ] Quien no es admin recibe error de permiso al escribir; las claves existentes no ganan `networks.role.*` solas — tests.
- [ ] Los eventos llevan solo ids y sus payloads están congelados; el backfill se puede ejecutar dos veces sin duplicar — tests.
- [ ] Las acciones `create_role`, `update_role` y `delete_role` de `manage_members` responden igual que antes — tests de contrato existentes.
- [ ] Todo se prueba en redes de simulación creadas por el test, nunca la de Laura; la migración es solo expansión y `mix ddd.check_migrations` pasa; `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: crear un rol `reader` con celdas en dos áreas, dárselo a una persona de prueba y comprobar qué ve.
- Resultado esperado: ve las dos áreas y ninguna más; archivar el rol con la persona dentro falla y dice quién lo tiene.

## Riesgos y límites

- Qué podría romperse: `ConfigAccessControl` es el punto por el que pasa toda visibilidad; un backfill mal traducido abriría o cerraría áreas. Por eso el test de equivalencia es obligatorio y bloqueante.
- Qué no debe tocarse bajo ningún concepto: las delegaciones por actor, `search` y `propose` (su contrato), los eventos ya congelados, producción y secretos.
- Migraciones, cambios de esquema o de API pública: sí, columnas y tabla nuevas; se revierte descartándolas en una release posterior, porque la configuración antigua sigue ahí.
- Talla L: si el ejecutor ve que no cabe en dos rondas, debe parar tras el paso 5 (dominio, migración, backfill y control de acceso, sin tool ni pantalla) y bloquear el sprint indicándolo.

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
- Inicio: 2026-12-18T06:05:46+01:00
- Rama: sprint/sprint-028-roles-ficha-matriz-y-tool-role
- PR: PR 50
- Fin: 2026-12-18T06:44:24+01:00

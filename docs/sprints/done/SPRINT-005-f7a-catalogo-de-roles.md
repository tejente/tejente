---
id: SPRINT-005
title: F7a Catálogo de roles de la red (RO1)
slug: f7a-catalogo-de-roles
status: done
priority: 20
created_at: 2026-12-17
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [redesign, networks, roles, migration]
---

# SPRINT-005 — F7a Catálogo de roles de la red (RO1)

## Objetivo

Una red tiene un catálogo de roles (nombre, descripción, identificador `role:<slug>` fijo) que su admin crea, edita y borra, y solo esos roles se pueden asignar a personas y áreas.

## Contexto

Primera parte de F7. Hoy los roles son texto libre: `Membership.roles` y los `owner`/`steward`/delegaciones del árbol de áreas en `Networks.Settings` (`RolesInUse` los recoge solo para avisar, AR9).

- Plan marco: `tejente/docs/plans/2026-12-16-web-redesign-ia-first.md`, sección «F7 · Administración» y requisitos **RO1** y **NS1**.
- Reglas del repo: `tejente/CLAUDE.md` (hexagonal, `boundary`, TDD, migraciones expand-only con `mix ddd.check_migrations --lock`, eventos solo con ids y payload congelado en `test/fixtures/events/`, `scripts/verify.sh`).
- F7 se parte en cuatro sprints: 005 catálogo de roles, 006 ajustes de red, 007 hub, miembro y áreas, 008 agentes y costes.
- Diseño: `design/artifact/EditarRol.dc.html` y la sección Roles de `design/artifact/Admin.dc.html`.
- Código afectado: `apps/networks/lib/networks/` (memberships: `add_member`, `update_member`, `create_invitation`; settings: `create_area`, `update_area`, `roles_in_use`), la herramienta MCP `manage_members` (`tejente_web/lib/tejente_web/mcp/`), `MembersLive`, `AreasLive`.

## Alcance

### Dentro

- Módulo nuevo `Networks.Roles` (dominio, aplicación, infraestructura): `Role` con id `role:<slug>` (el slug se deriva del nombre al crear y no cambia), nombre y descripción; casos de uso crear, editar (nombre y descripción), borrar y listar con recuentos (personas que lo tienen, áreas de las que responde, delegaciones).
- Borrar un rol solo si ninguna persona lo tiene y ningún área lo usa (responsable, segundo responsable o delegación); si no, error que dice qué lo usa.
- Eventos `networks.role.created.v1`, `networks.role.updated.v1` y `networks.role.deleted.v1`, solo con ids; payloads congelados.
- Migración expand-only: tabla `networks.roles` y backfill idempotente con los roles que ya están en uso en miembros, invitaciones abiertas y áreas.
- Asignar un rol (invitar, alta con contraseña, editar miembro, responsable o delegación de un área, y `manage_members` por MCP) exige que exista en el catálogo; si no, error claro que apunta a crear el rol.
- MCP: acciones `create_role`, `update_role` y `delete_role` dentro de `manage_members` (sin herramienta nueva), con las mismas reglas que la web y el mismo permiso de administrar miembros; `list` devuelve también el catálogo con descripciones y recuentos. El error de rol no catalogado dice cómo crearlo («`manage_members` acción `create_role`»). Esquema, texto de ayuda (`mcp/help/catalog.ex`) y tests de contrato actualizados.
- Pantallas para el admin de la red: lista de roles con crear en la misma pantalla (`/n/:network/roles`) y página de editar un rol (`/n/:network/roles/:slug`) con quién lo tiene, de qué áreas responde, añadir y quitar personas, aviso de área sin nadie, y borrar. Los enlaces del menú de administración las llevan; el hub llega en SPRINT-007.
- Permisos nuevos declarados en `Networks.Roles.Application.Permissions` y en `config :shared, Shared.Permissions`; el admin de la red actúa por el permiso que el web le construye tras comprobar su membresía, como en `AccountsAdmin`.
- Requisito RO1 en `docs/SPEC.md`, nota en `docs/CONTEXT_MAP.md`, plan en `docs/plans/2026-12-17-redesign-f7a-roles.md`.

### Fuera

- El hub con pestañas, la página de miembro y el editor de áreas (SPRINT-007).
- Cambiar el identificador de un rol una vez creado.
- Ajustes de red (SPRINT-006) y pestaña Agentes (SPRINT-008).
- Roles globales de instancia (`instance_admin`, `auditor` de dominio): no son roles de red.

## Plan de implementación

1. Plan en `docs/plans/` y RO1 en SPEC como pendiente; sin código.
2. Tests primero (verlos fallar): dominio y casos de uso del catálogo; rechazo de roles fuera del catálogo en cada caso de uso que asigna; backfill; MCP.
3. Migración expand-only y backfill; revisar y bloquear con `mix ddd.check_migrations --lock`.
4. Dominio, casos de uso, eventos y fixtures congelados.
5. Validación en los casos de uso que asignan roles y ajuste de sus mensajes de error (también en MCP).
6. Acciones MCP de roles en `manage_members`: esquema, ayuda y tests.
7. LiveViews de lista y edición de roles, y adaptar `MembersLive` y `AreasLive` para ofrecer solo roles del catálogo.
8. Revisión en navegador con base temporal, escritorio y 375 px.
9. SPEC, CONTEXT_MAP, estado del plan; `scripts/verify.sh`.

## Decisiones ya tomadas

- Asignar un rol que no está en el catálogo se rechaza (decidido por el usuario el 2026-12-17); el backfill evita romper lo existente.
- Los agentes administradores crean roles por MCP con acciones nuevas de `manage_members`, no con una herramienta nueva (decidido el 2026-12-17).
- Un área cuyo rol responsable se queda sin personas se permite y se avisa; no se bloquea (decidido el 2026-12-17).
- El identificador del rol no cambia nunca; el nombre y la descripción sí.
- Marcar un área en la página de un rol sustituye al responsable actual de esa área (un solo rol responsable por área).
- Código, nombres y docs en inglés; textos de interfaz en español.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Crear, editar, listar y borrar un rol funciona solo para el admin de esa red, y un miembro sin admin recibe error de permiso — tests.
- [ ] Borrar un rol que tiene personas o áreas falla y el mensaje dice cuáles — test.
- [ ] El backfill deja en el catálogo todos los roles en uso y se puede ejecutar dos veces sin duplicar — test de integración.
- [ ] Invitar, dar de alta, editar miembro, responsable de área y `manage_members` rechazan un rol no catalogado — tests.
- [ ] Los eventos de rol llevan solo ids y sus payloads están congelados — `mix ddd.check_migrations` y test.
- [ ] Por MCP, `manage_members` con `create_role`, `update_role` y `delete_role` hace lo mismo que la web, con las mismas reglas de borrado, y solo para quien administra la red — tests de MCP.
- [ ] El error de asignar un rol no catalogado por MCP indica `create_role` y `list` devuelve el catálogo — test.
- [ ] Quitar el rol a la última persona de un área avisa pero no bloquea — test.
- [ ] Sin desbordamiento horizontal a 375 px — comprobación en navegador descrita en el plan.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar a mano con base temporal: crear un rol, asignarlo, intentar borrarlo, quitarlo y borrarlo; intentar asignar uno inexistente por el formulario de invitar.

## Riesgos y límites

- Qué podría romperse: todo flujo que asigna roles, incluida la herramienta MCP `manage_members` (cambia su error y gana acciones; sus respuestas actuales no deben cambiar); invitaciones abiertas con roles no catalogados (el backfill las incluye).
- Tamaño L: si el ejecutor ve que no cabe, debe parar tras el paso 6 (dominio, migración, validaciones y MCP, sin pantallas) y bloquear el sprint indicándolo.
- No tocar: respuestas MCP existentes salvo el error nuevo y la ampliación de `list`, eventos ya congelados.
- Migraciones: sí, expand-only; se revierte descartando `networks.roles`, que nada antiguo lee.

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
- Inicio: 2026-12-17T09:09:02+01:00
- Rama: sprint/sprint-005-f7a-catalogo-de-roles
- PR: PR 27
- Fin: 2026-12-17T09:39:16+01:00

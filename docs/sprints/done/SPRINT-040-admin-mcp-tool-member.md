---
id: SPRINT-040
title: "Admin por MCP 1/3: tool member, assign en role y retirada de manage_members y list_members"
slug: admin-mcp-tool-member
status: done
priority: 17
created_at: 2026-12-18
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [admin, mcp]
---

# SPRINT-040 — Admin por MCP 1/3: tool member, assign en role y retirada de manage_members y list_members

## Objetivo

Las personas y sus roles se gestionan por MCP con `member` y `role`, cualquier miembro usa `member list/get` como directorio, y `manage_members` y `list_members` dejan de existir.

## Contexto

Work `work_4704045c-d314-4837-aad2-c12cb2e3e9fb` (su descripción es la especificación de tools aprobada y su criterio de aceptación manda). Leer `tejente/CLAUDE.md`, `docs/SPEC.md` (MAN, MB, RO, RP, AG, AUTH) y `docs/DECISIONS.md`.

- Hoy: `Mcp.Tools.list_members/manage_members`, `Directory.public`, esquemas, router, `help/catalog.ex`, `hints.ex`, `admin_errors.ex`, `member_errors.ex`, `role_errors.ex` y sus `.po`.
- Primer sprint de tres del work; los casos de uso de `networks` ya existen.

## Alcance

### Dentro

- Tool `member`: `list`, `get`, `invite`, `update`, `remove` (como hoy, con `reason`), `resend_invitation`, `revoke_invitation`, `settings`.
- `list` y `get` con `networks.member.read`; el resto con `networks.member.manage`. Cualquier miembro ve nombre, actorId, tipo, roles, agentes y correo solo si la red lo muestra. El admin (flag de pertenencia y clave con permiso de gestión) ve además correos, admin, alta; en `list` invitaciones, ajustes, catálogo e historial de asignaciones; en `get` caducidad de roles.
- `role`: acciones `assign` y `unassign` con las reglas y candados de `grant_role`/`revoke_role`.
- Borrar `manage_members` y `list_members` y cambiar toda mención en descripciones, ayudas, errores, traducciones, tests y docs vigentes (no en planes ni sprints ya cerrados).

### Fuera

- `create`, `reset_password`, número de claves en `get`, `agent_key` y revocar agentes al eliminar (SPRINT-041).
- `admin_log` (SPRINT-042).
- Cambios en la web salvo los textos que nombren las tools retiradas.

## Plan de implementación

1. Tests primero: las dos vistas de `list/get`, permisos por acción, `assign/unassign`.
2. Tool `member` sobre los casos de uso existentes; esquemas, router, help, hints.
3. `assign`/`unassign` en `role`.
4. Portar los tests de las tools viejas, borrarlas y actualizar textos (`mix gettext.check`).
5. SPEC, CONTEXT_MAP, ADR y `scripts/verify.sh`.

## Decisiones ya tomadas

- Retirada de una vez, sin periodo obsoleto (Ricardo, 2026-12-18).
- `create_role`, `update_role` y `delete_role` las cubre `role` (`delete_role` pasa a `archive`); el caso de uso de borrado se queda para la web.
- `update` sigue aceptando `roles` y `admin`; `reason` obligatorio para dar `role:admin`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Un no admin ve en `member list/get` solo los campos de directorio y es rechazado en las demás acciones: test.
- [ ] Un admin ve además invitaciones, ajustes, alta y flag admin, sin user ids, tokens ni hashes: test.
- [ ] `assign` con `until` deja de aplicar al vencer y no permite dejar la red sin admin: test.
- [ ] `tools/list` no incluye `manage_members` ni `list_members`, y un test comprueba que ninguna descripción, ayuda, hint ni error las nombra.
- [ ] La batería de no fuga (`no_leak_test.exs`) cubre `member list/get` y sigue en verde.
- [ ] `scripts/verify.sh` termina con «verify: all green»; tests solo en redes creadas por ellos, nunca la de Laura.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: listar como miembro y como admin, y asignar un rol con caducidad.

## Riesgos y límites

- Cambio incompatible de API MCP: quien llame a las tools retiradas deja de funcionar. Sin migraciones; se revierte con la PR.
- Riesgo central: filtrar datos de admin en la vista abierta.
- No tocar el cálculo de acceso, eventos congelados, producción ni secretos.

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
- Start: 2026-12-19T16:24:17+01:00
- Branch: sprint/sprint-040-admin-mcp-tool-member
- PR: PR 80
- End: 2026-12-19T16:52:18+01:00

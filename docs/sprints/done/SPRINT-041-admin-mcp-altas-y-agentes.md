---
id: SPRINT-041
title: "Admin por MCP 2/3: alta sin correo, restablecer contraseña y tool agent_key"
slug: admin-mcp-altas-y-agentes
status: done
priority: 16
created_at: 2026-12-18
depends_on: [SPRINT-040]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [admin, mcp]
---

# SPRINT-041 — Admin por MCP 2/3: alta sin correo, restablecer contraseña y tool agent_key

## Objetivo

El admin crea personas sin correo, restablece contraseñas, corta agentes y elimina a una persona cortando también sus agentes, todo por MCP.

## Contexto

Work `work_4704045c-d314-4837-aad2-c12cb2e3e9fb` (su descripción es la especificación de tools aprobada y su criterio de aceptación manda). Leer `tejente/CLAUDE.md`, `docs/SPEC.md` (MAN, MB, RO, RP, AG, AUTH) y `docs/DECISIONS.md`.

- La lógica ya está compuesta en la web: `AccountsAdmin` (`create`, `reset`, `preview`) y `AgentsAdmin` (`list`, `revoke`). La tool usa esos módulos, sin un segundo camino.
- `RevokeUserApiKeys` revoca todas las claves de la persona; al eliminar hay que revocar solo las de esta red.

## Alcance

### Dentro

- `member create` (con `requestId`) y `member reset_password` (`confirm`, `revokeAgents?`).
- `member get` añade al admin el número de agentes vivos.
- Tool `agent_key`: `list` (`actorId?`, `cursor?`, `limit?`) y `revoke` (`id`, `kind` key|connection, `confirm`, `reason?`).
- `remove`, por MCP y por web, revoca las claves y conexiones OAuth de esa persona en esta red.

### Fuera

- Crear claves de agente desde MCP.
- `admin_log` (SPRINT-042).
- Cambiar la política de contraseñas temporales.

## Plan de implementación

1. Tests primero: alta, unión de cuenta existente, restablecimiento, revocación y baja.
2. `create` y `reset_password` sobre `AccountsAdmin`.
3. `agent_key` sobre `AgentsAdmin`.
4. Revocación por red al eliminar.
5. Help, hints, SPEC, ADR, `scripts/verify.sh`.

## Decisiones ya tomadas

- La contraseña temporal se devuelve una sola vez por la tool y nunca se guarda ni se escribe en logs; repetir un `create` falla indicando `reset_password`.
- Si el correo ya tiene cuenta, la persona se une sin contraseña nueva.
- Un admin de red no restablece la contraseña de quien pertenece a otra red.
- La clave de agente nace en manos de su persona: no hay acción para crear.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `create` sin correo devuelve contraseña temporal una vez y la persona debe cambiarla al entrar: test.
- [ ] La contraseña no aparece en logs ni eventos: test.
- [ ] `reset_password` cierra sesiones, y con `revokeAgents` los agentes; se rechaza para quien está en otra red: test.
- [ ] `agent_key list` no devuelve secretos ni hashes; tras `revoke` de una clave o conexión ese agente no entra; un agente de otra red da `not_found`: test.
- [ ] Tras `remove`, las claves y conexiones de esa persona en la red quedan revocadas y las de otras redes siguen: test.
- [ ] Un no admin es rechazado en todas estas acciones: test.
- [ ] `scripts/verify.sh` termina con «verify: all green»; nunca la red de Laura.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: crear una persona sin correo, entrar con la temporal, revocar su clave y eliminarla.

## Riesgos y límites

- Riesgo central: una contraseña en logs o una revocación que alcance otra red.
- La contraseña temporal pasa por el agente del admin y su proveedor de IA (riesgo conocido).
- No tocar producción ni secretos; sin cambios de esquema esperados.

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
- Start: 2026-12-19T17:03:33+01:00
- Branch: sprint/sprint-041-admin-mcp-altas-y-agentes
- PR: PR 81
- End: 2026-12-19T17:47:14+01:00

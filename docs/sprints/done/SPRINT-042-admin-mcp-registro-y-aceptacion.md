---
id: SPRINT-042
title: "Admin por MCP 3/3: registro admin_log y aceptación completa"
slug: admin-mcp-registro-y-aceptacion
status: done
priority: 15
created_at: 2026-12-18
depends_on: [SPRINT-041]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [admin, mcp]
---

# SPRINT-042 — Admin por MCP 3/3: registro admin_log y aceptación completa

## Objetivo

Toda acción de administración de una red queda en un registro consultable por MCP con `admin_log list`, y el work queda aceptado de punta a punta.

## Contexto

Work `work_4704045c-d314-4837-aad2-c12cb2e3e9fb` (su descripción es la especificación de tools aprobada y su criterio de aceptación manda). Leer `tejente/CLAUDE.md`, `docs/SPEC.md` (MAN, MB, RO, RP, AG, AUTH) y `docs/DECISIONS.md`.

- Hoy las llamadas admin por MCP solo dejan una línea de `Logger` (`ToolKit.audit`); hay historial persistente de asignación de roles (`role_assignment_history`).
- `MemberRemoved`, `MemberChanged` y otros eventos no llevan quién ni motivo, y los payloads están congelados.

## Alcance

### Dentro

- Tabla de registro por red (RLS, migración expand, `migrations.lock`): cuándo, quién, acción, sobre quién, motivo; solo ids y metadatos.
- Registra, vengan de MCP o de web: invitar, reenviar y revocar invitación, alta, cambio, baja, ajustes, restablecer contraseña, asignar y quitar rol, caducidad de rol y revocación de agentes.
- Tool `admin_log`: `list` (`actorId?`, `event?`, `from?`, `until?`, `cursor?`, `limit?` hasta 20), solo admin.
- Aceptación de los ocho puntos del work y actualización del work y de su claim.

### Fuera

- Rellenar el registro con hechos anteriores.
- Pantalla web del registro.
- Exportar o purgar el registro.
- Registrar lecturas.

## Plan de implementación

1. Tests primero: una entrada por acción y por origen.
2. Migración y puerto con adaptadores Ecto y en memoria.
3. Escritura del registro según el ADR.
4. Tool `admin_log`, help, hints.
5. Test de aceptación, SPEC, CONTEXT_MAP, ADR, work, `scripts/verify.sh`.

## Decisiones ya tomadas

- El registro no se puede editar ni borrar desde ninguna tool.
- Cada acción con éxito deja exactamente una entrada, sin perderse si el proceso cae: se escribe en la misma transacción o por eventos nuevos del outbox (lo decide el ADR); no se cambian payloads congelados.
- Sin secretos ni contraseñas en las entradas.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Cada acción de la lista deja una entrada con quién, cuándo y sobre quién, por MCP y por web: test.
- [ ] Una acción rechazada o repetida de forma idempotente no añade entradas: test.
- [ ] Un no admin y un admin de otra red no leen el registro: test.
- [ ] Test de integración con los ocho puntos del criterio de aceptación del work, sin usar la web para administrar.
- [ ] `mix ddd.check_migrations` y `scripts/verify.sh` en verde («verify: all green»); el work queda actualizado con su claim; nunca la red de Laura.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: hacer varias acciones y consultarlas con `admin_log list`.

## Riesgos y límites

- Migración: una tabla nueva; se revierte quitándola en una release posterior.
- Riesgo central: acciones que se saltan el registro.
- No tocar el outbox, producción ni secretos.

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
- Start: 2026-12-19T17:56:19+01:00
- Branch: sprint/sprint-042-admin-mcp-registro-y-aceptacion
- PR: PR 82
- End: 2026-12-19T18:34:27+01:00

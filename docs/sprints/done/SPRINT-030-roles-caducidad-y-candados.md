---
id: SPRINT-030
title: "Roles 3/4: asignación con caducidad, historial y candados de admin"
slug: roles-caducidad-y-candados
status: done
priority: 25
created_at: 2026-12-17
depends_on: [SPRINT-028]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [roles, permissions, audit, expiry]
---

# SPRINT-030 — Roles 3/4: asignación con caducidad, historial y candados de admin

## Objetivo

Un rol se concede con fecha de fin opcional y motivo, deja de aplicar solo al vencer y queda en un historial de quién, cuándo y por qué; la red nunca se queda sin admin y conceder admin queda registrado y visible en auditoría.

## Contexto

Tercero de cuatro sprints del work `work_55df40b2-eca7-4a6a-bf35-919d4284127b`. Depende de SPRINT-028 (fichas y matriz); no depende de SPRINT-029.

- Hoy `grant_role` y `revoke_role` de `manage_members` (y `Accounts.Users.Application.GrantRole`, `RevokeRole`; `Networks.Memberships`) asignan sin fecha ni motivo. Asignar roles sigue siendo la intención de `manage_members`, no de la tool `role` (regla de una intención por tool).
- Las delegaciones de área por actor ya tienen `until`; el patrón de «vencimiento sin barrido» de `ConfigAccessControl` (compara con el reloj de la red) se reutiliza para que el rol deje de aplicar sin depender de un proceso.
- Existen eventos y auditoría (`can_audit?`, rol `auditor`); conceder admin debe aparecer ahí.
- Leer `tejente/CLAUDE.md` y el ADR de roles de SPRINT-028.

## Alcance

### Dentro

- `grant_role` de `manage_members` gana `until` (fecha ISO futura, opcional) y `reason` (texto, ≤ 500; obligatorio al conceder el rol admin); `revoke_role` gana `reason`. Idempotencia por `requestId` como el resto.
- Vencimiento sin barrido: el rol deja de aplicar en el mismo instante en que vence, porque el cálculo de acceso compara `until` con el reloj de la red en cada consulta; no se espera a ningún proceso de limpieza. Un proceso periódico solo cierra el historial («venció») y avisa al interesado; si falla, el acceso ya está cerrado.
- Historial de asignaciones por persona y rol: quién concedió o revocó, cuándo, con qué motivo y hasta cuándo, incluidos los vencimientos; consultable por MCP en `role get` (sección `holders` con su fecha de fin) y en `manage_members` `list`.
- Candados:
  - Nunca se deja la red sin ningún admin activo: revocar o vencer el último admin se rechaza al revocar; un vencimiento programado del último admin se rechaza al conceder.
  - Nadie se quita a sí mismo el admin salvo que haya otro admin presente y activo.
  - Archivar el rol admin se rechaza siempre.
  - Conceder admin no pide doble confirmación, pero queda registrado como evento y visible para el auditor, con quién lo concedió y el motivo.
- Eventos `role.granted`, `role.revoked` y `role.expired` solo con ids (sin el motivo en el payload, que vive en el historial), payloads congelados.
- Descripciones, `help` y `hints` de `manage_members` actualizados (inglés), con errores que dicen el candado que saltó.

### Fuera

- La tool `role` y la matriz (SPRINT-028), herencia y capas (SPRINT-029).
- `effective` y vista previa de quién gana o pierde (SPRINT-031).
- Doble confirmación para conceder admin (decidido: no).
- Expiración de claves de agente.

## Plan de implementación

1. Tests de dominio primero: asignación con fin, vencimiento por reloj, candados de último admin y de autoeliminación; luego los agregados puros.
2. Migración expand (fecha de fin y motivo en la asignación, tabla de historial con `network_id` primero y RLS) y `mix ddd.check_migrations --lock`.
3. `GrantRole`/`RevokeRole` y su adaptación en `manage_members` con `until` y `reason`; el cálculo de roles vigentes filtra por fin.
4. Proceso de cierre de historial y aviso (outbox/OTP del patrón del repo), sin que el acceso dependa de él.
5. Eventos congelados, auditoría y `help`/`hints`.
6. SPEC, CONTEXT_MAP, ADR, `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- Asignación con caducidad: `grant_role` con fecha de fin opcional; el consultor entra tres meses y sale solo; historial de quién, cuándo y por qué (Ricardo, 2026-12-17).
- Candados: nunca dejar la red sin admin; nadie se quita a sí mismo el admin sin otro admin presente; conceder admin queda registrado y visible en auditoría (Ricardo, 2026-12-17).
- Conceder admin no exige doble confirmación, basta que quede registrado (Ricardo, 2026-12-17).
- Propuestas de planificación: el vencimiento se evalúa en cada consulta, nunca por barrido; el motivo es obligatorio solo al conceder admin.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Conceder un rol con `until` en el futuro funciona; con `until` pasado o mal formado se rechaza con el campo y la vía correcta — tests de MCP.
- [ ] Al llegar `until`, la persona deja de ver lo que ese rol daba aunque el proceso de cierre no haya corrido — test con reloj controlado.
- [ ] El historial muestra concesión, revocación y vencimiento con quién, cuándo, motivo y fin — tests.
- [ ] Revocar al último admin, o que su rol venza, se rechaza con el candado; un admin no se quita el rol a sí mismo siendo el único, pero sí con otro admin activo — tests.
- [ ] Archivar el rol admin se rechaza — test.
- [ ] Conceder admin queda como evento y lo ve el auditor con quién y el motivo; sin motivo se rechaza — tests.
- [ ] Los eventos llevan solo ids y sus payloads están congelados; la migración es solo expansión y `mix ddd.check_migrations` pasa — tests.
- [ ] Todo en redes de simulación creadas por el test, nunca la de Laura; `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas con reloj controlado: conceder `reader` a una persona hasta mañana, comprobar que lee, avanzar el reloj y comprobar que ya no.
- Resultado esperado: deja de ver al vencer, el historial lo registra y el último admin no se puede quitar.

## Riesgos y límites

- Qué podría romperse: quien hoy tiene roles sin fecha debe seguir igual (fin nulo = no vence); la lectura de roles vigentes es camino caliente de todo acceso y no debe añadir consultas por llamada.
- Qué no debe tocarse bajo ningún concepto: delegaciones por actor, claves de agente, eventos ya congelados, producción y secretos.
- Migraciones, cambios de esquema o de API pública: sí, columnas y tabla de historial nuevas; `grant_role` y `revoke_role` ganan campos opcionales sin romper llamadas actuales; se revierte descartando lo nuevo en una release posterior.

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
- Inicio: 2026-12-18T07:53:31+01:00
- Rama: sprint/sprint-030-roles-caducidad-y-candados
- PR: PR 52
- Merge (commit): c42a34bb1ed40b74f25c04381ada14dfbeb9b6ed
- Fin: 2026-12-18T08:52:04+01:00

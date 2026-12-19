---
id: SPRINT-007
title: F7c Hub de administración, página de miembro y editor de áreas
slug: f7c-hub-miembro-y-areas
status: done
priority: 15
created_at: 2026-12-17
depends_on: [SPRINT-005, SPRINT-006]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [redesign, web, liveview, accounts]
---

# SPRINT-007 — F7c Hub de administración, página de miembro y editor de áreas

## Objetivo

El admin de la red trabaja desde un hub `/n/:network/admin` con pestañas Áreas, Miembros, Roles y Costes, con una página por miembro (nombre, roles del catálogo, administración, restablecer contraseña, quitar) y un editor de áreas que elige responsables entre los roles del catálogo.

## Contexto

Tercera parte de F7: reúne lo que SPRINT-005 (roles) y SPRINT-006 (ajustes) dejaron sueltos, y cierra el cabo de F1 por el que el admin de instancia solo llegaba a «Restablecer» por URL.

- Plan marco: `tejente/docs/plans/2026-12-16-web-redesign-ia-first.md`, sección «F7 · Administración» y requisitos **RO1** y **NS1**.
- Reglas del repo: `tejente/CLAUDE.md` (hexagonal, `boundary`, TDD, migraciones expand-only con `mix ddd.check_migrations --lock`, eventos solo con ids y payload congelado en `test/fixtures/events/`, `scripts/verify.sh`).
- F7 se parte en cuatro sprints: 005 catálogo de roles, 006 ajustes de red, 007 hub, miembro y áreas, 008 agentes y costes.
- Diseño: `design/artifact/Admin.dc.html`, `EditarMiembro.dc.html`, `EditarArea.dc.html`, `NuevaArea.dc.html`.
- Pantallas actuales que se sustituyen: `MembersLive`, `AreasLive`, `NetworkAiCostsLive` y los enlaces del menú; reutilizar `AccountNewLive` y `PasswordResetLive` (F1) y los roles de SPRINT-005.
- Datos que hay que añadir: «último acceso» (ver decisiones).

## Alcance

### Dentro

- Hub `/n/:network/admin` con pestañas Áreas, Miembros, Roles y Costes; las rutas de SPRINT-005 y las antiguas (`/n/:network/areas`, `/n/:network/members`, `/n/:network/costs`) redirigen al hub.
- Página por miembro: nombre en la red (lo cambia solo el admin; el identificador es fijo), correo en solo lectura, varios roles del catálogo, marca de admin, cuántos agentes tiene, «Miembro desde» y «Último acceso», restablecer contraseña (F1) y quitar de la red.
- «Último acceso»: dato nuevo en `accounts` (columna `last_login_at` en `users`, migración expand-only), actualizado al abrir una sesión; es el último acceso a la instancia, no a esta red, y el texto de la pantalla lo dice. Lo ve solo el admin de la red, para los miembros de su red.
- Editor de áreas (crear y editar): nombre, descripción, subáreas, rol responsable y segundo responsable elegidos del catálogo (con aviso de rol sin personas), política de escritura, reglas (caducidad, quién la ve, datos prohibidos), delegaciones; vista previa «Así queda».
- Instancia: desde la lista de redes de la administración de instancia hay acceso a los miembros de cada red y a restablecer contraseña, sin ir por URL.
- Plan en `docs/plans/2026-12-17-redesign-f7c-admin-hub.md`, SPEC y CONTEXT_MAP actualizados.

### Fuera

- El catálogo de roles y los ajustes de red (ya hechos en 005 y 006).
- Pestaña Agentes (SPRINT-008).
- Importar o exportar miembros; invitaciones masivas.
- Cambiar el correo de una cuenta.

## Plan de implementación

1. Plan en `docs/plans/`; sin código.
2. Tests primero (verlos fallar): hub y redirecciones; página de miembro (guardar nombre, roles, admin; no puede quitarse el último admin; quitar); `last_login_at` se actualiza al iniciar sesión y solo lo ve el admin; editor de áreas con roles del catálogo.
3. Migración de `last_login_at`; `mix ddd.check_migrations --lock` tras revisarla.
4. Hub y pestañas; página de miembro; editor de áreas.
5. Acceso de la instancia a miembros y reseteo desde la lista de redes.
6. Retirar `MembersLive`, `AreasLive` y `NetworkAiCostsLive` cuando los nuevos los cubran, con sus tests migrados.
7. Revisión en navegador con base temporal, escritorio y 375 px.
8. SPEC, CONTEXT_MAP, estado del plan; `scripts/verify.sh`.

## Decisiones ya tomadas

- Guardar último acceso (decidido por el usuario el 2026-12-17): último acceso a la instancia, visible solo para el admin de la red.
- Un área cuyo rol responsable se queda sin personas se permite y se avisa (decidido el 2026-12-17).
- Solo se asignan roles del catálogo (decidido el 2026-12-17).
- Nadie edita su propio nombre; lo hace el admin de la red (decisión F1).
- Código, nombres y docs en inglés; textos de interfaz en español.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `/n/:network/admin` muestra las cuatro pestañas y solo entra el admin de la red — tests de LiveView.
- [ ] Las rutas antiguas redirigen al hub — test.
- [ ] La página de miembro guarda nombre, varios roles del catálogo y marca de admin; rechaza un rol no catalogado y no deja sin admin a la red — tests.
- [ ] `last_login_at` se actualiza al iniciar sesión, no lo ve un miembro sin admin y no aparece para quien está en otra red — tests.
- [ ] El editor de áreas ofrece solo roles del catálogo, avisa de un responsable sin personas y no impide guardar — tests.
- [ ] El admin de instancia llega a los miembros y al restablecer contraseña desde la lista de redes sin escribir URLs — test.
- [ ] Sin desbordamiento horizontal a 375 px en hub, miembro y editor de áreas — comprobación en navegador descrita en el plan.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar a mano con base temporal: editar un miembro, crear y editar un área, restablecer una contraseña desde su página.

## Riesgos y límites

- Tamaño L: si no cabe, parar tras el paso 5 (hub, miembro, áreas) sin retirar las pantallas viejas, y bloquear el sprint indicándolo.
- Qué podría romperse: los enlaces del menú y de otras pantallas a las rutas antiguas; `last_login_at` toca el inicio de sesión (AUTH18, throttle).
- No tocar: contratos MCP, eventos ya congelados.
- Migraciones: sí (una columna nullable en `users`); expand-only; se revierte descartándola.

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
- Inicio: 2026-12-17T10:24:36+01:00
- Rama: sprint/sprint-007-f7c-hub-miembro-y-areas
- PR: PR 29
- Fin: 2026-12-17T10:49:33+01:00

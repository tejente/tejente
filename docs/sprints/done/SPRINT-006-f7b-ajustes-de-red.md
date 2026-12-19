---
id: SPRINT-006
title: "F7b Ajustes de red: descripción, valores por defecto y escalado (NS1)"
slug: f7b-ajustes-de-red
status: done
priority: 18
created_at: 2026-12-17
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [redesign, networks, settings]
---

# SPRINT-006 — F7b Ajustes de red: descripción, valores por defecto y escalado (NS1)

## Objetivo

El admin de una red cambia su nombre y descripción y fija para toda la red los valores por defecto de las áreas nuevas, el escalado de disputas y el aviso de caducidad, en una pantalla «Ajustes de la red».

## Contexto

Segunda parte de F7. Hoy el nombre se fija al crear la red; el escalado y el aviso de caducidad son por área y fijos (`expiry_warning: "P14D"` en `Knowledge.Shared.Application.Deps`).

- Plan marco: `tejente/docs/plans/2026-12-16-web-redesign-ia-first.md`, sección «F7 · Administración» y requisitos **RO1** y **NS1**.
- Reglas del repo: `tejente/CLAUDE.md` (hexagonal, `boundary`, TDD, migraciones expand-only con `mix ddd.check_migrations --lock`, eventos solo con ids y payload congelado en `test/fixtures/events/`, `scripts/verify.sh`).
- F7 se parte en cuatro sprints: 005 catálogo de roles, 006 ajustes de red, 007 hub, miembro y áreas, 008 agentes y costes.
- Diseño: `design/artifact/EditarRed.dc.html`.
- Código afectado: `Networks.Networks` (red) y `Networks.Settings` (`Settings`, `update_area`, `create_area`, `area_config_validator`); lectura del aviso de caducidad en `knowledge` y el escalado en `tejente_web` (`claim_history.ex`, `map_actions.ex`, `areas_live.ex`).

## Alcance

### Dentro

- Casos de uso para renombrar la red y fijar su descripción (el identificador no cambia), con eventos solo con ids y fixtures congelados.
- Ajustes de red en `Settings`: caducidad por defecto de las fichas (6 meses, 1 año, 2 años, nunca), política de escritura por defecto (publica al momento, la revisa quien responde, protegida), escalado de disputas (2, 3, 5 o 7 días) y aviso de caducidad (valores elegibles definidos en el plan). Cada valor es el predeterminado de la red: un área con su propio valor lo mantiene (decidido el 2026-12-17).
- Los valores por defecto precargan el formulario de crear un área y no modifican áreas existentes.
- El escalado y el aviso de caducidad de una área se resuelven como: valor del área si existe, si no el de la red, si no el valor actual fijo (sin cambio de comportamiento si nadie toca los ajustes).
- Pantalla «Ajustes de la red» (`/n/:network/settings/network` o la ruta que fije el plan) para el admin: nombre, descripción, estado y recuentos (miembros, áreas), fecha de creación si consta, valores por defecto y escalado. La descripción se muestra a los miembros en «Mis redes» y a los agentes al conectarse (en la respuesta de `whoami` solo si no cambia su forma; si cambiara, queda fuera y se anota en el plan).
- Migración expand-only si hace falta para descripción y valores en `settings`.
- Requisito NS1 en SPEC, nota en CONTEXT_MAP, plan en `docs/plans/2026-12-17-redesign-f7b-network-settings.md`.

### Fuera

- Roles (SPRINT-005), hub y páginas de miembro y área (SPRINT-007), pestaña Agentes (SPRINT-008).
- Cambiar el identificador de la red.
- Mover o borrar la red (ya existe en la administración de instancia).

## Plan de implementación

1. Plan en `docs/plans/` y NS1 en SPEC como pendiente; sin código.
2. Tests primero (verlos fallar): renombrar y describir; resolver valor de área > red > fijo; los valores por defecto precargan el formulario de área; permisos.
3. Migración expand-only si hace falta; `mix ddd.check_migrations --lock` tras revisarla.
4. Dominio, casos de uso y eventos con fixtures congelados.
5. Resolución del escalado y del aviso en los puntos donde hoy son fijos.
6. LiveView «Ajustes de la red»; precarga en el formulario de crear área.
7. Revisión en navegador con base temporal, escritorio y 375 px.
8. SPEC, CONTEXT_MAP, estado del plan; `scripts/verify.sh`.

## Decisiones ya tomadas

- El área manda sobre la red: un área con valor propio lo conserva (decidido el 2026-12-17).
- Sin ajustes, el comportamiento actual no cambia.
- El identificador de la red es fijo.
- Código, nombres y docs en inglés; textos de interfaz en español.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] El admin renombra la red y cambia su descripción; un miembro sin admin recibe error de permiso — tests.
- [ ] Con un escalado de red de 3 días y un área sin valor propio, una disputa escala a los 3 días; un área con 7 días propios escala a los 7 — test.
- [ ] Sin ningún ajuste, el escalado y el aviso de caducidad siguen siendo los actuales — test de regresión.
- [ ] Los valores por defecto precargan el formulario de crear área y no cambian las áreas que ya existen — tests.
- [ ] Los eventos nuevos llevan solo ids y sus payloads están congelados — `mix ddd.check_migrations`.
- [ ] Sin desbordamiento horizontal a 375 px — comprobación en navegador descrita en el plan.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar a mano con base temporal: cambiar ajustes y crear un área para ver los valores precargados.

## Riesgos y límites

- Qué podría romperse: la resolución del escalado y del aviso de caducidad que hoy leen valores fijos.
- No tocar: contratos MCP; eventos ya congelados.
- Migraciones: sí si hace falta; expand-only; se revierte descartando las columnas nuevas, que nada antiguo lee.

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
- Inicio: 2026-12-17T09:53:17+01:00
- Rama: sprint/sprint-006-f7b-ajustes-de-red
- PR: PR 28
- Fin: 2026-12-17T10:19:23+01:00

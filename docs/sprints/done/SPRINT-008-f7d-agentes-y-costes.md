---
id: SPRINT-008
title: "F7d Pestaña Agentes: claves y conexiones de la red"
slug: f7d-agentes-y-costes
status: done
priority: 10
created_at: 2026-12-17
depends_on: [SPRINT-007, SPRINT-001]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [redesign, web, accounts, oauth]
---

# SPRINT-008 — F7d Pestaña Agentes: claves y conexiones de la red

## Objetivo

El admin de una red ve en una pestaña «Agentes» todas las claves de API y conexiones OAuth de esa red con su dueño, perfil y último uso, y puede revocarlas.

## Contexto

Última parte de F7. Necesita el hub (SPRINT-007) y los perfiles de clave (SPRINT-001) para mostrarlos.

- Plan marco: `tejente/docs/plans/2026-12-16-web-redesign-ia-first.md`, sección «F7 · Administración» y requisitos **RO1** y **NS1**.
- Reglas del repo: `tejente/CLAUDE.md` (hexagonal, `boundary`, TDD, migraciones expand-only con `mix ddd.check_migrations --lock`, eventos solo con ids y payload congelado en `test/fixtures/events/`, `scripts/verify.sh`).
- F7 se parte en cuatro sprints: 005 catálogo de roles, 006 ajustes de red, 007 hub, miembro y áreas, 008 agentes y costes.
- Diseño: pestaña Agentes en `design/artifact/Admin.dc.html`.
- Código: `accounts` → `api_keys` (claves con red) y `oauth` (conexiones con red; `RevokeUserConnections`, `RevokeUserApiKeys` de F1); `tejente_web` compone los nombres de agente (ver F5 `ListActivity`).
- Antecedente: el admin ya puede desconectar los agentes de una persona al restablecer su contraseña (AUTH15); esto es revocar uno solo, sin tocar la cuenta.

## Alcance

### Dentro

- Casos de uso en `accounts` para listar las claves y conexiones de una red y para revocar una clave o una conexión por su id dentro de esa red, por quien administra esa red (a través de un permiso que el web construye tras comprobar la membresía, como `AccountsAdmin`).
- Pestaña «Agentes» en el hub: dueño (nombre en la red), nombre del agente, tipo (clave o conexión), perfil (`read`, `full`, personalizada), creación, caducidad y último uso; botón revocar con confirmación.
- Nunca se muestra un secreto ni su hash.
- Revocar registra quién y cuándo, sin secreto, y el agente deja de entrar a la siguiente llamada.
- Requisito en SPEC, nota en CONTEXT_MAP, plan en `docs/plans/2026-12-17-redesign-f7d-agents-tab.md`.

### Fuera

- Crear claves de otras personas.
- Cambiar el perfil de una clave ajena.
- Revocar en todas las redes de una persona (ya lo hace restablecer, AUTH15).

## Plan de implementación

1. Plan en `docs/plans/`; sin código.
2. Tests primero (verlos fallar): listar y revocar por red; un admin de otra red no puede; el secreto nunca aparece; el agente revocado deja de autenticar.
3. Casos de uso en `accounts`, eventos solo con ids y fixtures congelados si se añade alguno.
4. Composición en el web y pestaña en el hub.
5. Revisión en navegador con base temporal, escritorio y 375 px.
6. SPEC, CONTEXT_MAP, estado del plan; `scripts/verify.sh`.

## Decisiones ya tomadas

- Solo el admin de la red ve y revoca los agentes de su red.
- No se ve nunca un secreto.
- Código, nombres y docs en inglés; textos de interfaz en español.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] El admin ve las claves y conexiones de su red con dueño y perfil; no ve las de otra red — tests.
- [ ] Revocar una clave o una conexión impide que ese agente siga entrando — tests.
- [ ] El secreto y su hash no aparecen en la pantalla ni en el HTML — test.
- [ ] Un miembro sin admin no accede a la pestaña — test.
- [ ] Sin desbordamiento horizontal a 375 px — comprobación en navegador descrita en el plan.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar a mano con base temporal: crear una clave y una conexión, verlas como admin y revocarlas.

## Riesgos y límites

- Qué podría romperse: la lectura de claves y conexiones por red.
- No tocar: perfiles (SPRINT-001) ni la pantalla Conectar (SPRINT-002).
- Migraciones: no previstas.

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
- Inicio: 2026-12-17T10:54:07+01:00
- Rama: sprint/sprint-008-f7d-agentes-y-costes
- PR: PR 30
- Fin: 2026-12-17T11:18:46+01:00

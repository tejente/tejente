---
id: SPRINT-001
title: F6a Perfiles de clave read/full/custom (AK1) en claves y OAuth
slug: f6a-perfiles-de-clave
status: done
priority: 50
created_at: 2026-12-17
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [redesign, accounts, oauth, security]
---

# SPRINT-001 — F6a Perfiles de clave read/full/custom (AK1) en claves y OAuth

## Objetivo

Una clave de API o una conexión OAuth puede ser `read`, `full` o `custom`, donde `full` significa «todo lo que su dueño puede hacer en esa red, ahora y cuando cambien sus roles». No cambia ninguna pantalla más allá de lo imprescindible para seguir funcionando.

## Contexto

Primera mitad de la fase F6 del rediseño IA-first (la pantalla «Conectar» es SPRINT-002). Los commits F0–F5 y F1 ya están en `dev` (merge `2218827`).

- Plan marco: `tejente/docs/plans/2026-12-16-web-redesign-ia-first.md`, sección «F6 · Conectar» y requisito **AK1**.
- Hoy `ApiKeyProfiles` (`apps/tejente_web/lib/tejente_web/api_key_profiles.ex`) guarda siempre la lista expandida de permisos, nunca un perfil; `FindActorByApiKey` (`apps/accounts/lib/accounts/api_keys/application/find_actor_by_api_key.ex`) ya recorta los permisos de la clave a los actuales del dueño (`Roles.effective_permissions`).
- OAuth traduce scopes con `ApiKeyProfiles.for_scopes/1` en `oauth/bearer.ex` y `listen.ex`.
- Reglas del repo: `tejente/CLAUDE.md` (hexagonal, `boundary`, TDD, migraciones expand-only con `mix ddd.check_migrations --lock`, eventos congelados en `test/fixtures/events/`, `scripts/verify.sh`).

## Alcance

### Dentro

- Columna nueva `full boolean` (nullable en una migración, `default false` en una segunda, expand-only) en las claves de API de `accounts`. Una clave `full` se autentica con los permisos actuales del dueño en esa red (roles + capacidades implícitas), sin lista fija; `permissions` queda vacío o ignorado para ella.
- Los permisos internos (`ops.*`, administración de instancia y cualquiera no delegable) no se conceden nunca con `full`.
- Perfiles `read`, `full`, `custom` en `ApiKeyProfiles` en lugar de `read`, `write`, `write + decide`, `custom`. Las claves con permisos antiguos (`write`, `write + decide`) siguen funcionando igual y se etiquetan «personalizada».
- OAuth: los mismos tres perfiles en el consentimiento; `full` por OAuth sigue también al dueño (un scope que lo exprese, resuelto en `bearer.ex`/`listen.ex`).
- El formulario actual de `ApiKeysLive` ofrece los tres perfiles en lugar de los antiguos (cambio mínimo; el rediseño es SPRINT-002).
- `AK1` implementado en `docs/SPEC.md`, nota en `docs/CONTEXT_MAP.md`, plan en `docs/plans/2026-12-17-redesign-f6a-key-profiles.md`.

### Fuera

- La pantalla «Conectar», líneas de instalación por cliente y lista unificada de agentes (SPRINT-002).
- Pestaña «Agentes» de administración (F7).
- Reescribir o migrar datos de claves ya guardadas.
- Cambios en el protocolo MCP, sus herramientas o sus respuestas.

## Plan de implementación

1. Plan en `docs/plans/` y `AK1` en SPEC como pendiente; sin código.
2. Tests primero (verlos fallar): `accounts` — una clave `full` obtiene los permisos actuales del dueño, los pierde si sus roles se reducen, nunca recibe permisos internos; `api_key_profiles_test.exs` — tres perfiles y etiqueta «personalizada» para los antiguos.
3. Migración 1 (columna `full`, nullable) y migración 2 (default `false`); dominio, repositorio y `CreateApiKey` aceptan `full`; `FindActorByApiKey` expande. Revisar y bloquear con `mix ddd.check_migrations --lock`. Si cambia un evento de clave, congelar su payload nuevo.
4. `ApiKeyProfiles`: los tres perfiles, `for_scopes/1` con el scope de `full`; adaptar `bearer.ex`, `listen.ex` y el consentimiento OAuth.
5. Ajuste mínimo del formulario de `ApiKeysLive` para los tres perfiles.
6. SPEC, CONTEXT_MAP, estado del plan; `scripts/verify.sh`.

## Decisiones ya tomadas

- Marcador explícito: columna `full boolean` en las claves de API (no un permiso centinela en `permissions`).
- `full` se resuelve en cada autenticación, no al crear la clave.
- Las claves `write` / `write + decide` existentes no se migran; se muestran «personalizada».
- Los permisos internos nunca se delegan, tampoco con `full`.
- Código, nombres y docs en inglés; textos de interfaz en español.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Clave `full` con roles del dueño reducidos pierde esos permisos en la llamada siguiente — test en `accounts` y/o MCP.
- [ ] Clave `full` nunca tiene permisos internos — test.
- [ ] Clave `read` solo permite herramientas de lectura — test.
- [ ] Clave antigua `write` sigue autenticando con los mismos permisos y se etiqueta «personalizada» — test de `api_key_profiles`.
- [ ] El consentimiento OAuth ofrece los tres perfiles y el token resultante respeta el elegido, incluido que `full` siga al dueño — tests de OAuth.
- [ ] Las migraciones son expand-only y `mix ddd.check_migrations` pasa con el lock actualizado — comando.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Las pruebas manuales no son necesarias: no hay pantalla nueva.

## Riesgos y límites

- Qué podría romperse: autenticación de claves existentes y del bearer OAuth; el listener de relevos (`listen.ex`).
- No tocar: respuestas de herramientas MCP, eventos congelados (salvo congelar uno nuevo), claves guardadas.
- Migraciones: sí, dos, expand-only. Se revierte descartando la columna, que nada antiguo lee.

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
- Inicio: 2026-12-17T04:43:04+01:00
- Rama: sprint/sprint-001-f6a-perfiles-de-clave
- PR: PR 21
- Fin: 2026-12-17T04:56:26+01:00

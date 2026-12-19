---
id: SPRINT-002
title: "F6b Pantalla Conectar: cliente, método, instalación y agentes conectados"
slug: f6b-pantalla-conectar
status: done
priority: 40
created_at: 2026-12-17
depends_on: [SPRINT-001]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [redesign, web, liveview]
---

# SPRINT-002 — F6b Pantalla Conectar: cliente, método, instalación y agentes conectados

## Objetivo

Una persona conecta su asistente a una red desde una sola pantalla «Conectar» (cliente → método → instalación) y ve y desconecta sus agentes, claves y conexiones OAuth, en una lista.

## Contexto

Segunda mitad de la fase F6 del rediseño IA-first. Depende de SPRINT-001 (perfiles `read`/`full`/`custom`), que debe estar en `dev`.

- Plan marco: `tejente/docs/plans/2026-12-16-web-redesign-ia-first.md`, sección «F6 · Conectar».
- Diseño: `design/artifact/Conectar.dc.html`.
- Pantalla actual que se sustituye: `ApiKeysLive` (`apps/tejente_web/lib/tejente_web/live/api_keys_live.ex`; rutas `/n/:network/connect` y `/settings/api-keys`).
- Componentes: Cajetin (`search_box`, `list_row`, `field`, `notice`, `button`…) y el patrón de bloque con botón copiar `.cj-code` / `kn:copy` de `AccountsAdminHTML`.
- Reglas del repo: `tejente/CLAUDE.md` (TDD, `scripts/verify.sh`, revisión en navegador con base temporal).

## Alcance

### Dentro

- Una LiveView «Conectar» que sustituye a `ApiKeysLive` en el menú y en las rutas existentes.
- Paso 1, cliente: Claude, ChatGPT, Claude Code, Codex, Gemini CLI, Cursor, VS Code, OpenCode, otro.
- Paso 2, método: «correo» solo si OAuth está activo en la red; si no, solo «clave».
- Paso 3, instalación: línea o pasos por cliente con botón copiar. Si una línea no se puede comprobar (p. ej. VS Code con cabeceras), la pantalla la marca «sin confirmar» en vez de afirmarla.
- Creación de clave: nombre, perfil (`read`, `full`, `custom` con grupos de permisos), «puede recibir relevos», caducidad, resumen de lo que podrá hacer; secreto mostrado una sola vez.
- Lista «Agentes conectados»: claves y conexiones OAuth de la persona en esa red, con perfil, uso y caducidad; revocar clave, desconectar conexión.
- Plan en `docs/plans/2026-12-17-redesign-f6b-connect-screen.md`, `docs/SPEC.md` y `docs/CONTEXT_MAP.md` actualizados.

### Fuera

- Pestaña «Agentes» de administración de red, para ver claves ajenas (F7).
- Cambios en los perfiles o en OAuth (SPRINT-001).
- Cambios en el protocolo MCP.
- Inicio de sesión por código de correo.

## Plan de implementación

1. Plan en `docs/plans/`; sin código.
2. Tests de LiveView primero (verlos fallar): elegir cliente cambia la línea de instalación; el método «correo» solo aparece con OAuth activo; crear clave por cada perfil; el secreto se muestra una vez; revocar y desconectar; red suspendida.
3. Implementar `ConnectLive` y sus componentes; datos de clientes e instalación en un módulo propio y testeable.
4. Sustituir `ApiKeysLive` en rutas y menú, con redirección desde las URLs antiguas; borrar `ApiKeysLive` y sus tests cuando los nuevos los cubran.
5. Revisión en navegador, escritorio y 375 px, con base de datos temporal (`config/dev.exs` con un nombre `_tmp`; al final `mix ecto.drop` y `git checkout -- config/dev.exs`).
6. SPEC, CONTEXT_MAP, estado del plan; `scripts/verify.sh`.

## Decisiones ya tomadas

- Una sola pantalla, estilo Cajetin, solo luz.
- Las líneas de instalación no comprobadas se marcan «sin confirmar»; no se inventan.
- Las URLs antiguas redirigen a la nueva.
- El secreto de la clave se muestra solo al crearla.
- Código, nombres y docs en inglés; textos de interfaz en español.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Elegir cada uno de los nueve clientes muestra su instalación — test de LiveView.
- [ ] El método «correo» aparece solo si OAuth está activo en la red — test.
- [ ] Crear una clave con cada perfil muestra el secreto una sola vez y no vuelve a aparecer al recargar — test.
- [ ] La lista incluye claves y conexiones OAuth; revocar o desconectar impide que ese agente siga entrando — tests.
- [ ] Las URLs antiguas `/n/:network/settings/api-keys` y `/settings/api-keys` redirigen a la pantalla nueva — test.
- [ ] Sin desbordamiento horizontal a 375 px — comprobación en navegador, descrita en el plan.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
scripts/verify.sh
```

- Probar a mano con base temporal: crear una clave por perfil, copiarla, verla en la lista y revocarla.
- Resultado esperado: sin errores en consola; las claves revocadas dejan de autenticar.

## Riesgos y límites

- Qué podría romperse: enlaces del menú y de otras pantallas a la ruta antigua.
- No tocar: perfiles, OAuth, MCP, eventos.
- Migraciones o cambios de API pública: no.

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
- Inicio: 2026-12-17T05:38:16+01:00
- Rama: sprint/sprint-002-f6b-pantalla-conectar
- PR: PR 24
- Fin: 2026-12-17T05:52:15+01:00

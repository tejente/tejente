---
id: SPRINT-009
title: F8a Retirar el Mapa y el código muerto del diseño anterior
slug: f8a-retirar-mapa-y-codigo-muerto
status: done
priority: 5
created_at: 2026-12-17
depends_on: [SPRINT-002, SPRINT-008]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [redesign, web, cleanup]
---

# SPRINT-009 — F8a Retirar el Mapa y el código muerto del diseño anterior

## Objetivo

La web ya no contiene el Mapa ni restos del tema anterior (daisyUI, `Layouts.app`, clases `btn`/`toast` sueltas), de modo que todas las pantallas usan Cajetin y no queda código ni CSS que nadie ejecuta.

## Contexto

Primera parte de F8. Depende de SPRINT-002 (sustituye `ApiKeysLive`) y SPRINT-008 (cierra F7, que sustituye `MembersLive`, `AreasLive` y `NetworkAiCostsLive`), para no borrar nada que otro sprint aún toca.

- Plan marco: `tejente/docs/plans/2026-12-16-web-redesign-ia-first.md`, sección «F8 · Cleanup and review».
- Reglas del repo: `tejente/CLAUDE.md` (hexagonal, `boundary`, TDD, `scripts/verify.sh`, PARITY).
- Hallazgo previo (2026-12-17): `InboxLive`, `AskLive` y `ContributeLive` ya son las pantallas nuevas Decidir, Explorar y Aportar, reescritas en sitio; no se borran, aunque el plan marco lo decía. Lo realmente viejo es el Mapa y el código muerto del tema anterior.
- Mapa actual: `MapLive`, `MapAreaLive`, `MapClaimLive`, `MapPathLive` (`apps/tejente_web/lib/tejente_web/live/map_*.ex`), `MapActions`, `MapLayout`, sus tests en `test/tejente_web/live/map_*_test.exs` y `map_claim_actions_live_test.exs`, rutas `/n/:network/map...` en `router.ex`.
- Requisitos que se retiran: MG1–MG11 y WB12 en `docs/SPEC.md`, y sus filas en `docs/PARITY.md` (p. ej. `wb12-alias-count`).
- **Se conserva toda la lógica interna de mapas que usa o puede usar el MCP** (indicación del usuario, 2026-12-17): retirar la vista no debe afectar al MCP. En `knowledge`, nada de `graph` ni de `search` se borra aunque la vista del Mapa fuera su único consumidor web: `AreaLinks`, `FindPaths`, `Impact`, `Neighbourhood`, `Link`, `LinkPreview`, `AreaOverview`, `AreaView`, `TopClaims` y `DependencyGraph`, con sus tests. Las herramientas MCP que los usan (`list_areas`, `neighbours`, `paths`, `trace`, `link` y las demás de grafo) quedan idénticas. Solo se borra la capa de presentación del web: los cuatro LiveViews, `MapActions`, `MapLayout`, su CSS y sus tests de pantalla.
- Decisión del usuario (2026-12-17): borrar el Mapa.

## Alcance

### Dentro

- Borrar `MapLive`, `MapAreaLive`, `MapClaimLive`, `MapPathLive`, `MapActions`, `MapLayout`, sus tests de pantalla y sus rutas, y el CSS y las funciones del web que solo ellos usaban, comprobándolo con `mix compile --warnings-as-errors`, credo y búsqueda de referencias. No borrar nada de `apps/knowledge`, `apps/networks` ni `apps/accounts` por haber quedado sin consumidor web: es lógica de dominio que el MCP usa o puede usar.
- Antes de borrar `MapActions`, comprobar que ninguna herramienta MCP ni otro módulo del web llama a sus funciones; si alguna lógica es útil al MCP, se mueve (no se pierde) a un módulo del web o de `knowledge` que ya la use.
- Redirigir `/n/:network/map` y sus subrutas a Explorar (`/n/:network/explore`), para no dejar enlaces rotos.
- Quitar `Layouts.app` y cualquier layout sin uso, el tema daisyUI y sus plugins de `assets/css/app.css`, la dependencia de daisyUI en `assets/package.json`/vendor si ya nada la usa, y las clases `btn`, `toast`, etc. de `CoreComponents`; los avisos (flash) pasan a Cajetin.
- Retirar de `docs/SPEC.md` los requisitos del Mapa (marcados «retirado en F8a», no borrados) y de `docs/PARITY.md` sus filas; `elixir scripts/check_parity.exs` en verde.
- Actualizar `docs/CONTEXT_MAP.md`; plan en `docs/plans/2026-12-17-redesign-f8a-cleanup.md`.

### Fuera

- Borrar `InboxLive`, `AskLive` o `ContributeLive`: son las pantallas nuevas.
- Quitar o modificar cualquier herramienta MCP o caso de uso de dominio de grafo y mapas (`list_areas`, `neighbours`, `paths`, `trace`, `link`…), aunque ya no tengan pantalla.
- Pasada de accesibilidad y 390 px (SPRINT-010).
- Cambios de comportamiento de cualquier pantalla actual.

## Plan de implementación

1. Plan en `docs/plans/` con el inventario de lo que se borra y de lo que se conserva y por qué; sin código.
2. Comprobar con búsquedas qué referencias quedan a cada módulo del Mapa y a `Layouts.app`/daisyUI; anotar en el plan.
3. Borrar el Mapa, sus tests, rutas y filas de PARITY; añadir la redirección con su test.
4. Borrar el código que quede sin uso; `mix compile --force --warnings-as-errors`, `mix credo --strict`.
5. Quitar daisyUI y las clases antiguas; flash en Cajetin; revisar en navegador que ninguna pantalla se ve distinta.
6. SPEC, PARITY, CONTEXT_MAP, estado del plan; `scripts/verify.sh`.

## Decisiones ya tomadas

- El Mapa se borra (decidido por el usuario el 2026-12-17), con redirección a Explorar.
- `AskLive`, `ContributeLive` e `InboxLive` se quedan.
- Se conserva toda la lógica de mapas de dominio para el MCP aunque se retire la vista; no se borra nada de `knowledge` por quedar sin pantalla (indicación del usuario, 2026-12-17).
- Código, nombres y docs en inglés; textos de interfaz en español.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Ya no existen los módulos ni los tests del Mapa y `/n/:network/map`, `/map/areas/x`, `/map/claims/x` y `/map/path` redirigen a Explorar — tests y búsqueda de referencias.
- [ ] Las herramientas MCP de áreas y grafo (`list_areas`, `neighbours`, `paths`, `trace`, `link`, `explore`) responden igual: sus tests existentes pasan sin editarse y el diff del sprint no toca nada bajo `apps/knowledge/lib`, `apps/networks/lib` ni `apps/accounts/lib` salvo, si hiciera falta, mover código sin cambiar su comportamiento — `git diff --stat` y tests.
- [ ] Los módulos `AreaLinks`, `FindPaths`, `Impact`, `Neighbourhood`, `Link`, `LinkPreview`, `AreaOverview`, `AreaView`, `TopClaims` y `DependencyGraph` y sus tests siguen en el repo — comprobación de existencia.
- [ ] `grep` no encuentra `Layouts.app`, `daisyui` ni clases `btn`/`toast` en `apps/tejente_web` salvo en una lista de excepciones justificada en el plan — comando.
- [ ] Los avisos (flash) se ven con Cajetin y se cierran — test de LiveView y revisión en navegador.
- [ ] `docs/SPEC.md` marca MG1–MG11 y WB12 como retirados y `elixir scripts/check_parity.exs` termina en verde — comando.
- [ ] `mix compile --force --warnings-as-errors` y `mix credo --strict` sin avisos — `scripts/verify.sh`.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
elixir scripts/check_parity.exs
scripts/verify.sh
```

- Comprobar en navegador con base temporal que Decidir, Explorar, Aportar, Documentos, Trabajo, Actividad, Conectar, Ajustes y el hub de administración se ven igual que antes, escritorio y 375 px.

## Riesgos y límites

- Qué podría romperse: un módulo compartido que el Mapa usaba y otra pantalla también (`MapLayout`, componentes de gráficos); estilos que daisyUI daba y alguna pantalla usa sin saberlo.
- No tocar: contratos MCP, eventos, ni nada de la lógica de dominio de mapas y grafo en `knowledge`; el sprint solo borra presentación web.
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
- Inicio: 2026-12-17T13:52:13+01:00
- Rama: sprint/sprint-009-f8a-retirar-mapa-y-codigo-muerto
- PR: PR 33
- Fin: 2026-12-17T14:05:48+01:00

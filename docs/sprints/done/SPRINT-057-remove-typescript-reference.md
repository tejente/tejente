---
id: SPRINT-057
title: "Quitar la referencia TypeScript: carpeta tejente/ y todas sus menciones"
slug: remove-typescript-reference
status: done
priority: 90
created_at: 2026-12-19
depends_on: [SPRINT-043]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [cleanup, rename]
---

# SPRINT-057 — Quitar la referencia TypeScript: carpeta tejente/ y todas sus menciones

## Objetivo

El repo ya no contiene el código TypeScript original ni textos que remitan a él, y la versión Elixir se sostiene sola.

## Contexto

- Elixir es el producto; `tejente/` se usaba como especificación ejecutable de solo lectura.
- Va antes de SPRINT-044 para que el renombrado se aplique sobre un repo limpio.
- El 2026-12-19 había 140 ficheros versionados en `tejente/` y menciones a TS o TypeScript en 134 ficheros de `tejente/`.

## Alcance

### Dentro

- `git rm -r tejente/`.
- Quitar las menciones a la versión TypeScript en comentarios, moduledocs, nombres de tests, `CLAUDE.md` y documentos vigentes, conservando la explicación técnica que acompañen (reescribir la frase, no borrar el porqué).
- Borrar o adaptar lo que solo servía para leer del código TypeScript: `scripts/export_domain.ts`, `scripts/export_prompts.ts`, `scripts/gen_parity.exs`, `docs/PARITY.md`.
- `CLAUDE.md` deja de nombrar una especificación externa: la referencia son los tests y la documentación del proyecto Elixir.
- Actualizar `README`, `CONTRIBUTING` y configuración que apunten a la carpeta.

### Fuera

- Borrar ficheros sin seguimiento de git (dependencias, `.env` locales).
- Cambiar comportamiento del código Elixir.
- Renombrar a Tejente (SPRINT-043 y 044).
- Reescribir historial: sprints cerrados, planes antiguos, decisiones ya escritas, `MIGRATION-*.md`, `CHANGELOG.md`.

## Plan de implementación

1. Inventariar menciones y qué tests o scripts dependen de la carpeta.
2. Borrar la carpeta y los scripts que la leen; las fixtures ya generadas se conservan.
3. Reescribir comentarios y documentos.
4. `scripts/verify.sh`.

## Decisiones ya tomadas

- No hace falta conservar las referencias a TypeScript (Ricardo, 2026-12-19).
- Se borra también la carpeta `tejente/`; queda en el historial de git (Ricardo, 2026-12-19).
- Las fixtures exportadas desde TypeScript siguen como datos de test.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `git ls-files tejente` no devuelve nada.
- [ ] `git grep -nwE "TS|TypeScript"` fuera del historial listado en «Fuera» y de `tools/` no devuelve menciones a la versión TypeScript del producto.
- [ ] Ningún fichero vigente apunta a `../tejente` ni a `tejente/`.
- [ ] El diff de `lib/` solo cambia comentarios y documentación.
- [ ] `scripts/verify.sh` termina con «verify: all green» con el mismo número de tests que antes, o se explica cada test retirado.

## Verificación

```bash
git ls-files tejente
cd tejente && scripts/verify.sh
```

## Riesgos y límites

- Los comentarios explican decisiones de diseño: no perder la explicación al quitar la mención.
- `TS` puede aparecer con otro significado (tipos de dato, marcas de tiempo): revisar uno a uno.
- No tocar producción ni secretos.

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
- Start: 2026-12-19T13:15:26+01:00
- Branch: sprint/sprint-057-remove-typescript-reference
- PR: PR 75
- End: 2026-12-19T13:30:55+01:00

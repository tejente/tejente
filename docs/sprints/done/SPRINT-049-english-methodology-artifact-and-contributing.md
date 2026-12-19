---
id: SPRINT-049
title: "Release methodology 1b: English methodology artifact and contributing entry point"
slug: release-methodology-english-artifact-and-contributing
status: done
priority: 94
created_at: 2026-12-18
depends_on: [SPRINT-045]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [release-methodology, english, docs]
---

# SPRINT-049 — Release methodology 1b: English methodology artifact and contributing entry point

## Objetivo

La metodología de releases que hoy vive en el documento HTML de Custody queda
versionada en el repo en inglés, y un desarrollador externo entiende desde
`CONTRIBUTING.md` cómo trabajar con `dev`, `main`, commits convencionales,
Release Please y la imagen de desarrollo.

## Contexto

- Work `work_aa02367e-d5aa-4519-b7ac-36ecf5b26950`.
- Custody document `document_65aa8b70-588a-4edb-9c10-c5ffb5848ebb`: "Metodología
  del repo y releases de Tejente (HTML)". Es la fuente que se traduce.
- Este sprint complementa a SPRINT-045: convierte el documento de metodología
  en documentación del repo y enlaza la guía de contribución desde la raíz.
- No se publica ningún repo nuevo ni se toca `main`.

## Alcance

### Dentro

- Crear `docs/release-methodology.md` en inglés con la metodología completa:
  - flujo `Sprint → PR (conventional title) → CI green → merge to dev →
    release PR dev → main → Release Please → tag + GitHub Release + Docker image`;
  - commits que deciden versión (`feat`, `fix`, `feat!`, `docs`, `chore`,
    `test`, `ci`) y ejemplos en inglés;
  - trabajo en `dev`, `main` como escaparate y solo movido por release;
  - Release Please calcula versión y `CHANGELOG`;
  - build por commit y versión completa `0.x.y+build.N`;
  - reglas de la casa: `main` siempre publicable, PR obligatoria con CI en
    verde, título convencional validado, issues con plantilla, discusiones para
    preguntas y la 1.0 cuando un desconocido pueda instalar y no perder datos.
- Enlazar `docs/release-methodology.md` desde `CONTRIBUTING.md` y desde
  `sprints/README.md`.
- Traducir la sección técnica del documento a la nomenclatura actual del repo
  (`tejente/` en esta fase; mencionar que cuando exista el repo
  público será `tejente/`).
- Verificar que todo está en inglés y sin enlaces rotos.

### Fuera

- No implementa workflows, Release Please ni Docker (SPRINT-046 y 047).
- No traduce los sprints ya terminados ni el historial git.
- No crea el repo público.
- No cambia código de producto.

## Plan de implementación

1. Leer el documento de Custody y el `CONTRIBUTING.md` creado en SPRINT-045.
2. Escribir `docs/release-methodology.md` en inglés, conservando las decisiones
   y cifras de versión y build.
3. Enlazarlo desde `CONTRIBUTING.md` y `sprints/README.md`.
4. Revisar enlaces y términos con `rg`.
5. Abrir PR con título convencional en inglés.

## Decisiones ya tomadas

- La documentación metodológica del repo se mantiene en inglés.
- La fase de ensayo no cambia el nombre `tejente/` hasta SPRINT-044;
  el documento indica la transición a `tejente/`.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Existe `docs/release-methodology.md` en inglés con todas las secciones de la metodología de Custody.
- [ ] `CONTRIBUTING.md` y `sprints/README.md` enlazan al documento.
- [ ] No hay enlaces relativos rotos ni referencias a `tejente/` sin explicar la transición a `tejente/`.
- [ ] El diff no toca workflows, Docker, `mix.exs` ni código de producto.
- [ ] CI en verde y PR con título convencional en inglés.

## Verificación

```bash
test -f docs/release-methodology.md
rg -n "release-methodology" CONTRIBUTING.md sprints/README.md docs/release-methodology.md
rg -n "sprint:|empezar|encolar|bloquear" docs/release-methodology.md || true
git diff --check
```

## Riesgos y límites

- No inventar reglas nuevas: reflejar el documento de Custody y las decisiones
  tomadas por Ricardo.
- No incluir secretos ni nombres de infraestructura sensibles.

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
- Start: 2026-12-18T22:45:29+01:00
- Branch: sprint/sprint-049-release-methodology-english-artifact-and-contributing
- PR: PR 65
- End: 2026-12-18T22:48:27+01:00
- PR: PR 65
- End: 2026-12-18T22:48:32+01:00
- Worktree: ../tejente-SPRINT-049
- Executor: sprint-executor (sonnet) — 29e5647 docs(release): add english release methodology guide; 5b6162c docs(release): link the release methodology from contributing and sprints readme
- Review: sprint-reviewer — no blockers; doc faithful to Custody document_65aa8b70-588a-4edb-9c10-c5ffb5848ebb, links resolve, docs-only diff, commitlint 0 problems for every commit
- CI: no checks reported on the branch (elixir-ci.yml is path-filtered to tejente/**; docs-only PR), PR 65 MERGEABLE
- Merge (commit): 8d51a91 docs(release): add english release methodology guide (#65) — squash-merged into dev (PR already merged when auto-merge was requested)

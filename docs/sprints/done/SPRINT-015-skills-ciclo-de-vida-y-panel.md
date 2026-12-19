---
id: SPRINT-015
title: "Biblioteca de skills 3/3: archivar, reactivar, panel de atrasados y aceptación con dos agentes"
slug: skills-ciclo-de-vida-y-panel
status: done
priority: 43
created_at: 2026-12-17
depends_on: [SPRINT-014]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, skills, web, mcp]
---

# SPRINT-015 — Biblioteca de skills 3/3: archivar, reactivar, panel de atrasados y aceptación con dos agentes

## Objetivo

El dueño puede archivar una skill entera y reactivarla sin perder versiones ni historial, ve en la web qué agentes van atrasados y con qué fecha límite, cada skill declara para qué agentes vale, y todo el recorrido del work queda probado con dos agentes en una red de simulación.

Tercero de tres sprints en cola del work `work_dbe24395-d0d0-49b0-a361-e9b211c5223c`.

## Contexto

Requiere SPRINT-013 y SPRINT-014 y el plan `tejente/docs/plans/2026-12-17-skill-library.md`.

- El panel sigue la idea de la web como sala de control (plan `docs/plans/2026-12-16-web-redesign-ia-first.md`): la web decide y supervisa; los usuarios conversan desde su agente. Tema claro únicamente; sigue las guías de `AGENTS.md` y el patrón de pantallas ya existentes (pestaña Agentes del plan `2026-12-17-redesign-f7d-agents-tab.md`).
- `archive` también vale para una futura skill de red `system` si una empresa prefiere trabajar de otra forma, aunque esa skill es otro work (`work_7ff6d460-a429-4069-a471-c0bfaf3d6669`) y no entra aquí.
- Los textos nuevos de la UI siguen el criterio vigente del repo; no se abre aquí el trabajo multiidioma (`work_df8ed8fe-5039-4bbb-8db0-8f4e85fc1cc3`).

## Alcance

### Dentro

- `skill archive`: archiva la skill entera; deja de ofrecerse para instalar y de generar avisos de actualización, de atraso y de obligatoriedad; no borra versiones ni historial. Lo hace el dueño del área o un administrador.
- `skill reactivate`: una skill archivada vuelve a ofrecerse con su última versión aprobada y recupera avisos y seguimiento por agente.
- Fecha límite opcional por versión, que fija el dueño al aprobar una versión de una skill `required`; `skill list/get` y el panel la muestran, y los avisos al dueño la tienen en cuenta.
- Compatibilidad declarada al publicar (para qué agentes vale y qué necesita); si una versión exige algo que un agente no tiene, no se le ofrece en `list` ni en `install`, y no cuenta como atrasado.
- Panel web de skills (LiveView) para quien puede decidir en el área: lista de skills con versión oficial y nivel, quién lleva cada versión, quién va atrasado y con qué fecha límite, versiones pendientes de aprobar y skills archivadas. Solo muestra lo que el actor puede ver por área.
- Prueba de aceptación del work con dos agentes y una red de simulación en el propio conjunto de tests: publicar v2, aprobar en estable, aviso al agente con la v1, actualización verificando el hash, informe de ambos en v2 en el panel, retirar la v2 y volver a la v1, archivar y reactivar, y una versión sin aprobar que nunca se ofrece.

### Fuera

- Acceso de terceros a versiones pendientes, firma criptográfica, instalación automática sin intervención, skills entre redes.
- Bloquear agentes por skills obligatorias (nunca).
- La skill de red `system` y el trabajo multiidioma.
- Ejecución real contra la red de Laura o producción.

## Plan de implementación

1. Ampliar el plan con archivo/reactivación, fecha límite, compatibilidad y panel; tests de dominio primero (estados de archivo, atraso con fecha, compatibilidad).
2. Migración expand: estado archivado, fecha límite por versión, campos de compatibilidad; adaptadores Ecto y en memoria.
3. `Archive` y `Reactivate`, y que catálogo, avisos y seguimiento los respeten.
4. Fecha límite en la aprobación y en los avisos; compatibilidad en `list` e `install`.
5. Panel LiveView con permisos por área y estados vacíos claros; tests de LiveView.
6. Prueba de aceptación con dos agentes en red de simulación dentro de la suite.
7. SPEC, CONTEXT_MAP, `help`/`hints`, `migrations.lock`, `scripts/verify.sh`.

## Decisiones ya tomadas

- Archivar no borra nada y es reversible con `reactivate`; reactivar vuelve a ofrecer la última versión aprobada.
- La fecha límite la fija el dueño del área al aprobar, solo tiene sentido para skills `required` y nunca bloquea a un agente: solo señala y avisa.
- El panel es para quien puede decidir en el área; el resto de actores solo ve el catálogo.
- La aceptación se prueba con agentes simulados en la suite; la comprobación con agentes reales la hace Ricardo a mano en una red desechable, nunca la de Laura.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Archivar una skill la quita de `list`/`install`, detiene avisos de actualización y de atraso y conserva versiones e historial; reactivar la devuelve con su última versión aprobada y retoma los avisos — test.
- [ ] Solo el dueño del área o un administrador puede archivar y reactivar; cualquier otro recibe el error de permisos — test.
- [ ] Una fecha límite en una versión `required` aparece en `list`, `get` y el panel, y el aviso al dueño la cita; una `optional` o `recommended` no admite fecha límite — test.
- [ ] Una versión incompatible con un agente no se ofrece a ese agente en `list` ni `install` y no lo marca como atrasado — test.
- [ ] El panel lista agentes atrasados por skill con su fecha límite, solo para quien puede decidir en el área, y respeta la visibilidad por área — test LiveView.
- [ ] Aceptación con dos agentes en red de simulación: v2 aprobada en estable, el agente con la v1 recibe aviso, actualiza verificando el hash, el panel muestra ambos en v2; retirar la v2 los devuelve a la v1; una versión sin aprobar no se ofrece nunca — test de aceptación.
- [ ] Ninguna acción de agente ni de web se bloquea por no tener una skill obligatoria — test.
- [ ] La migración es solo expansión y `mix ddd.check_migrations` pasa.
- [ ] `scripts/verify.sh` termina con `verify: all green`.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

Comprobación manual de Ricardo tras el merge (no la hace el ejecutor): con dos agentes reales en una red de simulación, nunca la de Laura, repetir el recorrido de la aceptación y revisar el panel.

## Riesgos y límites

- El panel puede mostrar nombres de agentes o personas: debe respetar permisos del área y no enseñar a quien no puede decidir.
- Archivar una skill obligatoria no debe dejar avisos huérfanos: cubrirlo con test.
- No tocar la red de Laura, producción, secretos ni despliegue.
- Migración nueva (solo expansión): se revierte en un release posterior.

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
- Inicio: 2026-12-17T16:06:21+01:00
- Rama: sprint/sprint-015-skills-ciclo-de-vida-y-panel
- PR: PR 37
- Fin: 2026-12-17T16:43:51+01:00

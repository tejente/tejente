---
id: SPRINT-037
title: "Pending 3/3: fuentes de skills, punteros y accesos, bandeja «Hoy» del panel y aceptación"
slug: pending-fuentes-nuevas-panel-y-aceptacion
status: done
priority: 18
created_at: 2026-12-17
depends_on: [SPRINT-036, SPRINT-033, SPRINT-024]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [pending, panel, skills, pointers, access, acceptance]
---

# SPRINT-037 — Pending 3/3: fuentes de skills, punteros y accesos, bandeja «Hoy» del panel y aceptación

## Objetivo

`pending` también avisa de la skill atrasada, de los punteros y de las peticiones de acceso que esperan al dueño, la persona ve en el panel la suma de las bandejas de sus agentes como su bandeja «Hoy», y el work queda aceptado de punta a punta.

## Contexto

Tercero y último sprint del work `work_f3e1d1ba-9cfc-4cfa-bf2f-96b7d48aab48`. Usa el registro de fuentes (`PendingSource`) de SPRINT-035 y la bandeja de SPRINT-036; esas fuentes nuevas dependen de lo que añaden otros sprints, por eso depende de SPRINT-033 (peticiones de acceso) y SPRINT-024 (punteros).

- Del work «Definir la skill de red system» (`work_7ff6d460-a429-4069-a471-c0bfaf3d6669`): «Sin handoff a toda la red: `pending` avisa de skill atrasada». Hoy la biblioteca de skills (SPRINT-013 a 015) sabe qué versión reportó cada clave, y SPRINT-016 envía avisos de actualización como handoffs del sistema; `pending` es el sitio natural para eso.
- Del work de permisos descubribles: «pending del dueño lista peticiones de acceso» (`areq_`, SPRINT-033). Del work de punteros: las propuestas y revisiones de punteros esperan al dueño con `decide` (SPRINT-024); las verificadas rotas o por caducar llegan al dueño (SPRINT-026).
- Web como panel de lectura: el panel muestra la misma lista como bandeja «Hoy» de la persona; no se decide desde ahí (cada ítem enlaza a la pantalla que ya existe para su cierre).
- Leer `tejente/CLAUDE.md`, los planes y ADR de SPRINT-035 y 036, y `docs/I18N.md` (los textos de interfaz del panel van en Gettext).

## Alcance

### Dentro

- Fuentes nuevas registradas en `PendingSource` y en la bandeja (eventos que las mantienen declarados por cada una):
  - `skill_update`: la clave tiene instalada una versión de una skill de la biblioteca anterior a la última aprobada del canal que sigue; `closes_with` es `skills` (instalar o actualizar). Es lo que sustituye a mandar un handoff por cada actualización, sin retirar todavía los avisos de sistema de SPRINT-016.
  - `access`: peticiones de acceso (`areq_`) a áreas del dueño; `closes_with` es `decide`; solo las ve quien decide ese área.
  - `pointer`: propuestas de puntero y de revisión de instrucciones que esperan al dueño (`decide`), y punteros de sus áreas marcados rotos o a punto de caducar cuando SPRINT-026 los emita.
- Bandeja «Hoy» del panel: una pantalla de solo lectura de la persona con la suma de las bandejas de todas sus claves, agrupada por tipo y ordenada como `pending`, con el agente de cada ítem (`via`) y un enlace al sitio donde se cierra; sin botones de acción. Textos en Gettext; revisión a 375 px y en escritorio con base temporal.
- Aviso en `whoami` de que hay pendientes (solo el recuento total y el tipo más urgente), sin sustituir a `pending`.
- Aceptación del work completa en una red de simulación (escenario en los criterios).
- Actualizar el work y dejar la claim resultante según la regla general de la red; SPEC, CONTEXT_MAP y estado del plan en «hecho».

### Fuera

- Retirar los avisos de actualización de skills enviados como handoffs del sistema (SPRINT-016) o el handoff de asignación de works: es un cambio de conducta que se decide aparte cuando `pending` lleve un tiempo en uso.
- Fases de workflow con responsable (work «Pipelines de works»): cuando exista, será una fuente más.
- Decidir o acusar desde el panel; notificaciones push.
- Bandejas por rol o equipo.

## Plan de implementación

1. Tests primero: cada fuente nueva entra y sale con sus eventos; un ítem de acceso solo lo ve su dueño; la skill atrasada deja de salir al actualizar.
2. Implementar las tres fuentes sobre los casos de uso existentes y declarar sus eventos en el consumidor de SPRINT-036.
3. Suma por persona de las bandejas de sus claves, con visibilidad comprobada al leer.
4. Pantalla «Hoy» del panel en solo lectura, con Gettext y comprobación a 375 px.
5. Línea de `whoami`.
6. Escenario de aceptación completo y actualización del work y su claim.
7. SPEC, CONTEXT_MAP, estado del plan, `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- En el panel, la misma lista es la bandeja «Hoy» de la persona; la persona ve la suma de sus agentes (Ricardo, 2026-12-17).
- `pending` avisa de la skill atrasada en vez de mandar un handoff a toda la red (Ricardo, 2026-12-17, work de la skill de red).
- Propuestas de planificación: los avisos de sistema de skills y el handoff de asignación de works se conservan y se decide su retirada más adelante; el panel es de solo lectura.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Una clave con una skill en una versión anterior a la aprobada recibe un ítem `skill_update` que apunta a `skills`; al actualizar y reportar la nueva versión, desaparece — test.
- [ ] Una petición de acceso a un área aparece en el `pending` del dueño con quién, para qué y `decide` como acción, y solo en el suyo; al decidirla sale — test.
- [ ] Una propuesta de puntero y una revisión de instrucciones aparecen al dueño y salen al decidirlas — test.
- [ ] El panel «Hoy» de una persona con dos agentes muestra la suma de sus bandejas, agrupada y ordenada, con el agente de cada ítem, sin ningún botón de acción, y sin lo que la persona no ve — test de LiveView y comprobación a 375 px.
- [ ] Escenario de aceptación del work: handoff sin acusar, propuesta en un área de la que el agente es dueño, gap asignado, work asignado y documento en custody sin leer; `pending` devuelve los cinco agrupados con totales, antigüedad y acción que cierra cada uno, sin ejecutar nada; tras acusar el handoff y decidir la propuesta con sus tools, `pending` ya no los lista; un agente sin acceso al área no ve sus pendientes — test de integración.
- [ ] La bandeja se mantiene al decidir, acusar y cerrar en las fuentes nuevas y reconstruirla da lo mismo — tests de equivalencia.
- [ ] Todo en redes de simulación creadas por el test, nunca la de Laura; el work queda actualizado con su claim; `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP y en el panel, con base temporal: dejar un pendiente de cada tipo para dos agentes de una persona, mirar `pending` por cada clave y el panel «Hoy».
- Resultado esperado: cada agente ve lo suyo, el panel muestra la suma y todo desaparece al cerrarlo con su tool.

## Riesgos y límites

- Qué podría romperse: que una fuente nueva liste algo que quien llama no puede decidir o ver; contar dos veces un asunto que ya llega por handoff; el panel mostrando pendientes de un área que la persona ya no ve.
- Qué no debe tocarse bajo ningún concepto: `handoff`, `skills`, `decide`, los avisos de sistema existentes, eventos congelados, producción y secretos.
- Migraciones, cambios de esquema o de API pública: no esperadas; tipos de ítem nuevos en `pending` y una pantalla nueva.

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
- Inicio: 2026-12-18T19:55:22+01:00
- Rama: sprint/sprint-037-pending-fuentes-nuevas-panel-y-aceptacion
- PR: PR 62
- Fin: 2026-12-18T20:45:47+01:00

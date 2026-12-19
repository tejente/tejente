---
id: SPRINT-029
title: "Roles 2/4: subáreas que solo restringen y permiso efectivo persona ∩ agente"
slug: roles-herencia-y-capas
status: done
priority: 26
created_at: 2026-12-17
depends_on: [SPRINT-028]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [roles, permissions, agents, inheritance]
---

# SPRINT-029 — Roles 2/4: subáreas que solo restringen y permiso efectivo persona ∩ agente

## Objetivo

Una subárea hereda la matriz y la visibilidad de su área madre y solo puede restringirlas, y un agente nunca puede más que su persona aunque su clave diga admin; los niveles `propose` y `write` de la matriz gobiernan ya la escritura.

## Contexto

Segundo de cuatro sprints del work `work_55df40b2-eca7-4a6a-bf35-919d4284127b`. Parte del modelo de SPRINT-028 (matriz por rol y área, niveles acumulativos, visibilidad `invisible`/`discoverable`/`open`).

- Tres capas del work: la persona tiene roles; el agente tiene alcances de clave; el permiso efectivo es la intersección. Hoy una clave `full` actúa con lo que pueda su dueño en cada llamada (AK1) y una clave con `permissions` tiene un subconjunto de los permisos de su dueño (ADR-034); este sprint cierra el hueco de que ningún límite use la matriz de áreas.
- Regla de herencia (work «Permisos descubribles»): una subárea puede ser más restrictiva que su madre, nunca menos; una subárea invisible bajo una madre descubrible no se deduce por comparación.
- Hoy los agentes no deciden como dueños, solo por delegación (`ConfigAccessControl`); se respeta.
- Leer `tejente/CLAUDE.md`, el ADR y el plan de SPRINT-028.

## Alcance

### Dentro

- Herencia en el árbol de áreas: la celda efectiva de un rol en una subárea es la menor entre la de la madre y la propia, y sin celda propia hereda la de la madre; la visibilidad de una subárea no puede ser más abierta que la de su madre (`open` > `discoverable` > `invisible`).
- Validación al escribir: `role update` rechaza una celda de subárea más abierta que la de su madre y una visibilidad más abierta, con un error que nombra el área y el nivel de la madre. Cambiar la madre a algo más restrictivo recalcula lo heredado sin dejar celdas hijas por encima.
- Intersección persona ∩ agente en un único punto del acceso: para un agente, el nivel efectivo por área es el menor entre el de su persona y el que su clave permite (una clave `full` permite lo de su persona; una clave con alcances permite solo lo que sus alcances cubren). Un agente nunca supera a su persona, tampoco con una clave marcada de admin.
- Niveles `propose` y `write` aplicados: quien no llega a `propose` en un área no puede proponer ahí; quien no llega a `write` no escribe donde la política exige ese nivel; la política de escritura del área (`policy.level`) y su matriz se componen, gana la más restrictiva.
- Tests de equivalencia: todo comportamiento de acceso que existía en SPRINT-028 se mantiene salvo donde este sprint restringe, y esos casos están listados en el test.
- Nota de SPEC (`RP…`), CONTEXT_MAP y actualización del ADR de roles.

### Fuera

- Caducidad de asignaciones y candados de admin (SPRINT-030).
- `effective` y vista previa (SPRINT-031), aunque este sprint deja la función de cálculo que reutilizarán.
- El aviso de área descubrible y la petición de acceso.
- Cambiar delegaciones por actor.

## Plan de implementación

1. Tests de dominio primero: herencia por mínimo, visibilidad no más abierta que la madre, intersección persona-agente, niveles acumulativos aplicados a propose/write.
2. Una función pura de «nivel efectivo» (rol × área × capa) en el dominio de `knowledge`, usada por `ConfigAccessControl` y por cualquier caso de uso que compruebe `propose` o `write`; sin segundo camino de cálculo.
3. Validación en `role update` y recálculo al restringir una madre.
4. Comprobar de punta a punta que ningún caso de uso de escritura lee el permiso por otra vía; ajustar los que lo hagan.
5. SPEC, CONTEXT_MAP, ADR, `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- Las subáreas heredan y solo pueden restringir, nunca abrir más que el padre (Ricardo, 2026-12-17).
- El permiso efectivo es la intersección de persona y agente: un agente nunca puede más que su persona aunque su clave diga admin (Ricardo, 2026-12-17).
- Sin denegaciones explícitas: restringir una subárea es no conceder, no negar (Ricardo, 2026-12-17).
- Propuesta de planificación: el nivel efectivo se calcula en un solo sitio puro y todo lo demás lo consulta.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Una subárea sin celda propia hereda el nivel de su madre; con celda propia más baja, gana la más baja — tests de dominio.
- [ ] `role update` rechaza una celda o visibilidad de subárea más abierta que la madre, con el nombre del área y el nivel — test de MCP.
- [ ] Restringir una madre baja lo heredado y no deja una hija por encima — test.
- [ ] Un agente con clave `full` de una persona sin acceso a un área no la ve ni la escribe; con una persona admin y una clave de alcance corto, solo llega a lo que la clave cubre — tests.
- [ ] Quien tiene `read` no propone, quien tiene `propose` no escribe donde se exige `write`, y la política de escritura del área más restrictiva gana — tests.
- [ ] Una subárea invisible bajo una madre descubrible responde igual que si no existiera nada — test.
- [ ] La batería de acceso de SPRINT-028 pasa; los cambios de comportamiento están listados en el test de equivalencia; todo en redes de simulación creadas por el test, nunca la de Laura; `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: área `comercial` abierta con subárea `nominas` invisible, y un agente con clave de una persona lectora.
- Resultado esperado: el agente lee `comercial`, no recibe nada de `nominas` y no puede escribir donde su persona no puede.

## Riesgos y límites

- Qué podría romperse: cualquier caso de uso que compruebe permisos por su cuenta y no por el cálculo único; claves `full` existentes cuyo dueño tenga menos de lo que el agente hacía por una vía lateral.
- Qué no debe tocarse bajo ningún concepto: las delegaciones por actor, los alcances de clave como estructura (`api_key.permissions`), eventos congelados, producción y secretos.
- Migraciones, cambios de esquema o de API pública: no esperados; si el recálculo de lo heredado necesita guardar algo, que sea expansión y se diga en el plan.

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
- Inicio: 2026-12-18T06:51:50+01:00
- Rama: sprint/sprint-029-roles-herencia-y-capas
- PR: PR 51
- Merge (commit): 810f87b8b2043758c2f9a3ee731b4755d6e7e33c
- Fin: 2026-12-18T07:48:32+01:00

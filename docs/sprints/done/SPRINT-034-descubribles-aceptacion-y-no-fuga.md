---
id: SPRINT-034
title: "Descubribles 3/3: aceptación completa y batería de no fuga"
slug: descubribles-aceptacion-y-no-fuga
status: done
priority: 21
created_at: 2026-12-17
depends_on: [SPRINT-033]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [permissions, discoverable, acceptance, security]
---

# SPRINT-034 — Descubribles 3/3: aceptación completa y batería de no fuga

## Objetivo

El escenario completo del work de permisos descubribles queda demostrado de punta a punta en una red de simulación, con una batería de pruebas que garantiza que ni las áreas invisibles ni el contenido de las descubribles se filtran por ninguna tool, y el work se cierra con su claim.

## Contexto

Tercero y último sprint del work `work_84380c3e-771b-4021-b968-ed8c46f836d6`. Cierra SPRINT-032 (puerta, nivel por el dueño y gap dirigido) y SPRINT-033 (petición de acceso, concesión temporal). El work reconoce el riesgo de que el propio aviso filtre; este sprint lo convierte en pruebas permanentes.

- Criterio de aceptación del work: «En una red de simulación (nunca la de Laura): área finanzas invisible y área comercial descubrible; un agente sin permiso pregunta por ambas: de finanzas no recibe ni confirmación de existencia; de comercial recibe aviso con dueño y opción de gap o petición de acceso, sin contenido. Pide acceso con motivo, el dueño lo ve en pending, aprueba temporal y el agente ya lee; al caducar, vuelve a no ver. Al terminar, actualiza el work y deja la claim resultante según la regla general.»
- Las tools que podrían filtrar existencia o contenido: `search`, `explore`, `get_claim`, `neighbours`, `paths`, `trace`, `history`, `list_claims`, `list_areas`, `custody`, `work`, `entity`, `pointer`, `handoff`, `subscribe`, `expect_questions` y `report_gap` (la lista exacta se toma de las tools reales al escribir el plan).
- Leer `tejente/CLAUDE.md` y el plan y ADR de SPRINT-032 y 033.

## Alcance

### Dentro

- Test de integración con el escenario de aceptación del work, de principio a fin, en una red creada por el test.
- Batería de no fuga: para cada tool de la lista, con un actor sin acceso, un caso con área invisible (la respuesta es idéntica a que no existiera: mismo error, misma forma de respuesta, sin diferencia de campos) y un caso con área descubrible (solo puede aparecer la puerta: área, descripción corta y dueño, nunca contenido, ids de claims ni recuentos). Los casos de entidades, punteros, works, subáreas invisibles bajo madre descubrible y ids adivinados forman parte de la batería.
- Prueba de no-comparación: dos redes iguales salvo una claim en un área invisible dan respuestas idénticas a un mismo actor sin acceso en cada tool de la lista.
- Prueba de alcance de la concesión: con acceso concedido a un área, una subárea invisible o restringida, una claim restringida a un rol y las entidades, punteros y works de esas zonas no se filtran por ninguna tool de la lista.
- Prueba de caducidad: tras vencer una concesión, la batería vuelve a su estado sin acceso.
- Corregir lo que la batería destape (si una tool filtra, se arregla en su caso de uso sin cambiar su contrato para quien sí ve el área).
- Actualizar el work (`work update`/`close` con resultado) y dejar la claim resultante según la regla general de la red; SPEC, CONTEXT_MAP y estado del plan en «hecho».

### Fuera

- Nuevas funcionalidades de permisos, niveles o tools.
- Pantallas web.
- Cambiar el umbral de relevancia de la puerta (SPRINT-032) salvo que la batería demuestre una fuga.

## Plan de implementación

1. Listar las tools reales que devuelven datos de áreas y construir la tabla de casos de la batería.
2. Escribir primero el escenario de aceptación y la batería; ver cuáles fallan.
3. Corregir cada fuga detectada en su caso de uso, con test propio.
4. Prueba de no-comparación y de caducidad.
5. Actualizar el work y su claim; SPEC, CONTEXT_MAP, estado del plan; `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- El nivel invisible no confirma ni niega nada, y una subárea invisible bajo una madre descubrible responde idéntica a que no existiera (Ricardo, 2026-12-17).
- Las pruebas se hacen en redes de simulación creadas por el test, nunca en la de Laura (el criterio del work).
- Propuesta de planificación: la batería se mantiene como suite permanente que cualquier tool nueva debe ampliar (se documenta en `CLAUDE.md` del paquete).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] El escenario de aceptación del work pasa de punta a punta: `finanzas` invisible y `comercial` descubrible; el agente sin permiso no recibe ni confirmación de `finanzas`; de `comercial` recibe la puerta con dueño y la opción de gap o petición, sin contenido; pide acceso con motivo, el dueño lo ve en `pending`, aprueba temporal, el agente lee y al caducar vuelve a no ver — test de integración.
- [ ] Para cada tool de la lista, un actor sin acceso recibe una respuesta idéntica con y sin una claim en un área invisible — batería de no-comparación.
- [ ] Para cada tool de la lista, un área descubrible solo puede dar la puerta y nunca contenido, ids de claims ni recuentos — batería.
- [ ] Entidades, punteros, works y subáreas invisibles bajo madre descubrible no se filtran por ninguna tool — batería.
- [ ] Con acceso concedido a \`comercial\`, ninguna tool de la lista deja ver una subárea invisible o restringida de \`comercial\` ni una claim restringida a un rol que no se tiene — batería.
- [ ] Tras caducar una concesión, la batería de sin acceso vuelve a pasar — test.
- [ ] El work queda actualizado con su resultado y deja la claim resultante; todo en redes de simulación creadas por el test, nunca la de Laura; `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP el escenario del work en una red de pruebas, siguiendo los pasos del criterio de aceptación.
- Resultado esperado: coincide con lo descrito por el work, paso a paso.

## Riesgos y límites

- Qué podría romperse: arreglar una fuga puede cambiar la forma de una respuesta para quien no ve el área; no debe cambiar nada para quien sí la ve.
- Qué no debe tocarse bajo ningún concepto: contratos de las tools para quien tiene acceso, eventos congelados, producción y secretos.
- Migraciones, cambios de esquema o de API pública: no.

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
- Inicio: 2026-12-18T13:49:41+01:00
- Rama: sprint/sprint-034-descubribles-aceptacion-y-no-fuga
- PR: PR 58
- Fin: 2026-12-18T15:22:26+01:00

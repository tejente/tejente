---
id: SPRINT-032
title: "Descubribles 1/3: nivel que pone el dueño, aviso de puerta en search y gap dirigido"
slug: descubribles-puerta-en-search-y-gap-dirigido
status: done
priority: 23
created_at: 2026-12-17
depends_on: [SPRINT-029]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [permissions, discoverable, search, gaps, mcp]
---

# SPRINT-032 — Descubribles 1/3: nivel que pone el dueño, aviso de puerta en search y gap dirigido

## Objetivo

El dueño de un área decide si es invisible, descubrible o abierta; cuando alguien sin permiso pregunta algo que vive en un área descubrible, `search` le enseña la puerta (que el área existe, quién es su dueño y que hay conocimiento sobre su pregunta) sin ningún contenido, y puede dejar un gap dirigido a ese dueño; en un área invisible no se confirma ni se niega nada.

## Contexto

Primero de tres sprints del work `work_84380c3e-771b-4021-b968-ed8c46f836d6` («Permisos descubribles», pregunta de Laura debatida con Ricardo; red muse, área producto). Lee el work con `work get` (la red es la fuente de verdad): su descripción fija las reglas y su criterio de aceptación es el de SPRINT-034.

- Hoy ADR-025: un área que el actor no ve no existe para él. Este sprint enmienda esa regla solo para el nivel descubrible, con un ADR nuevo (siguiente número libre al escribirlo).
- SPRINT-028 guarda el nivel de visibilidad por área (`invisible`, `discoverable`, `open`) y lo trata como invisible mientras tanto; SPRINT-029 ya garantiza que una subárea no es más abierta que su madre y que una subárea invisible bajo una madre descubrible responde como si no existiera. Este sprint le da su comportamiento.
- Principio del work: el nivel lo pone el dueño del área, nunca el que pregunta. El propio aviso puede filtrar si la pregunta es delicada.
- `Knowledge.Search.Application.Search` ya separa avisos del resultado (las entidades van en `entities`, «nunca en `results`, no cambian `outcome` ni los gaps»); la puerta sigue ese patrón.
- `ReportGap` hoy solo acepta `suggested_area` de un área que el actor ve; `manage_areas` (MCP) gestiona las áreas; el catálogo y el control de acceso están en `ConfigAccessControl` y `Context.can_see_area?`.
- Leer `tejente/CLAUDE.md`, el ADR y el plan de roles de SPRINT-028 y `AGENTS.md`.

## Alcance

### Dentro

- Plan `docs/plans/2026-12-17-discoverable-permissions.md` con los tres cortes, R-ids `DS1…` en `docs/SPEC.md`, `docs/CONTEXT_MAP.md` y ADR que enmiende ADR-025 y fije qué se revela y qué nunca.
- El dueño del área (y el admin de la red) fija su nivel de visibilidad por MCP con `manage_areas` (campo `visibility` en la acción de actualizar); quien pregunta no lo cambia; una subárea no puede quedar más abierta que su madre (regla de SPRINT-029). El cambio queda en historial.
- Puerta en `search`: cuando la pregunta tiene respuesta relevante solo en áreas `discoverable` que el actor no puede leer, la respuesta lleva un aviso aparte `doors` (nunca en `results`): por área, `area`, su descripción corta, `owner` (el rol o la persona dueña, como la red lo muestra a cualquiera) y un texto fijo «hay conocimiento sobre esta pregunta; no se muestra su contenido», más `guidance` en inglés que ofrece dejar un gap dirigido al dueño o pedir acceso (la petición llega en SPRINT-033). El aviso no cambia `answered`, `outcome` ni cuenta como gap.
- Qué nunca revela la puerta: ni texto, ni extractos, ni ids de claims, ni puntuación, ni cuántas claims hay, ni el tipo, estado o fecha de nada; solo el área y que hay algo. Se emite una puerta por área como máximo.
- Umbral: la puerta solo aparece cuando la coincidencia superaría el mismo listón que haría «respondida» a una claim visible; una pregunta que no tiene nada que ver no la dispara. La búsqueda sobre áreas descubribles reutiliza la recuperación existente restringida a esas áreas, sin guardar nada nuevo.
- Áreas invisibles: ninguna puerta, ninguna pista ni diferencia de forma, tiempo de respuesta razonable o textos con la respuesta de un área que no existe; incluye una subárea invisible bajo una madre descubrible (si la pregunta solo vive en la subárea, la respuesta es idéntica a que no existiera nada).
- Gap dirigido: `report_gap` acepta `suggested_area` de un área descubrible que el actor no puede leer, la asigna y le llega a su dueño por su bandeja y resumen como cualquier gap; la respuesta al que pregunta solo confirma el gap y el área (nunca nada de su contenido). En una invisible se rechaza igual que hoy.
- `list_areas` y las vistas de áreas que ve cualquier miembro muestran las áreas descubribles como puerta (nombre, descripción corta y dueño, marcadas `discoverable`, sin recuentos ni contenido) y nada de las invisibles.
- Entidades, punteros y works heredan el nivel de su área: no aparecen en `entities`, `related` ni en ninguna salida de quien no puede leer el área, y no generan puerta por sí solos (la puerta sale de claims); tests lo comprueban para cada tipo.
- Permisos: sin permiso nuevo para leer la puerta (es parte de `search`); la acción `manage_areas` conserva el suyo. Descripciones de `search`, `report_gap` y `manage_areas`, `help` y `hints` (inglés) y errores de entrada que dicen el campo y la vía correcta (ADR-049).

### Fuera

- La petición de acceso, su aprobación y el acceso temporal (SPRINT-033).
- Cambiar las matrices de roles o el cálculo de nivel de SPRINT-028 y SPRINT-029.
- Notificar al dueño en tiempo real de cada puerta mostrada (el gap ya llega por su bandeja y resumen).
- Pantallas nuevas en la web (todo por MCP).

## Plan de implementación

1. Plan, R-ids `DS1…`, CONTEXT_MAP y ADR (sin código) y commit; fijar la lista exacta de lo que la puerta puede y no puede decir.
2. Tests primero: la puerta sale solo en áreas descubribles no legibles y sobre el umbral; no sale en invisibles, en subáreas invisibles ni sin coincidencia; entidades, punteros y works no filtran.
3. Cálculo de puerta: recuperación restringida a áreas descubribles no legibles, reducida a «área + dueño» sin ningún dato de la claim, en el dominio de `knowledge`.
4. `Search` añade `doors` y `guidance`; `ListAreas` y vistas de áreas muestran la puerta.
5. `ReportGap` acepta áreas descubribles no legibles; test de que el contenido no vuelve.
6. `manage_areas` con `visibility` solo para dueño y admin, con la validación de herencia.
7. Descripciones, `help`, `hints`; SPEC, CONTEXT_MAP, `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- Tres niveles de visibilidad por área, que pone el dueño: invisible (ni existe para quien no tiene permiso), descubrible (se sabe que el área existe, quién es su dueño y que hay conocimiento sobre la pregunta, sin ver contenido; la respuesta enseña la puerta, no la respuesta, y ofrece dejar un gap dirigido al dueño o pedir acceso), abierto (se ve) (Ricardo, 2026-12-17).
- El nivel lo pone el dueño del área, nunca el que pregunta; en invisible no se confirma ni se niega nada (Ricardo, 2026-12-17).
- Herencia: una subárea puede ser más restrictiva que su madre, nunca menos; si la pregunta solo vive en la subárea invisible, la respuesta es idéntica a que no existiera nada aunque la madre sea descubrible (Ricardo, 2026-12-17).
- Entidades y punteros heredan el nivel de su área (Ricardo, 2026-12-17).
- Propuestas de planificación: el aviso es un campo aparte `doors` que no toca `results`, `answered` ni `outcome`; una puerta por área, solo sobre el umbral de relevancia; la puerta sale de claims, no de entidades, punteros ni works.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] En una red de simulación con `finanzas` invisible y `comercial` descubrible, un agente sin permiso pregunta por ambas: de `finanzas` no recibe nada ni ninguna diferencia respecto a que no existiera; de `comercial` recibe una puerta con área y dueño, sin contenido — tests.
- [ ] La puerta no contiene texto, extracto, ids, puntuación, recuentos ni tipos de claims, y sale una sola por área — test que inspecciona la respuesta completa.
- [ ] Una pregunta sin relación con lo de un área descubrible no genera puerta — test.
- [ ] Con `finanzas` descubrible y `nominas` invisible, una pregunta que solo vive en `nominas` responde idéntica a una red sin esa claim — test de igualdad de respuesta.
- [ ] Entidades, punteros y works de un área descubrible no aparecen en `entities`, `related` ni en ninguna otra salida del que no la lee — tests por tipo.
- [ ] `report_gap` a un área descubrible la asigna y el dueño la ve en su cola; la respuesta no revela contenido; a una invisible se rechaza como hoy — tests.
- [ ] Solo el dueño o el admin cambian `visibility` por `manage_areas`; el que pregunta no puede; una subárea no queda más abierta que su madre — tests.
- [ ] La puerta no cambia `answered`, `outcome` ni cuenta como gap — test.
- [ ] Las llamadas existentes de `search`, `report_gap` y `manage_areas` responden igual cuando no hay áreas descubribles — tests de contrato existentes.
- [ ] Todo en redes de simulación creadas por el test, nunca la de Laura; `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: `finanzas` invisible, `comercial` descubrible con una claim, un agente sin permisos que pregunta por las dos.
- Resultado esperado: de `comercial` solo la puerta con su dueño y la oferta de dejar un gap; de `finanzas`, la respuesta de quien no sabe de nada.

## Riesgos y límites

- Qué podría romperse: el aviso es una vía de filtración por diseño; el riesgo central es que revele más de lo previsto (forma de la respuesta, tiempos, textos) o que el umbral deje pasar preguntas delicadas. Cada puerta se comprueba contra la lista de lo prohibido.
- Qué no debe tocarse bajo ningún concepto: los resultados de `search` para quien sí ve el área, ADR-025 para invisible y abierto, eventos congelados, producción y secretos.
- Migraciones, cambios de esquema o de API pública: no esperadas (el nivel ya está guardado por SPRINT-028); `search` gana un campo opcional y `manage_areas` un parámetro.
- Talla L: si no cabe en dos rondas, parar tras el paso 4 (puerta en `search` y vistas de áreas, sin gap dirigido ni cambio de nivel por el dueño) y bloquear indicándolo.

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
- Inicio: 2026-12-18T11:13:43+01:00
- Rama: sprint/sprint-032-descubribles-puerta-en-search-y-gap-dirigido
- Worktree: ../tejente-SPRINT-032
- Agente ejecutor: subagente general (sesión ses_d775978e9ffemKoNMIfdOGjLOF); el modelo `sonnet` del frontmatter no existe en este OpenCode, así que heredó el modelo de la sesión
- CI: Elixir CI en verde — test 6m24s, architecture 1m44s (run 50285679940)
- Revisión: independiente con contexto limpio; 1 bloqueo (oráculo de existencia y de dueño en `manage_areas update` con `visibility`) corregido en la ronda 1 de 2 y verificado con sondas propias; veredicto final sin bloqueos
- PR: PR 54
- Merge (commit): 26726f3b04128e9fa53ded528513bb17020812ad
- Fin: 2026-12-18T12:35:08+01:00
- Notas / bloqueos: la PR la fusionó el job `automerge` de Elixir CI en cuanto `test` y `architecture` quedaron verdes, antes de que el orquestador pudiera mover el sprint a `done/` dentro de la PR; el movimiento y este registro van en un commit aparte en `dev` (`sprint: terminar SPRINT-032`). Riesgo residual para la batería de no fuga de SPRINT-034: el error de herencia (`visibility_above_parent`) nombra el área madre y su nivel, y solo lo alcanza el dueño de la subárea o un admin (que ya deduce la existencia del padre por `list_areas`).

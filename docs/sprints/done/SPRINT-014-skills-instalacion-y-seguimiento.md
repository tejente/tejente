---
id: SPRINT-014
title: "Biblioteca de skills 2/3: instalar, reportar, canales, avisos y retirar"
slug: skills-instalacion-y-seguimiento
status: done
priority: 44
created_at: 2026-12-17
depends_on: [SPRINT-013]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [knowledge, skills, handoffs, mcp]
---

# SPRINT-014 — Biblioteca de skills 2/3: instalar, reportar, canales, avisos y retirar

## Objetivo

El agente de una persona puede instalar la versión aprobada de una skill verificando su hash y declarar qué lleva instalado; la red sabe quién va atrasado, avisa y manda handoff al aprobar una versión nueva, y el dueño puede retirar una versión para que los agentes vuelvan a la anterior aprobada. Los niveles recomendada y obligatoria empiezan a tener seguimiento, sin bloquear nunca a ningún agente.

Segundo de tres sprints en cola del work `work_dbe24395-d0d0-49b0-a361-e9b211c5223c`.

## Contexto

Requiere el módulo `skills` de SPRINT-013 y el plan `tejente/docs/plans/2026-12-17-skill-library.md` (léelo entero primero; este sprint lo amplía).

- Reutilizar: handoffs (`handoff send` anclado, `agent` opcional, `requestId` determinista para no enviar dos veces), avisos (`Context.notify`), eventos, historial, `list_agents` y los nombres de agente de las claves en `accounts`.
- Un handoff es una petición a ponderar, no una orden: la actualización la decide la persona dueña del agente; Tejente nunca instala nada en silencio.
- Regla de CLAUDE.md: ninguna llamada externa dentro de una transacción con locks.
- Fuera del flujo: la skill de red `system` (`work_7ff6d460-a429-4069-a471-c0bfaf3d6669`).

## Alcance

### Dentro

- `skill install`: devuelve el paquete de la última versión `approved` del canal pedido, con su hash, solo si el actor ve el área; el agente verifica que el hash coincide. Una versión `pending`, `rejected` o retirada nunca se ofrece ni se instala.
- `skill report`: el agente declara qué skill y versión tiene instalada (y su canal), con marca opcional de prueba para versiones descargadas para revisión; la marca de prueba no cuenta como instalación oficial ni como atraso. Identidad del agente según el plan (actor más nombre del agente).
- Canales `stable` y `beta`: el dueño elige el canal al aprobar una versión; `stable` es para toda la empresa; `beta` solo para quien lo pide al instalar o al reportar.
- Al aprobar una versión nueva: evento a los agentes suscritos y handoff, anclado a la skill, a cada persona o agente que lleve una versión anterior (idempotente por `requestId`). Si un handoff no se puede enviar, la aprobación sigue y la respuesta dice cuál falló.
- `skill retire`: retira una versión (no borra historial); el catálogo vuelve a ofrecer la anterior aprobada; avisa a quien llevaba la retirada. Si no hay anterior aprobada, la skill queda sin versión ofrecible y se dice claro.
- Consecuencias de `level`: `optional` sin avisos; `recommended` avisa a quien no la tiene; `required` además marca a quien no la tiene o va atrasado y avisa al dueño del área. Respeta `audience`: solo cuentan los agentes a los que aplica. **Ninguna acción se bloquea por no tener una skill.**
- Historial de instalaciones, informes y retiradas.
- `skill list` / `get` enseñan cuántos agentes llevan cada versión a quien puede aprobar en el área.

### Fuera

- `archive`, `reactivate`, panel web de atrasados, fechas límite por versión y compatibilidad declarada (SPRINT-015).
- Instalación automática sin intervención de la persona, firma criptográfica, skills entre redes, acceso de terceros a versiones pendientes.
- Bloquear agentes por skills obligatorias.
- La skill de red `system`.

## Plan de implementación

1. Ampliar el plan con identidad del agente, canales, regla de «atrasado» y de a quién aplica `audience`; tests de dominio primero (qué versión corresponde a cada agente, quién va atrasado).
2. Migración expand: instalaciones/informes por agente, canal de cada versión, estado `retired`; adaptadores Ecto y en memoria.
3. `Install` y `Report` con verificación de hash y marca de prueba.
4. Canales y aprobación con canal; evento y handoff a quien lleve una versión antigua, idempotentes.
5. `Retire` y vuelta a la anterior aprobada.
6. Seguimiento por `level` y `audience` con avisos al dueño; test explícito de que nada se bloquea.
7. Acciones nuevas de la tool `skill`, `help`/`hints`, SPEC, CONTEXT_MAP, `migrations.lock`, `scripts/verify.sh`.

## Decisiones ya tomadas

- El dueño del área decide canal, nivel y público al aprobar; quien publica no.
- «Obligatoria» significa señalada y seguida (panel y avisos), nunca impuesta ni bloqueante.
- Una versión sin aprobar nunca se ofrece para instalar.
- No se instala en silencio una versión con código nuevo: la actualización la decide la persona dueña del agente, tras el handoff.
- Permisos de la tool `skill`: `knowledge.skill.read` para `list`, `get` e `install`; `knowledge.skill.write` para `publish`, `report`, `retire`, `archive` y `reactivate`. `report` va bajo `skill.write`, sin permiso propio (decisión de Ricardo, 2026-12-17).
- Una versión de prueba (descargada para revisión) no cuenta como instalada.
- Una versión retirada deja de ofrecerse sin borrar historial; los agentes vuelven a la anterior aprobada.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `install` entrega el paquete aprobado con el hash de custody y falla con un error claro para versiones `pending`, `rejected` o retiradas — test.
- [ ] Un agente que reporta la versión recibida con el hash correcto aparece en el seguimiento con esa versión; un reporte marcado de prueba no cuenta como instalado ni como atrasado — test.
- [ ] Aprobar la v2 envía un handoff anclado a la skill a cada agente que lleve la v1 y ninguno a quien ya lleva la v2; repetir la aprobación no envía otro (`requestId`) — test.
- [ ] Un handoff que no se puede enviar no revierte la aprobación y la respuesta indica cuál falló — test.
- [ ] El canal `beta` solo se ofrece a quien lo pide; `stable` a todos los que ven el área — test.
- [ ] Retirar la v2 hace que el catálogo ofrezca de nuevo la v1 y avisa a quien llevaba la v2; el historial conserva ambas — test.
- [ ] Retirar la única versión aprobada deja la skill sin versión ofrecible y lo dice — test.
- [ ] `recommended` avisa a quien no la tiene y `required` además avisa al dueño del área; `optional` no avisa; solo cuentan los agentes de `audience` — test.
- [ ] Ninguna llamada de ninguna tool ni de la web falla ni se limita por no tener una skill obligatoria — test.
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

Comprobación manual de Ricardo tras el merge (no la hace el ejecutor): en una red de simulación, nunca la de Laura, instalar la v1 en un agente, aprobar la v2 y comprobar que llega el handoff.

## Riesgos y límites

- Mucho acoplamiento con handoffs y avisos: no cambiar su comportamiento actual, solo usarlos.
- Un aviso mal acotado puede inundar al dueño: agrupar por skill y por versión, no un aviso por agente y por pasada.
- Identidad del agente: si el plan descubre que dos agentes de una misma persona no se distinguen, bloquear y preguntar en lugar de inventar.
- No tocar la red de Laura, producción, secretos ni despliegue; ninguna llamada real a servicios externos.
- Migración nueva (tablas y columnas nuevas, solo expansión): se revierte en un release posterior.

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
- Inicio: 2026-12-17T15:34:59+01:00
- Rama: sprint/sprint-014-skills-instalacion-y-seguimiento
- PR: PR 36
- Fin: 2026-12-17T16:01:30+01:00

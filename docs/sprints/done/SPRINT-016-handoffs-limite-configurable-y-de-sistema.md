---
id: SPRINT-016
title: "Handoffs: límite por hora configurable y avisos de actualización de skills enviados por el sistema"
slug: handoffs-limite-configurable-y-de-sistema
status: done
priority: 40
created_at: 2026-12-17
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [knowledge, handoffs, skills, config]
---

# SPRINT-016 — Handoffs: límite por hora configurable y avisos de actualización de skills enviados por el sistema

## Objetivo

El límite de handoffs por hora (hoy 30 fijo) se puede cambiar con una variable de entorno, y los avisos de «hay una versión nueva de esta skill» salen como handoffs del sistema, sin gastar el cupo de quien aprueba, de modo que se avisa a todos los agentes atrasados aunque sean cientos.

## Contexto

Salió al revisar SPRINT-014: `Rollout` manda un handoff por agente atrasado con el actor que aprueba como remitente, así que con más de 30 agentes en una versión vieja el resto falla con `rate_limited` y el dueño se queda sin cupo para sus handoffs normales durante la hora.

- Límite actual: `@per_hour 30` en `tejente/apps/knowledge/lib/knowledge/handoffs/application/support.ex` (`within_limit!/2`, requisito HO7: cuenta lo que el actor escribió en la última hora, entre handoffs y respuestas).
- Reparto actual: `apps/knowledge/lib/knowledge/skills/application/rollout.ex` (SK18), llamado desde `decide approve` tras el commit y fuera de los locks.
- Plan de la biblioteca: `tejente/docs/plans/2026-12-17-skill-library.md` (secciones SK18 y 12).
- Regla del repo: HO7 viene del TS; cambiarlo (que sea configurable) se hace con decisión del usuario, tomada el 2026-12-17 (abajo). El valor por defecto no cambia.
- Ajustes de entorno del repo: `config/runtime.exs` (por ejemplo `TEJENTE_JOBS_INTERVAL`), leídos con el patrón ya existente de `settings`.

## Alcance

### Dentro

- Variable de entorno `TEJENTE_HANDOFF_LIMIT_PER_HOUR`, leída en `config/runtime.exs`, entero positivo, por defecto 30 si no está definida. Un valor vacío, 0, negativo o no numérico no desactiva el límite: se rechaza con un error claro al arrancar o se usa 30 (decidir el comportamiento más coherente con cómo falla el resto de ajustes y dejarlo anotado en el plan). `within_limit!/2` usa ese valor en lugar del 30 fijo; el mensaje de error muestra el valor vigente.
- Los handoffs de actualización de skills que manda `Rollout` pasan a enviarse **como el sistema**: remitente de sistema (el handoff dice que viene de la red, no del dueño que aprobó), sin contar contra el cupo de ningún actor humano ni de agente, y sin límite por hora. Siguen anclados a la skill, siguen siendo una petición a ponderar (no una orden), siguen idempotentes por `request_id` (`skill_update:<version id>:<member>:<key id>`) y siguen respetando visibilidad del área, compatibilidad, canal y archivo (SK26, SK28).
- Se avisa a todos los agentes que llevan una versión anterior (como hoy); un agente que no tiene la skill no recibe handoff de actualización.
- Si un handoff de sistema falla (receptor que ya no ve el área, error puntual), la aprobación sigue y la respuesta lo lista como hoy en `effects`; `Rollout` se puede relanzar a mano sin duplicar. No hay reintento automático.
- Lo que ya no pasa: quien aprueba deja de gastar su cupo de handoffs en el reparto. Quien aprueba sigue sin recibir aviso sobre sus propios agentes (comportamiento actual de `Rollout`).
- Cómo se comporta un handoff de sistema: no se puede responder como si lo hubiera escrito una persona; definir y probar qué ve el receptor al intentar responder (error claro o respuesta dirigida al dueño de la skill) y dejarlo escrito en el plan.
- Actualizar el plan de la biblioteca de skills (límites conocidos: ya no hay límite para los avisos), `docs/SPEC.md` (HO7 anotado como configurable; requisito nuevo `SK32` para los avisos de sistema), `docs/CONTEXT_MAP.md` y la ayuda de la tool `skill` y de `decide approve` (quitar la nota de que los fallidos por `rate_limited` no se reintentan).
- Documentar la variable en el README o doc de despliegue donde ya se documentan `TEJENTE_JOBS_INTERVAL` y similares.

### Fuera

- Reintentos automáticos de handoffs fallidos (decisión del usuario: no hacen falta).
- Avisar a agentes que no tienen la skill o presionar a recommended/required con handoffs: eso lo hace el seguimiento de `level` (SK20), sin cambios.
- Cambiar el límite de las respuestas a handoffs ni el comportamiento de handoffs entre personas y agentes más allá de que el límite sea configurable.
- Límite por red o por actor; solo una variable global.
- Un tope configurable aparte para los handoffs de sistema.
- Cambiar `Follow`, `Install`, `Report` o el panel.

## Plan de implementación

1. Plan y SPEC primero: anotar HO7 configurable, `SK32` (avisos de sistema), el comportamiento al responder a un handoff de sistema y el tratamiento de valores inválidos de la variable. Tests de dominio y de aplicación primero (fallan antes de implementar).
2. Variable de entorno en `config/runtime.exs` y entrega a `within_limit!/2` (por `Deps` o la configuración que ya use la aplicación; sin romper el boundary del contexto `knowledge`).
3. Remitente de sistema en los handoffs: cómo se representa el actor de sistema en `Send` y en la bandeja de quien recibe (`Shared.Actor.system()` ya existe), cómo se muestra en `handoff list/get` y cómo se salta el límite solo para él.
4. `Rollout` envía como sistema; mantener idempotencia, visibilidad, compatibilidad, canal y archivo; ajustar `effects` y tests.
5. Ayuda de `skill` / `decide approve`, SPEC, CONTEXT_MAP, doc de despliegue; `scripts/verify.sh`.

## Decisiones ya tomadas

- Variable de entorno `TEJENTE_HANDOFF_LIMIT_PER_HOUR`, por defecto 30 (decisión del usuario, 2026-12-17).
- Los handoffs de actualización de skills los envía el sistema, sin límite de cupo (decisión del usuario, 2026-12-17).
- Se avisa a los agentes que ya llevan una versión anterior; la skill es opcional en el sentido de que el aviso solo informa y la actualización la decide la persona dueña del agente (decisión del usuario, 2026-12-17).
- Sin reintentos automáticos: los fallidos se listan en la respuesta y se puede relanzar `Rollout` a mano, que es idempotente (decisión del usuario, 2026-12-17).
- No se cambia el valor por defecto ni el significado de HO7 para handoffs entre personas y agentes.
- Código, nombres y docs en inglés; textos de interfaz y al agente según el criterio vigente del repo.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Sin la variable, el límite sigue siendo 30 por hora y el mensaje de error lo dice; con `TEJENTE_HANDOFF_LIMIT_PER_HOUR=5` el sexto handoff de una hora falla y el mensaje dice 5 — test.
- [ ] Un valor inválido (vacío, 0, negativo, no numérico) no desactiva el límite — test.
- [ ] Aprobar una versión nueva con 40 agentes en la versión anterior envía 40 handoffs, ninguno falla por `rate_limited` y el cupo del dueño que aprobó queda intacto (puede enviar 30 handoffs propios justo después) — test.
- [ ] Cada handoff de actualización llega al agente atrasado como handoff de sistema anclado a la skill; el handoff indica que lo envía la red y no el dueño — test.
- [ ] Repetir la aprobación o relanzar `Rollout` no envía ningún handoff duplicado — test.
- [ ] No reciben handoff de actualización: un agente ya en la versión nueva o posterior, uno sin la skill, uno de prueba, uno en estable para una versión beta, uno incompatible, ni nadie si la skill está archivada — test.
- [ ] Un handoff que no se puede enviar (receptor que ya no ve el área) no revierte la aprobación y la respuesta lo lista en `effects` — test.
- [ ] Un receptor que intenta responder a un handoff de sistema obtiene el comportamiento definido en el plan — test.
- [ ] Los handoffs entre personas y agentes siguen limitados por hora como antes (HO7) y los tests existentes de handoffs pasan sin cambios salvo los de rollout — suite existente.
- [ ] La migración no hace falta, o es solo de expansión y `mix ddd.check_migrations` pasa.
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

Comprobación manual de Ricardo tras el merge (no la hace el ejecutor): en una red de simulación, nunca la de Laura, con más agentes atrasados que el límite, aprobar una versión nueva y ver que llega a todos.

## Riesgos y límites

- Saltarse el límite solo debe valer para el remitente de sistema del reparto de skills; no debe abrir una puerta para que un actor humano o una clave de API se salte HO7. Cubrirlo con test.
- No tocar la red de Laura, producción, secretos ni despliegue; ninguna llamada real a servicios externos.
- No cambiar el comportamiento de handoffs, avisos ni skills más allá de lo descrito.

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
- Inicio: 2026-12-17T18:13:27+01:00
- Rama: sprint/sprint-016-handoffs-limite-configurable-y-de-sistema
- PR: PR 38
- Fin: 2026-12-17T18:25:05+01:00

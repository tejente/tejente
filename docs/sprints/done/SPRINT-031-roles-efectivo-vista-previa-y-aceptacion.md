---
id: SPRINT-031
title: "Roles 4/4: permisos efectivos explicables, vista previa de cambios y aceptación"
slug: roles-efectivo-vista-previa-y-aceptacion
status: done
priority: 24
created_at: 2026-12-17
depends_on: [SPRINT-029, SPRINT-030]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [roles, permissions, mcp, acceptance]
---

# SPRINT-031 — Roles 4/4: permisos efectivos explicables, vista previa de cambios y aceptación

## Objetivo

El admin pregunta por MCP qué ve y qué puede hacer una persona o un agente en cada área y por qué, y ve antes de aplicar un cambio de rol quién gana y quién pierde acceso; el work completo queda aceptado de punta a punta.

## Contexto

Cuarto y último sprint del work `work_55df40b2-eca7-4a6a-bf35-919d4284127b`. Reutiliza la función única de nivel efectivo de SPRINT-029 y el historial de asignaciones de SPRINT-030.

- Lo invisible no existe: la explicación nunca debe filtrar la existencia de un área a quien no puede verla; solo el admin de la red (o la propia persona o agente sobre sí mismo) puede pedirla.
- El work «Huecos MCP» (`work_121f3fd9-5dfd-44ab-ab3d-31739c435233`) lista «ver permisos efectivos» como parte del arranque por MCP; este sprint lo cubre.
- Leer `tejente/CLAUDE.md`, los ADR y el plan de SPRINT-028.

## Alcance

### Dentro

- Acciones nuevas de la tool `role`:
  - `effective`: para una persona o un agente (por id), devuelve por área el nivel efectivo (`none`, `read`, `propose`, `write`, `decide`, `owner`), la visibilidad y una explicación («no ve finanzas porque ningún rol suyo la incluye y es invisible»; «escribe en comercial por el rol `miembro`, que vence el 2027-03-10»; «su clave limita a lectura»). Cubre las tres capas (persona, clave, intersección), los vencimientos y la herencia. `area` opcional para una sola; `limit` ≤ 20, `nextCursor`, `total`.
  - `preview`: recibe un cambio (actualizar la matriz de un rol, conceder o revocar un rol, archivar) sin aplicarlo y devuelve quién gana y quién pierde acceso, por persona y área, con los niveles antes y después y los candados que saltarían.
- Quién puede preguntar: el admin cualquier sujeto; una persona o un agente solo lo suyo (un agente, lo de su clave y su persona). Cualquier otro sujeto o un área que quien pregunta no vea es `not_found`.
- `preview` y `effective` comparten la función de cálculo de SPRINT-029 y no tienen un camino aparte; un test comprueba que `effective` tras aplicar el cambio coincide con lo que `preview` prometió.
- Sin escritura: ninguna de las dos acciones cambia estado ni genera eventos de dominio; se registran como lecturas de administración en la auditoría.
- Descripciones, `help` y `hints` (inglés) y errores de entrada que dicen el campo y la vía correcta; sección de la tool `role` completa en la ayuda con los casos de uso de arranque («¿por qué no ve X?», «¿qué pasa si quito este rol?»).
- Aceptación del work completo en una red de simulación (escenario descrito en los criterios) y actualización del work y de la claim resultante según la regla general de la red.
- SPEC, CONTEXT_MAP y estado del plan `docs/plans/2026-12-17-roles-permissions.md` en «hecho».

### Fuera

- Editar roles o asignaciones desde la web (la web es panel de lectura).
- El aviso de área descubrible y la petición de acceso (work `work_84380c3e…`).
- Pantalla de permisos efectivos en la web.
- Simular cambios sobre áreas o actores aún no existentes.

## Plan de implementación

1. Tests de dominio primero: explicación por capa, por vencimiento, por herencia y por intersección; antes y después del cambio.
2. Casos de uso `Effective` y `Preview` sobre la función única de SPRINT-029, con autorización en el borde y visibilidad respetada.
3. Acciones `effective` y `preview` en la tool `role`: esquemas, `help`, `hints`.
4. Escenario de aceptación completo en una red de simulación.
5. Actualizar el work y dejar la claim resultante; SPEC, CONTEXT_MAP, estado del plan; `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- Permisos efectivos explicables: acción `effective` para persona o agente, qué ve y qué puede hacer en cada área y por qué; vista previa antes de aplicar un cambio de rol: quién gana y quién pierde acceso (Ricardo, 2026-12-17).
- Todo por MCP, sin depender de la web (Ricardo, 2026-12-17).
- Propuestas de planificación: `effective` y `preview` son acciones de la tool `role` (leen el modelo de roles); una persona o un agente consulta lo suyo; no hay doble camino de cálculo.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `effective` de una persona sin acceso a un área invisible no la nombra y explica «ningún rol suyo la incluye» solo al admin; a otra persona o agente le da `not_found` — tests.
- [ ] `effective` explica cada nivel con el rol que lo da, la fecha de fin si la hay, la herencia aplicada y el límite de la clave del agente — tests.
- [ ] `preview` de quitar una celda a un rol lista a cada persona que pierde acceso con nivel antes y después, y a quien gana en un cambio que concede — tests.
- [ ] `preview` de quitar el rol admin al único admin informa del candado sin aplicar nada — test.
- [ ] Aplicar un cambio y volver a pedir `effective` coincide con lo que `preview` prometió — test.
- [ ] Ninguna de las dos acciones cambia estado ni emite eventos de dominio — test.
- [ ] Aceptación en una red de simulación: crear un rol propio desde plantilla con matriz por área; asignarlo con caducidad y comprobar que al vencer deja de aplicar; un agente con clave admin de una persona sin admin no puede más que su persona; una subárea más restrictiva que la madre y nunca más abierta; `effective` explica por qué alguien no ve un área invisible; la vista previa de un cambio de rol muestra quién gana y quién pierde; imposible dejar la red sin admin ni quitarse el propio admin siendo el único; conceder admin queda en historial — test de integración con los ocho pasos.
- [ ] Todo en redes de simulación creadas por el test, nunca la de Laura; el work queda actualizado con su claim; `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: pedir `effective` de un agente con clave admin de una persona lectora, previsualizar quitarle una celda a su rol y aplicarlo.
- Resultado esperado: `effective` dice por qué no puede más que su persona; `preview` lista exactamente lo que cambia.

## Riesgos y límites

- Qué podría romperse: filtrar la existencia de un área invisible por la explicación o por la vista previa (el riesgo central); que `preview` y la realidad diverjan si hay un segundo camino de cálculo.
- Qué no debe tocarse bajo ningún concepto: el cálculo de acceso (solo se consulta), eventos congelados, producción y secretos.
- Migraciones, cambios de esquema o de API pública: no esperadas; dos acciones nuevas en la tool `role`.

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
- Inicio: 2026-12-18T08:52:15+01:00
- Rama: sprint/sprint-031-roles-efectivo-vista-previa-y-aceptacion
- PR: PR 53
- Merge (commit): dcb068178fc13197b2a97ec92e9e12c28e98351d
- Fin: 2026-12-18T09:23:39+01:00

---
id: SPRINT-036
title: "Pending 2/3: bandeja preparada por agente, mantenida por eventos"
slug: pending-bandeja-preparada
status: done
priority: 19
created_at: 2026-12-17
depends_on: [SPRINT-035]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [pending, otp, outbox, performance]
---

# SPRINT-036 — Pending 2/3: bandeja preparada por agente, mantenida por eventos

## Objetivo

`pending` lee una bandeja ya preparada para cada agente, que se actualiza sola por eventos (llega un handoff y entra, se decide una propuesta y sale), de modo que llamarla en cada conexión es barato aunque la red sea grande, y la bandeja se puede reconstruir entera desde las tablas en cualquier momento.

## Contexto

Segundo de tres sprints del work `work_f3e1d1ba-9cfc-4cfa-bf2f-96b7d48aab48`. Parte de SPRINT-035: la tool `pending`, el modelo de ítem y el comportamiento `PendingSource` (cada fuente declara los eventos que la afectan).

- Decisión de Ricardo (2026-12-17, en el work): «`pending` se llamará en cada conexión, así que no recorre cinco tablas cada vez. La lista de pendientes de cada agente se mantiene preparada y se actualiza por eventos (outbox existente)… Un proceso por red en OTP mantiene las bandejas; `pending` solo lee la bandeja. La bandeja es por agente (API key), no por usuario; la persona en el panel ve la suma de sus agentes. Consistencia: la bandeja es una copia reconstruible entera desde las tablas; las acciones que cierran (`decide`, ack) comprueban contra la fuente, no contra la bandeja, así un elemento ya cerrado solo puede sobrar un instante y el error es inofensivo.»
- Infraestructura existente: `apps/event_bus` (outbox transaccional, `EventBus.Consumer` un proceso por suscriptor con entrega al menos una vez, `Reaper`, telemetría de retraso BUS3) y el planificador de `Knowledge.Infrastructure.Scheduler` con su `Ticker`. Se sigue ese patrón; no se añade RabbitMQ, Kafka ni Oban.
- Los eventos de dominio llevan solo ids y su payload está congelado (`test/fixtures/events/`): la bandeja no puede necesitar más que ids; el texto del ítem se lee de la fuente al servirlo o al reconstruir, no del evento.
- Los permisos pueden cambiar sin evento del objeto (un rol revocado o vencido, SPRINT-030; una concesión caducada, SPRINT-033): por eso la visibilidad se comprueba al leer, no solo al preparar.
- Leer `tejente/CLAUDE.md`, el plan y ADR de SPRINT-035 y `docs/DECISIONS.md` sobre el outbox.

## Alcance

### Dentro

- Tabla `knowledge.pending_items` (`network_id` primero, RLS, migración expand y `migrations.lock`): una fila por (clave, fuente, objeto) con `type`, `object_id`, `area`, `since`, `urgency`, `expires_at` y la marca de la fuente; solo ids y metadatos, sin texto de contenido.
- Mantenimiento por eventos: un consumidor del outbox (suscriptor del bus) aplica los eventos que cada fuente declara (llega un handoff y entra, se acusa y sale, se propone o decide una propuesta, se abre o cierra un gap, se asigna o cierra un work, se comparte o descarga un documento, una claim cambia su caducidad) con el mismo patrón de entrega al menos una vez e idempotencia por (evento, objeto). Un proceso por red lleva las bandejas y no bloquea la escritura que genera el evento.
- Bandeja por clave de agente (API key); la persona del panel verá la suma en SPRINT-037. Los ítems que dependen de la persona (decisiones y gaps de sus áreas) se preparan para cada clave que actúa por ella, respetando que un agente nunca decide como dueño salvo delegación.
- `pending` lee la bandeja: sin consultar las tablas de origen salvo para servir el `summary` de la página devuelta (una lectura acotada por `limit`), y vuelve a comprobar al servir que cada ítem sigue existiendo y que quien llama lo sigue viendo; el que ya no se ve se descarta y los totales se calculan sobre lo que sí se sirve.
- Reconstrucción entera desde las tablas: una función idempotente `Rebuild` por clave y por red (la misma lógica de las fuentes de SPRINT-035), usada al crear la bandeja de una clave nueva, al detectar que falta o está marcada obsoleta y por una acción de administración; una bandeja ausente cae a la lectura directa de SPRINT-035 en vez de fallar.
- Verificación periódica: una pasada del planificador compara la bandeja de cada clave con lo que daría reconstruirla; si hay diferencia, la repara y emite telemetría (`[:knowledge, :pending, :drift]`); no hay diferencia esperada salvo carreras de un instante.
- Las acciones que cierran (`decide`, acuse de handoff, cerrar un work) siguen comprobando contra la fuente; un test demuestra que un ítem ya cerrado que aún está en la bandeja produce el error inofensivo habitual y nunca una acción indebida.
- Telemetría y observabilidad: tamaño de bandeja, retraso del consumidor (BUS3) y reconstrucciones, visibles donde ya se ven los del bus.
- Eventos de la bandeja no se publican (es una vista derivada); ningún evento nuevo de dominio.
- El resumen (`summary: true`) se sirve solo con los contadores de la bandeja, sin tocar las tablas de origen; la bandeja no tiene tope ni recorta: guarda todo lo pendiente de la clave aunque sean miles, y los totales son exactos.
- Descripciones de `pending` y su `help` sin cambios de contrato respecto a SPRINT-035 (la respuesta es la misma, ahora más barata).

### Fuera

- Fuentes nuevas (skills atrasadas, punteros, peticiones de acceso), suma por persona, panel «Hoy» y aceptación completa (SPRINT-037).
- Notificar o despertar a un agente cuando algo entra en su bandeja (`listen`, eventos MCP).
- Cambiar el outbox, el planificador o el formato de eventos.
- Bandejas por usuario o por rol.

## Plan de implementación

1. Tests de dominio y de integración primero: entrada y salida por cada evento declarado, idempotencia ante entrega repetida, reconstrucción igual a lo mantenido por eventos, ítem que pierde visibilidad.
2. Migración expand y `mix ddd.check_migrations --lock`.
3. Puerto `PendingStore` con adaptadores Ecto y en memoria.
4. Consumidor del outbox y proceso por red; arranque y rearranque sin pérdida (reconstruye lo que falte).
5. `Rebuild` y verificación periódica con telemetría; acción de administración para reconstruir.
6. `Pending` pasa a leer la bandeja con la re-comprobación al servir y el respaldo a la lectura directa.
7. Medir: un caso de red grande (varios miles de ítems entre claves) muestra que la lectura no recorre las tablas de origen.
8. SPEC, CONTEXT_MAP, ADR (lo decidido sobre proceso por red y consistencia), `scripts/verify.sh` y `scripts/check_parity.exs`.

## Decisiones ya tomadas

- Bandeja preparada por agente (API key), mantenida por eventos del outbox existente por un proceso por red en OTP; `pending` solo lee la bandeja (Ricardo, 2026-12-17).
- La bandeja es una copia reconstruible entera desde las tablas; las acciones que cierran comprueban contra la fuente, no contra la bandeja; un ítem ya cerrado solo puede sobrar un instante y el error es inofensivo (Ricardo, 2026-12-17).
- Sin RabbitMQ, Kafka ni Oban: el bus es el outbox transaccional sobre Postgres con consumidores OTP (decisión de arquitectura del repo).
- Propuestas de planificación: la visibilidad se vuelve a comprobar al leer (los permisos pueden cambiar sin evento del objeto); la bandeja guarda solo ids y metadatos; si falta, `pending` cae a la lectura directa; la verificación periódica repara y avisa por telemetría.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Con la bandeja activa, llega un handoff y aparece en `pending`; se acusa y desaparece; se propone en un área que el agente posee y entra; se decide y sale; se asigna un work y aparece — tests de integración por evento.
- [ ] Entregar dos veces el mismo evento no duplica ítems — test de idempotencia.
- [ ] Reconstruir la bandeja de una clave da exactamente lo mismo que mantenerla por eventos tras una secuencia mixta de operaciones — test de equivalencia.
- [ ] Borrar la bandeja de una clave y llamar a `pending` responde bien (lectura directa) y la bandeja se rehace — test.
- [ ] Un rol revocado o una concesión caducada (sin evento del objeto) hace que `pending` ya no sirva los ítems del área afectada — test con reloj controlado.
- [ ] Un ítem ya cerrado que aún está en la bandeja produce el error inofensivo al decidir o acusar y nunca ejecuta una acción indebida — test.
- [ ] Una diferencia introducida a mano entre bandeja y tablas la repara la pasada periódica y emite telemetría — test.
- [ ] `pending summary` con varios miles de ítems se sirve sin consultar las tablas de origen y sus totales coinciden con los de reconstruir la bandeja — test.
- [ ] En un caso con varios miles de ítems entre claves, `pending` no consulta las tablas de origen salvo la lectura acotada de la página — test que cuenta consultas.
- [ ] Ningún evento nuevo de dominio ni cambio en payloads congelados; la respuesta de `pending` es la de SPRINT-035; la migración es solo expansión y `mix ddd.check_migrations` pasa — tests.
- [ ] Todo en redes de simulación creadas por el test, nunca la de Laura; `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar por MCP en una red de pruebas: dejar pendientes variados, llamar a `pending`, resolver algunos, reiniciar el proceso de bandejas y volver a llamar.
- Resultado esperado: la bandeja refleja los cambios sin retraso apreciable y, tras reiniciar, vuelve a ser la misma.

## Riesgos y límites

- Qué podría romperse: divergencia entre bandeja y fuente (por eso reconstrucción, verificación y comprobación al servir); carreras entre el evento y la acción que cierra; un ítem visible en bandeja para quien ya no ve el área.
- Qué no debe tocarse bajo ningún concepto: el outbox y el formato de los eventos, `decide` y `handoff` más que lo estrictamente necesario para emitir lo que ya emiten, producción y secretos.
- Migraciones, cambios de esquema o de API pública: sí, una tabla nueva; se revierte quitándola en una release posterior (`pending` vuelve a la lectura directa).
- Talla L: si no cabe en dos rondas, parar tras el paso 5 (bandeja, consumidor y reconstrucción, sin verificación periódica ni medición) y bloquear indicándolo.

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
- Inicio: 2026-12-18T18:52:37+01:00
- Rama: sprint/sprint-036-pending-bandeja-preparada
- PR: PR 61
- Fin: 2026-12-18T19:45:35+01:00

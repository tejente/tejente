---
id: SPRINT-056
title: PgBouncer (transaction) delante de Postgres en Coolify
slug: pgbouncer-coolify
status: blocked
priority: 94
created_at: 2026-12-19
depends_on: [SPRINT-053]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [infra, ops]
---

# SPRINT-056 — PgBouncer (transaction) delante de Postgres en Coolify

## Objetivo

PgBouncer en modo `transaction` es el dueño de las conexiones a Postgres del piloto: la app le apunta su `DATABASE_URL` y `max_client_conn` queda derivado del presupuesto del release.

## Contexto

El Postgres de Coolify no fija `max_connections` (100 por defecto) y el release abre 30 por proceso más los picos del deploy. Con SPRINT-050/051/052 la app ya puede vivir detrás de `transaction` pooling. Plan: `tejente/docs/plans/2026-12-19-connection-budget.md` (Fase D).

**Aviso al orquestador:** este sprint toca infraestructura desplegada (Coolify). Si el agente ejecutor no tiene credenciales/permisos de Coolify (o el usuario no lo aprueba), **se bloques con la razón concreta**: lo hace Ricardo con la checklist.

## Alcance

### Dentro

- Servicio PgBouncer (`bitnami/pgbouncer` o `edoburu/pgbouncer`) en la red interna de Coolify, delante del Postgres `tejente-db`.
- `pool_mode = transaction`, `default_pool_size` y `max_client_conn` = `TEJENTE_POOL_BUDGET × (1 + solape + margen)`.
- `DATABASE_URL` de la app apunta a PgBouncer (`pgbouncer:6432`).
- `DATABASE_DIRECT_URL` de la app apunta al Postgres directo (código de SPRINT-053).
- Comprobación: `SHOW max_connections` y `pg_stat_activity` en el pico de un deploy dentro de lo previsto.
- Rollback documentado: `DATABASE_URL` de vuelta al Postgres directo.

### Fuera

- Cambios de código de la app (SPRINT-053).
- Cambiar de servidor Postgres o de plan de Coolify.

## Plan de implementación

0. Comprobar que el release con SPRINT-053 está desplegado.
1. Crear el servicio PgBouncer en la misma red interna; probar desde un contenedor de la app.
2. Cambiar `DATABASE_URL` y redesplegar; esperar healthcheck.
3. Medir `pg_stat_activity` durante un rolling update (nuevo + viejo + migrate).
4. Registrar la checklist y el rollback en `../docs/manual-deploy-image.md`.

## Decisiones ya tomadas

- `pool_mode = transaction` (Ricardo, 2026-12-19), con SPRINT-051/052 ya hechos.
- Operación manual/apóyada por script; no se suben secretos a git.
- `LISTEN` y las migraciones van directas a Postgres por `DATABASE_DIRECT_URL` (Ricardo, 2026-12-19).
- Tras el renombrado se publica una instancia nueva desde cero (Ricardo, 2026-12-19): este sprint se aplica a esa instancia y sus nombres Tejente, no a la actual.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Detrás de PgBouncer en `transaction`, un evento publicado llega a sus suscriptores por `LISTEN/NOTIFY` — evidencia.
- [ ] La app pasa el healthcheck con `DATABASE_URL` apuntando a PgBouncer — log/evidencia en la PR o en el bloqueo.
- [ ] `pg_stat_activity` en un deploy completo (migrate + réplica nueva + vieja) ≤ `max_connections` con margen — salida pegada.
- [ ] Rollback documentado en `../docs/manual-deploy-image.md` (pasos y variable a revertir).
- [ ] No se ha tocado ningún secreto ni archivado en git.

## Verificación

```bash
# en Coolify, tras el deploy (no se puede ejecutar desde el repo)
cd tejente && scripts/verify.sh   # la app local sigue en verde
```

- Comprobación manual en Postgres: `SELECT count(*) FROM pg_stat_activity WHERE datname = 'tejente'` durante el pico; `SHOW max_connections`.

## Riesgos y límites

- 🔴 Alto: infraestructura desplegada. Requiere aprobación explícita de Ricardo antes del cambio de `DATABASE_URL`.
- `prepared_statements` y locks de sesión ya resueltos en SPRINT-051/052; si alguno no se hubiese completado, PgBouncer `transaction` no se activa.
- Rollback: revertir `DATABASE_URL` al Postgres directo (segundos, sin migración).
- La PR de documentación se fusiona sola con el CI en verde (Ricardo, 2026-12-19). Eso no autoriza tocar Coolify: cambiar `DATABASE_URL` sigue requiriendo su aprobación explícita.

## Notas de SPRINT-050 y SPRINT-051 (2026-12-19)

- `rel/overlays/bin/migrate` usa un advisory lock de sesión (`Tejente.EventBus.Release`): debe ir directo a Postgres o por un pool `session`, nunca por `transaction` (Ricardo, 2026-12-19).
- Cada tick en curso retiene una conexión del servidor mientras sus tareas piden más (hasta 13 de `knowledge` y 1 de `networks`): dimensionar `default_pool_size` con ese margen.
- Dejar `idle_transaction_timeout` de PgBouncer desactivado.
- Fuera del presupuesto quedan 5 conexiones `LISTEN` por proceso.
- `LISTEN` no funciona por un pool `transaction` (revisión de SPRINT-052): resuelto en el alcance con `DATABASE_DIRECT_URL`.

## Notas de SPRINT-053 (2026-12-19)

- El token de Coolify que usa `coolify_env.sh` necesita `read:sensitive` también para las variables de la app; la forma real de la respuesta solo se probó con un stub: confirmarla en el primer uso.
- El script trata cualquier otro host o puerto en `DATABASE_URL` como PgBouncer: si se cambia de Postgres, actualizar `DATABASE_URL` a mano.
- Si se activan previews en Coolify, comprobar que no reciben `DATABASE_DIRECT_URL` de producción.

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
- Blocked 2026-12-19T08:30:46+01:00: espera a que SPRINT-053 esté desplegado y a la aprobación de Ricardo para cambiar DATABASE_URL en Coolify

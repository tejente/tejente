---
id: SPRINT-044
title: "Renombrado a Tejente 2/2: aplicar al repo y comprobar release y actualización"
slug: rename-tejente-aplicar
status: done
priority: 89
created_at: 2026-12-18
depends_on: [SPRINT-043, SPRINT-057, SPRINT-058, SPRINT-059]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [rename, tejente]
---

# SPRINT-044 — Renombrado a Tejente 2/2: aplicar al repo y comprobar release y actualización

## Objetivo

El repo queda renombrado a Tejente en un solo cambio, sin restos de los nombres antiguos, con la imagen construida y arrancando sobre una base vacía.

## Contexto

- Work `work_be653296-fbe8-40bf-bf57-8c7e7c56cfc5`. Usa el script de SPRINT-043.
- La PR toca casi todos los ficheros: se revisa comprobando que es el resultado exacto del script, no línea a línea.

## Alcance

### Dentro

- Aplicar el script sobre `dev` y commitear el resultado.
- Construir la imagen Docker, arrancar el release sobre una base vacía y migrarla desde cero.
- Probar una red de simulación por MCP.
- Documentar el despliegue de la instancia nueva (imagen, variables, bases, `.env` local) y qué cambia hacia fuera.

### Fuera

- Compatibilidad con datos, variables o nombres antiguos.
- Exportar o migrar los datos actuales.
- Tocar Coolify, producción o publicar una release.
- Repo de GitHub y carpeta raíz.

## Plan de implementación

1. Comprobar que no hay ramas de sprint abiertas.
2. Aplicar el script y commitear.
3. `scripts/verify.sh`.
4. Imagen, arranque sobre base vacía y red de simulación.
5. Guía de despliegue, work y claim.

## Decisiones ya tomadas

- Carpeta `tejente/` → `tejente/`; la raíz del repo no se renombra (Ricardo, 2026-12-18).
- `TejenteWeb` → `TejenteWeb`; `Tejente.Umbrella` → `Tejente.Umbrella`; app `:tejente_web` → `:tejente_web`; release y bases `tejente*` → `tejente*`.
- `Knowledge`, `KnowledgeContracts`, `Networks`, `NetworksContracts`, `Accounts`, `AccountsContracts`, `EventBus` y `Shared` pasan a `Tejente.*`. Las apps OTP pasan a `:tejente_*` (SPRINT-058, Ricardo 2026-12-19); los esquemas de base de datos no cambian.
- La PR se fusiona sola con CI en verde, como todos los sprints (Ricardo, 2026-12-19); la release a `main` y el despliegue siguen siendo manuales.
### Decisión de Ricardo, 2026-12-19 (manda sobre cualquier línea anterior que la contradiga)

- Renombrado completo y lo más limpio posible: todos los nombres antiguos del producto pasan a Tejente.
- Se publicará una instancia nueva desde cero: **no** hay compatibilidad con datos, variables ni nombres antiguos. Nada de traducir en `Codec`, nada de fallback `TEJENTE_*`, nada de migraciones de datos.
- Se pueden editar las migraciones ya escritas. Los nombres cortos `kn` también cambian: rol `tejente_app`, función `tejente_words`, canales `tejente_events` y `tejente_pending`, `mix kn.*`, proyecto compose `tejente`, prefijos temporales.
- `create_tejente_status` se renombra a `create_network_status`.
- Solo conservan el nombre antiguo: el historial (`sprints/done` y `cancelled`, `docs/plans`, `DECISIONS.md`, `MIGRATION-NOTES.md`, `MIGRATION-ELIXIR.md`, `CHANGELOG.md`), la referencia TypeScript `tejente/` y las menciones a ella, y el propio script.
- Los manuales de despliegue nombran los recursos de la instancia nueva, no los de Coolify actual.
- La exportación de los datos actuales a la instancia nueva es un trabajo aparte, fuera de estos sprints.
- SPRINT-057 borra la carpeta `tejente/` y sus menciones: la excepción de la referencia TypeScript ya no aplica.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] El commit del renombrado es exactamente lo que produce el script sobre la base; fuera de él solo está la guía de despliegue.
- [ ] No queda ningún nombre antiguo fuera de las excepciones de la decisión del 2026-12-19.
- [ ] `scripts/verify.sh` termina con «verify: all green» y CI en verde.
- [ ] `docker build` de `tejente/` funciona, el contenedor migra una base vacía, arranca y responde al health check.
- [ ] La guía de despliegue de la instancia nueva está escrita y el work actualizado; nunca se usa la red de Laura.

## Verificación

```bash
cd tejente && mix deps.get && scripts/verify.sh
docker build -t tejente:local .
```

## Riesgos y límites

- Cualquier rama abierta antes de este cambio tendrá conflictos.
- La imagen nueva no puede leer la base actual: la instancia actual de Coolify no se actualiza y se conserva hasta exportar sus datos.
- Se revierte con la PR mientras no haya commits posteriores.
- No tocar producción ni secretos.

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
- Start: 2026-12-19T15:08:43+01:00
- Branch: sprint/sprint-044-rename-tejente-aplicar
- PR: PR 78
- Merge (commit): 7587b380efb1fe55a3186409ea2b1890885c26a4
- End: 2026-12-19T15:33:26+01:00

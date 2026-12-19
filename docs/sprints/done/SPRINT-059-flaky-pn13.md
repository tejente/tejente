---
id: SPRINT-059
title: Test intermitente PN13 de las bandejas pendientes
slug: flaky-pn13
status: done
priority: 90
created_at: 2026-12-19
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [tests, ci]
---

# SPRINT-059 — Test intermitente PN13 de las bandejas pendientes

## Objetivo

El test PN13 «the processes keep the tray as things happen, and after a restart it is the same» pasa de forma estable, y se conoce la causa de sus fallos.

## Contexto

- `apps/tejente_web/test/tejente_web/mcp/pending_tray_tools_test.exs`, alrededor de la línea 127.
- Ha fallado una vez en local (SPRINT-053) y una en CI (ejecución 50478550228, job `web-test (1)`), con «never happened» de `wait_until`.
- El log de CI muestra además `DBConnection.ConnectionError ... could not checkout the connection owned by` desde los procesos de las bandejas, con el sandbox de SQL.

## Alcance

### Dentro

- Encontrar la causa: espera del test o carrera en los procesos de bandejas.
- Arreglarla, con un test que la reproduzca si es un fallo del código.

### Fuera

- Subir tiempos de espera, saltarse el test o reintentarlo como único arreglo.
- Renombrado a Tejente.

## Plan de implementación

1. Reproducir: repetir con semillas aleatorias y bajo carga.
2. Diagnosticar y arreglar.
3. Repetir las ejecuciones y correr `scripts/verify.sh`.

## Decisiones ya tomadas

- Se arregla antes de aplicar el renombrado (Ricardo, 2026-12-19).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] La causa está explicada con evidencia (reproducción o traza), o se dice claramente que no se pudo reproducir y qué se comprobó.
- [ ] El fichero de test pasa 50 ejecuciones seguidas con semillas aleatorias y bajo carga.
- [ ] No se han subido tiempos de espera ni añadido reintentos o exclusiones como arreglo.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente && mix do --app tejente_web test test/tejente_web/mcp/pending_tray_tools_test.exs
scripts/verify.sh
```

## Riesgos y límites

- Puede no reproducirse en local.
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
- Start: 2026-12-19T14:16:43+01:00
- Branch: sprint/sprint-059-flaky-pn13
- PR: PR 77
- End: 2026-12-19T15:03:01+01:00

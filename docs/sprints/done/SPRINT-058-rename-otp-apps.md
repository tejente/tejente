---
id: SPRINT-058
title: "Renombrado a Tejente: las apps OTP pasan a :tejente_*"
slug: rename-otp-apps
status: done
priority: 90
created_at: 2026-12-19
depends_on: [SPRINT-043]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [rename, tejente]
---

# SPRINT-058 — Renombrado a Tejente: las apps OTP pasan a :tejente_*

## Objetivo

El script de `tools/rename_tejente/` renombra también las apps OTP del umbrella a `:tejente_*`, y la copia resultante queda en verde.

## Contexto

- SPRINT-043 dejó las apps OTP (`:knowledge`, `:networks`...) con su nombre; `:tejente_web` ya se renombra.
- Se publicará una instancia nueva desde cero, sin compatibilidad.
- Se aplica al repo en SPRINT-044.

## Alcance

### Dentro

- `:knowledge`, `:knowledge_contracts`, `:networks`, `:networks_contracts`, `:accounts`, `:accounts_contracts`, `:event_bus` y `:shared` pasan a `:tejente_<nombre>`, con su carpeta `apps/tejente_<nombre>/`.
- Referencias a las apps: configuración, `Application.*`, dependencias `in_umbrella`, releases, `rel/`, rutas en CI, Dockerfile, Makefile, scripts y docs vigentes.
- Tests del reescritor para los usos de esos átomos que no son la app.
- «Tejente» y «Tejente» pasan a Tejente en interfaz, correos, metadatos OAuth, `.po`/`.pot`, `.env.example` y documentación vigente (incluidos los HTML de `docs/` y el guion del vídeo), con sus tests.

### Fuera

- Esquemas y tablas de la base de datos (el esquema `knowledge` sigue).
- Aplicar el renombrado al repo (SPRINT-044).

## Plan de implementación

1. Inventariar cada uso de los átomos y nombres: distinguir app de esquema, prefijo, clave o valor de dominio.
2. Ampliar el reescritor y el movimiento de carpetas.
3. Aplicar sobre una copia limpia de `origin/dev` y correr la verificación completa.

## Decisiones ya tomadas

- Las apps OTP se renombran a `:tejente_*` (Ricardo, 2026-12-19).
- «Tejente» y «Tejente» pasan a Tejente (Ricardo, 2026-12-19). Se ajusta la frase para que se lea bien en cada idioma; «red» a secas sigue nombrando cada red (por ejemplo, «la red «X» de Tejente»).
- Los módulos quedan como `Tejente.<Contexto>.*`; los ficheros en `lib/tejente/<contexto>/`.
- Sin compatibilidad con nombres antiguos; el historial conserva los suyos.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Sobre una copia limpia de `origin/dev`, aplicar el script y ejecutar `scripts/verify.sh` en `tejente/` termina con «verify: all green», sin retoques.
- [ ] En la copia aplicada no queda ninguna referencia a las apps OTP antiguas; los usos que no son la app (esquema, prefijo, valores de dominio) no cambian.
- [ ] En la copia aplicada no queda «Tejente» ni «Tejente» (sin distinguir mayúsculas) fuera del historial y del script; los correos y el acceso se leen bien en español e inglés.
- [ ] Una base vacía migra desde cero.
- [ ] Segunda ejecución sin cambios y modo de prueba sin escrituras.
- [ ] La PR no cambia ningún fichero de `tejente/`.

## Verificación

```bash
elixir tools/rename_tejente/rename_test.exs
# en una copia limpia:
elixir tools/rename_tejente/rename.exs . apply && cd tejente && mix deps.get && scripts/verify.sh
```

## Riesgos y límites

- Riesgo central: renombrar un `:knowledge` o `:shared` que no es la app.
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
- Start: 2026-12-19T13:38:17+01:00
- Branch: sprint/sprint-058-rename-otp-apps
- PR: PR 76
- End: 2026-12-19T14:11:06+01:00

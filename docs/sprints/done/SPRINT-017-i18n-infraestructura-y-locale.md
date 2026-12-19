---
id: SPRINT-017
title: "I18N 1/4: infraestructura de idioma, selector, formatos y comprobación en CI"
slug: i18n-infraestructura-y-locale
status: done
priority: 38
created_at: 2026-12-17
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [web, accounts, i18n, gettext]
---

# SPRINT-017 — I18N 1/4: infraestructura de idioma, selector, formatos y comprobación en CI

## Objetivo

Cada usuario tiene un idioma (detectado del navegador en el primer acceso, elegible en su perfil y persistido), la web lo aplica en navegador y LiveView, y existe la comprobación de CI que impide textos nuevos sin traducir. Aún no se traducen las pantallas: eso son los sprints 2 a 4.

## Contexto

Es el primer sprint del work `work_df8ed8fe-5039-4bbb-8db0-8f4e85fc1cc3` («Aplicación multiidioma», red muse, área producto), partido en cuatro por tamaño (decisión de Ricardo, 2026-12-17). Hoy Gettext está instalado (`TejenteWeb.Gettext`, `priv/gettext/errors.pot`, `en/LC_MESSAGES/errors.po`) pero casi todo el texto de la UI está escrito en español en los `.ex`, y no hay noción de locale en ningún sitio.

- Lee `tejente/CLAUDE.md`, `AGENTS.md` y `docs/DECISIONS.md` (ADR-003 código en inglés; ADR-056 sesión restringida con contraseña temporal; ADR-058 como ejemplo de formato de ADR).
- Pipelines y `live_session` en `apps/tejente_web/lib/tejente_web/router.ex`; usuario en `apps/accounts/lib/accounts/users/infrastructure/persistence/user_schema.ex`.
- Migraciones: zero-downtime, expand ahora; nunca editar una migración aplicada (`migrations.lock`).
- Decisión previa que hay que respetar: UI solo tema claro; contextos no se llaman entre sí, la web compone.

## Alcance

### Dentro

- Locales soportados configurables en `config :tejente_web` (lista `["en", "es"]` y por defecto `"en"`); añadir un idioma = añadir su carpeta en `priv/gettext/<locale>/` y su código a la lista, sin cambios de código.
- Columna `locale` (texto, nullable) en `users` con migración expand en `accounts`, campo en `UserSchema`, y caso de uso `ChangeLocale` en `accounts` (permiso/propiedad: solo el propio usuario) con test.
- Plug `TejenteWeb.Locale` en el pipeline `:browser`: orden de resolución = locale del usuario si hay → cookie/sesión → cabecera `Accept-Language` → por defecto. Hace `Gettext.put_locale/2` y guarda en sesión.
- `on_mount` `{TejenteWeb.Locale, :default}` añadido a todos los `live_session` (authenticated, network, network_admin, admin, instance_costs, ops) que fija el locale del proceso LiveView desde la sesión.
- Selector de idioma en `settings_live.ex` (perfil): lista de locales soportados con su nombre propio («English», «Español»), persiste con `ChangeLocale` y aplica sin recargar a mano. Es el único texto de pantalla que este sprint pasa a Gettext, más el layout raíz (`<html lang>` correcto).
- Formatos según locale: módulo `TejenteWeb.Format` con `date/1`, `datetime/1` y `number/1` que respetan el locale activo (dependencias de Elixir como `ex_cldr` solo si no hay alternativa ligera; preferir una tabla de formatos pequeña por locale). Tests para `en` y `es`.
- Ficheros: `priv/gettext/default.pot` y `es/LC_MESSAGES/default.po`; `en` queda como idioma fuente (msgid en inglés).
- Comprobación en CI: alias `mix gettext.check` (extrae con `mix gettext.extract --merge` y falla si el `git diff` de los `.pot` o `.po` no está vacío, o si hay msgstr vacíos en `es`). Se añade al job de `.github/workflows/elixir-ci.yml` y a `scripts/verify.sh`.
- Documentar la decisión como ADR (siguiente número libre en `docs/DECISIONS.md`): msgid en inglés, tools MCP y errores que lee el agente en inglés fijo como lingua franca (no se traducen), locale por usuario, orden de resolución. Añadir R-ids `I18N1..` a `docs/SPEC.md` y plan en `docs/plans/2026-12-17-i18n.md` con los 4 sprints.

### Fuera

- Traducir pantallas, correos o errores de dominio (sprints 018, 019, 020).
- Traducir descripciones de tools MCP o errores JSON de la API para agentes (decisión: inglés fijo).
- Locale por red o por área; detección por geolocalización.
- Añadir francés o italiano (se prueba con un idioma de prueba solo en el sprint 020).

## Plan de implementación

1. Plan, ADR y R-ids en `docs/` (sin código), y commit.
2. Migración expand `add_locale_to_users`, `UserSchema`, caso de uso `Accounts.Users.Application.ChangeLocale` con tests en memoria (primero el test).
3. Config de locales soportados y módulo `TejenteWeb.Locale` (plug + on_mount) con tests de resolución en el orden acordado y de valor no soportado (cae al siguiente).
4. Cablear plug y on_mount en el router; layout raíz con `lang`.
5. Selector en `settings_live.ex` y su test LiveView.
6. `TejenteWeb.Format` con tests por locale.
7. Extracción inicial (`default.pot`, `es/default.po`), alias `mix gettext.check`, CI y `scripts/verify.sh`.

## Decisiones ya tomadas

- msgid en **inglés**; `en` es el idioma fuente y `es` el primero traducido (Ricardo, 2026-12-17).
- Descripciones de tools MCP y errores que lee el agente se quedan en **inglés fijo**; es decisión explícita y se escribe en el ADR (Ricardo, 2026-12-17).
- El idioma se persiste en una **columna `locale` del usuario**; primer acceso por `Accept-Language`; los correos usarán el locale del destinatario, o el del invitador en las invitaciones (se aplica en el sprint 019) (Ricardo, 2026-12-17).
- Un locale no soportado o desconocido nunca rompe: cae al siguiente en el orden de resolución y, al final, al por defecto.
- Rama de trabajo: la que fija el orquestador; el nombre de la migración sigue el formato de las existentes.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Un usuario nuevo con `Accept-Language: en` ve `<html lang="en">`; con `es`, `lang="es"` — test de controlador/LiveView que lo comprueba.
- [ ] Cambiar el idioma en el perfil lo guarda en `users.locale` y persiste tras cerrar sesión y volver a entrar — test LiveView + caso de uso.
- [ ] Un locale no soportado (p. ej. `xx`) en cabecera, cookie o columna cae al siguiente de la cadena sin error — tests unitarios del plug.
- [ ] Añadir un locale a la lista de config y crear su `.po` basta para que aparezca en el selector, sin tocar código — test que cambia la config en runtime de test.
- [ ] `TejenteWeb.Format.date/1` y `number/1` dan formatos distintos y correctos en `en` y `es` — tests.
- [ ] `mix gettext.check` falla si se añade un `gettext("…")` sin extraer o sin traducción en `es`, y pasa en limpio — test o prueba manual descrita en la PR; ejecutado en CI.
- [ ] La migración es solo expand (columna nullable) y `mix ddd.check_migrations` pasa; no se edita ninguna migración aplicada.
- [ ] ADR, R-ids y plan existen y `scripts/check_parity.exs` sigue verde.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
MIX_ENV=test mix ddd.check_migrations
mix gettext.check
scripts/verify.sh
```

- Probar a mano en dev con el navegador en inglés y luego cambiando el idioma en el perfil.
- Resultado esperado: el selector cambia el idioma de los textos ya traducidos y recuerda la elección tras reiniciar sesión.

## Riesgos y límites

- Qué podría romperse: el orden de `plug`s en `:browser` (sesión antes que locale) y los `live_session` sin `on_mount` olvidado, que arrancarían en el locale por defecto.
- Qué no debe tocarse bajo ningún concepto: contratos públicos de la API/MCP (texto inglés), eventos congelados en `test/fixtures/events/`, tests de paridad.
- Migraciones, cambios de esquema o de API pública: sí, una columna nullable en `users`; se revierte quitando la columna en una release posterior (contract) y no se lee en caminos críticos.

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
- Inicio: 2026-12-17T18:36:41+01:00
- Rama: sprint/sprint-017-i18n-infraestructura-y-locale
- PR: PR 39
- Fin: 2026-12-17T18:54:17+01:00

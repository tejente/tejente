---
id: SPRINT-019
title: "I18N 3/4: LiveViews de la red (conocimiento, trabajo, conectar, skills) en Gettext"
slug: i18n-liveviews-de-red
status: done
priority: 36
created_at: 2026-12-17
depends_on: [SPRINT-018]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: L
tags: [web, i18n, gettext, liveview]
---

# SPRINT-019 — I18N 3/4: LiveViews de la red (conocimiento, trabajo, conectar, skills) en Gettext

## Objetivo

Las pantallas que usa un miembro en el día a día salen por Gettext en inglés y español, sin cadenas fijas, con fechas y números según el locale.

## Contexto

Tercer sprint del work `work_df8ed8fe-5039-4bbb-8db0-8f4e85fc1cc3`. Es el de más volumen (~250 líneas con español fijo en 14 ficheros), por eso es talla L: si el ejecutor ve que no cabe en dos rondas, debe bloquear y proponer partirlo en dos (conocimiento / trabajo+resto), no recortar el alcance en silencio. Depende del SPRINT-018 (dominios `default`/`errors` ya poblados, `mix gettext.check`, formato). Lee el ADR y el plan de i18n.

- Ficheros: `live/area_live.ex`, `activity_live.ex`, `inbox_live.ex`, `ask_live.ex`, `claim_live.ex`, `claims_live.ex`, `contribute_live.ex`, `documents_live.ex`, `work_live.ex`, `work_form_live.ex`, `connect_live.ex`, `skills_live.ex`, `settings_live.ex`, `outbox_live.ex`, `networks_live.ex`, más `connect/clients.ex`, `claim_history.ex`, `work_view.ex`, `network_options.ex` y `components/layouts*`.
- Decisión previa: el contenido de los usuarios (claims, documentos, nombres de áreas) no se traduce; los textos de agente siguen en inglés.

## Alcance

### Dentro

- Todos los textos visibles de los ficheros listados a `gettext`/`dgettext`/`ngettext`, msgid en inglés, `es` completo.
- Estados, etiquetas y enumeraciones que hoy se muestran en español (estados de work, tipos de claim, niveles de visibilidad, etc.) se traducen en el punto de presentación, no en el dominio.
- Plurales con `ngettext`; fechas relativas y absolutas, y números/costes con `TejenteWeb.Format`.
- Textos de los pasos de «Conectar» y de `connect/clients.ex` (instrucciones por cliente): traducir la prosa; comandos, URLs y nombres de herramientas quedan literales.
- Tests LiveView por pantalla con aserción de un texto clave en `en` y en `es` (al menos 12 pantallas), y reutilizar los existentes sin cambiar su intención.
- `mix gettext.check` en verde.

### Fuera

- Administración (`admin_*`, `admin_hub/*`, `member_live`, `role_live`, `network_settings_live`): sprint 020.
- Traducir contenido de usuario o salida de agentes.
- Rediseños, cambios de layout o de copy: solo se traduce el texto existente (la versión inglesa es la traducción fiel del español actual).

## Plan de implementación

1. Inventario por fichero (grep de acentos y literales) en la descripción de la PR.
2. Componentes compartidos (`layouts`, helpers de estado, `work_view`, `claim_history`, `network_options`) con sus tests.
3. LiveViews de conocimiento: `area`, `claim`, `claims`, `ask`, `contribute`, `documents`, `inbox`, `activity`.
4. LiveViews de trabajo: `work`, `work_form`.
5. `connect_live` + `connect/clients.ex`, `skills_live`, `settings_live`, `outbox_live`, `networks_live`.
6. Extraer, completar `es`, `mix gettext.check`, `mix format`.

Un commit por grupo, repo verde tras cada uno.

## Decisiones ya tomadas

- Traducción fiel: el msgid en inglés dice lo mismo que el texto español actual; no se reescribe el copy.
- Se traduce en la capa web; el dominio sigue devolviendo átomos/códigos.
- Sin `gettext` dentro de plantillas JS ni en atributos `phx-*` que se usen como identificadores.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `grep -nE "[áéíóúñ¿¡]"` sobre los ficheros listados no devuelve literales visibles (solo comentarios o contenido de usuario) — comando y salida en la PR.
- [ ] Cada una de las 12+ pantallas muestra un texto clave en `en` y otro en `es` según el locale — tests LiveView.
- [ ] Un recuento con `ngettext` (p. ej. «1 claim» / «3 claims») es correcto en ambos idiomas — test.
- [ ] Fechas y costes se muestran con el formato del locale en `work_live`, `activity_live` y la pantalla de costes del usuario — tests.
- [ ] Los tests existentes siguen verdes sin cambiar su intención; los que comparaban español pasan a fijar el locale `es` explícitamente.
- [ ] `mix gettext.check` y `scripts/verify.sh` verdes.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix gettext.check
scripts/verify.sh
```

- Probar en dev con un usuario en `en` recorriendo claims, work, conectar y skills; repetir en `es`.
- Resultado esperado: ni un texto en el otro idioma, ni claves o msgid crudos a la vista.

## Riesgos y límites

- Qué podría romperse: tests de LiveView que buscan texto exacto en español; ids/`phx-value` que usaban el texto como clave; frases construidas por concatenación que en inglés no encajan (reescribir como una sola cadena con `%{}`).
- Qué no debe tocarse bajo ningún concepto: eventos congelados, API JSON/MCP, lógica de dominio y permisos.
- Migraciones, cambios de esquema o de API pública: no.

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
- Inicio: 2026-12-17T19:41:32+01:00
- Rama: sprint/sprint-019-i18n-liveviews-de-red
- PR: PR 41
- Fin: 2026-12-17T20:12:46+01:00

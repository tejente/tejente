---
id: SPRINT-018
title: "I18N 2/4: pantallas públicas, correos y mensajes de error de usuario en Gettext"
slug: i18n-publicas-correos-y-errores
status: done
priority: 37
created_at: 2026-12-17
depends_on: [SPRINT-017]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [web, i18n, gettext, mail, errors]
---

# SPRINT-018 — I18N 2/4: pantallas públicas, correos y mensajes de error de usuario en Gettext

## Objetivo

Todo lo que ve alguien antes de entrar (login, recuperación, código, invitación, OAuth, legal, errores HTTP), los correos y los mensajes de error de dominio que se muestran a personas salen por Gettext en inglés (fuente) y español, sin cadenas fijas.

## Contexto

Segundo sprint del work `work_df8ed8fe-5039-4bbb-8db0-8f4e85fc1cc3`. Usa la infraestructura del SPRINT-017 (plug de locale, `mix gettext.check`, ADR de i18n). Lee ese ADR y el plan `docs/plans/2026-12-17-i18n.md` antes de empezar.

- Ficheros con español fijo hoy: `controllers/*_html.ex` (`user_html`, `login_code_html`, `password_recovery_html`, `password_change_html`, `invitation_html`, `legal_html`, `error_html`) y sus controladores (`password_recovery_controller`, `password_change_controller`, `user_registration_controller`), `oauth/pages.ex`, `live/password_reset_live.ex`, `live/account_new_live.ex`, `mail/*.ex` (`recovery_mail`, `pin_mail`, `login_code_mail`, `document_mail`), y los traductores de errores `role_errors.ex`, `member_errors.ex`, `domain_error_translator.ex`, `net.ex`.
- Decisión previa: los textos que lee el agente (errores JSON de la API/MCP) siguen en inglés fijo y no se tocan.

## Alcance

### Dentro

- Pasar a `gettext`/`dgettext`/`ngettext` todos los textos visibles de los ficheros listados, con msgid en inglés y traducción `es` completa. Usar dominios: `default` (UI), `errors` (errores), `mail` (correos).
- Correos: se envían en el locale del destinatario si es un usuario con `locale`; en las invitaciones y recuperaciones a quien aún no tiene cuenta, en el locale de quien invita o, si no hay, el de la petición. Asunto y cuerpo (texto y HTML) traducidos. Implementar con `Gettext.with_locale/3`.
- Errores de dominio mostrados a personas (`role_errors`, `member_errors`, `domain_error_translator`, flash de `Net`) traducidos; los códigos de error estables de dominio y la API JSON no cambian.
- Textos de instalación y primer arranque que ve el usuario en navegador (registro del primer admin con código de un solo uso, pantalla de login).
- Fechas y números de estas pantallas y correos con `TejenteWeb.Format`.
- Tests: por cada pantalla/correo, una aserción en `en` y otra en `es` (al menos para login, recuperación, código, invitación y un correo de cada tipo).
- `mix gettext.check` en verde.

### Fuera

- LiveViews autenticadas (sprints 019 y 020), salvo las dos de arriba que son públicas.
- Traducir contenido de usuario (claims, documentos, nombres de áreas).
- Textos de `mix` tasks y logs de consola del servidor (inglés).

## Plan de implementación

1. Inventario: grep de caracteres `áéíóúñ¿¡` y de literales en los ficheros listados; dejar la lista en la descripción de la PR.
2. Errores de dominio y traductores (`role_errors`, `member_errors`, `domain_error_translator`, `net`) con tests.
3. Módulos `*_html` y controladores públicos, uno por commit con su test en `en` y `es`.
4. `oauth/pages.ex`, `password_reset_live`, `account_new_live`.
5. Correos con locale del destinatario/invitador y tests de asunto y cuerpo.
6. Extraer, completar `es`, `mix gettext.check` y `mix format`.

## Decisiones ya tomadas

- msgid en inglés; `en` fuente, `es` traducido (Ricardo, 2026-12-17).
- Correos en el idioma del destinatario; si no tiene cuenta, el de quien invita; si tampoco, el de la petición.
- Errores/descripciones para agentes: inglés fijo, no se tocan.
- Para plurales usar `ngettext`, nunca concatenar.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `grep -rnE "[áéíóúñ¿¡]" apps/tejente_web/lib/tejente_web/{controllers,mail,oauth}` no devuelve literales de usuario en los ficheros listados (solo comentarios permitidos) — comando en la PR.
- [ ] Con `Accept-Language: en` las pantallas públicas salen en inglés y con `es` en español — tests por pantalla.
- [ ] Un correo de recuperación, de código, de PIN y de invitación se renderiza en `en` y `es` según el destinatario o el invitador — tests de `Swoosh`/`Mail` (o el adaptador usado) comparando asunto y cuerpo.
- [ ] Un error de dominio (p. ej. rol duplicado) muestra el texto traducido al locale, y la respuesta JSON equivalente conserva el código y el texto en inglés — tests.
- [ ] `mix gettext.check` pasa sin msgstr vacíos en `es`.
- [ ] Ningún test de paridad, de eventos congelados ni de API JSON existente cambia — `scripts/verify.sh` verde.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix gettext.check
scripts/verify.sh
```

- Probar en dev con `Mail.Console`: recuperar contraseña con el navegador en inglés y luego en español.
- Resultado esperado: pantallas y correo en el idioma correspondiente, sin textos mezclados.

## Riesgos y límites

- Qué podría romperse: tests que comparan texto en español; actualizarlos sin cambiar la intención. Correos con `with_locale` mal anidado que dejan el locale cambiado en el proceso.
- Qué no debe tocarse bajo ningún concepto: códigos estables de error, formato JSON de la API, enlaces firmados de los correos, textos legales vigentes (se traducen, no se reescriben).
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
- Inicio: 2026-12-17T19:09:09+01:00
- Rama: sprint/sprint-018-i18n-publicas-correos-y-errores
- PR: PR 40
- Fin: 2026-12-17T19:36:01+01:00

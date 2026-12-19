---
id: SPRINT-020
title: "I18N 4/4: administración en Gettext y aceptación con un idioma nuevo (francés de prueba)"
slug: i18n-administracion-y-aceptacion
status: done
priority: 35
created_at: 2026-12-17
depends_on: [SPRINT-019]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [web, i18n, gettext, admin, acceptance]
---

# SPRINT-020 — I18N 4/4: administración en Gettext y aceptación con un idioma nuevo (francés de prueba)

## Objetivo

Toda la UI, incluida la administración, está traducida y queda demostrado que añadir un idioma (francés) solo requiere su fichero de traducción, con la regla anti-regresión activa en CI.

## Contexto

Último sprint del work `work_df8ed8fe-5039-4bbb-8db0-8f4e85fc1cc3`; cierra su criterio de aceptación. Depende de los sprints 017 a 019. Lee el ADR y el plan de i18n.

- Ficheros: `live/admin_networks_live.ex`, `admin_members_live.ex`, `admin_ai_costs_live.ex`, `admin_hub_live.ex`, `admin_hub/{members,roles,agents,costs,areas}_tab.ex`, `member_live.ex`, `role_live.ex`, `network_settings_live.ex`, `controllers/network_export_controller.ex` y `ai_costs_export_controller.ex` (cabeceras de CSV: ver decisión), y cualquier fichero que aún tenga español fijo tras el barrido.
- Work original: «Aplicación multiidioma: todos los textos traducidos» (muse, producto): instalación desechable, usuario con navegador en inglés ve todo en inglés, cambia a español en su perfil y persiste, francés solo con fichero, fechas y números por locale.

## Alcance

### Dentro

- Traducir las pantallas de administración y ajustes de red listadas, msgid en inglés y `es` completo.
- Barrido final: `grep` de acentos y literales sobre `apps/*/lib` para localizar texto de usuario que quede fijo en español y pasarlo a Gettext; los comentarios y los textos de agente quedan fuera.
- Cabeceras de CSV de exportaciones: se mantienen en inglés (formato de intercambio estable), documentado en el ADR.
- Prueba de aceptación con un idioma nuevo: carpeta `priv/gettext/fr/` con `default.po`, `errors.po` y `mail.po` generados con `mix gettext.merge` y traducidos solo en una muestra pequeña (las cadenas de login, ajustes y un correo), añadiendo `"fr"` a la lista de config **en el test** y no de forma permanente; las cadenas sin traducir caen al inglés (fallback de Gettext). El test demuestra que aparece en el selector sin cambios de código y que renderiza la muestra en francés.
- Documentación: sección «Añadir un idioma» en el README/`docs/` (3 pasos: `mix gettext.merge`, traducir, añadir el código a la config) y el flujo de contribución de traducciones.
- Test de integración de principio a fin: usuario con `Accept-Language: en` ve la UI en inglés; cambia a `es` desde el perfil; cierra sesión y vuelve a entrar y sigue en `es`.
- La comprobación `mix gettext.check` queda obligatoria en CI (ya añadida) y se documenta qué hacer cuando falla.
- Al terminar, el orquestador deja el work actualizado y la claim resultante según la regla general (se hace fuera de este sprint, desde la sesión de planificación).

### Fuera

- Publicar francés o italiano como idiomas oficiales (el francés de prueba no se activa en producción).
- Traducir contenido de usuario o textos de agente.
- Herramienta de gestión de traducciones externa (Crowdin, etc.).

## Plan de implementación

1. Inventario de lo que queda: grep final de acentos y literales; lista en la PR.
2. Administración: `admin_*`, `admin_hub/*_tab`, `member_live`, `role_live`, `network_settings_live`, uno por commit con tests `en`/`es`.
3. Barrido de restos y exportaciones (cabeceras CSV fijas en inglés).
4. Francés de prueba y test de «idioma nuevo sin tocar código».
5. Test de integración del recorrido navegador-inglés → perfil-español → persistencia.
6. Documentación «Añadir un idioma», extracción, `mix gettext.check` y `mix format`.

## Decisiones ya tomadas

- Cabeceras de CSV y nombres de campos de exportación en inglés fijo (formato de intercambio) (propuesta alineada con la decisión de inglés para lo que leen sistemas).
- El francés es solo de prueba: no se añade a la configuración permanente de locales soportados.
- Cadenas sin traducir en un idioma nuevo caen al inglés (fuente), sin romper.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Una búsqueda de literales con acentos en `apps/*/lib` solo devuelve comentarios y contenido no visible; la salida va en la PR — comando reproducible.
- [ ] Todas las pantallas de administración muestran un texto clave en `en` y en `es` — tests LiveView.
- [ ] Con `"fr"` añadido a la config y el `.po` de muestra, el selector lista «Français» y la muestra se ve en francés; lo no traducido aparece en inglés — test sin cambios de código en `lib/`.
- [ ] Recorrido completo: navegador en inglés → UI en inglés; cambio a español en perfil; persiste entre sesiones — test de integración.
- [ ] Fechas y números en administración (costes, miembros) cambian de formato con el locale — tests.
- [ ] `mix gettext.check` pasa en CI y falla si se añade un `gettext` sin extraer o sin `es` — verificado en la PR con un caso rojo descrito.
- [ ] `scripts/verify.sh` verde; ningún test de paridad ni evento congelado cambia.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix gettext.check
scripts/verify.sh
```

- Probar en una base de dev nueva: entrar con el navegador en inglés, cambiar a español, abrir administración y exportaciones.
- Resultado esperado: sin textos en español en inglés y viceversa; CSV con cabeceras en inglés.

## Riesgos y límites

- Qué podría romperse: tests de administración que buscan texto español; el fallback de Gettext en idiomas parciales si el locale no está en la lista de config.
- Qué no debe tocarse bajo ningún concepto: contenido de usuarios, permisos, formatos de exportación, producción y secretos.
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
- Inicio: 2026-12-17T20:21:44+01:00
- Rama: sprint/sprint-020-i18n-administracion-y-aceptacion
- PR: PR 42
- Fin: 2026-12-17T20:47:42+01:00

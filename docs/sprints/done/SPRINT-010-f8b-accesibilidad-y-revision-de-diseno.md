---
id: SPRINT-010
title: F8b Pasada de accesibilidad, 390 px y revisión contra el lienzo
slug: f8b-accesibilidad-y-revision-de-diseno
status: done
priority: 4
created_at: 2026-12-17
depends_on: [SPRINT-009]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [redesign, web, accessibility]
---

# SPRINT-010 — F8b Pasada de accesibilidad, 390 px y revisión contra el lienzo

## Objetivo

Todas las pantallas del rediseño cumplen contraste AA, se manejan con teclado, tienen objetivos táctiles de al menos 44 px, respetan el movimiento reducido y caben a 390 px, con comprobaciones automatizadas que lo mantienen así.

## Contexto

Segunda parte de F8, tras la limpieza de SPRINT-009. Ya se revisó cada pantalla a 375 px al implementarla; esta pasada es transversal y deja pruebas permanentes.

- Plan marco: `tejente/docs/plans/2026-12-16-web-redesign-ia-first.md`, sección «F8 · Cleanup and review».
- Reglas del repo: `tejente/CLAUDE.md` (hexagonal, `boundary`, TDD, `scripts/verify.sh`, PARITY).
- Hallazgo previo (2026-12-17): `InboxLive`, `AskLive` y `ContributeLive` ya son las pantallas nuevas Decidir, Explorar y Aportar, reescritas en sitio; no se borran, aunque el plan marco lo decía. Lo realmente viejo es el Mapa y el código muerto del tema anterior.
- Diseño de referencia: `design/artifact/` (lienzo completo, `README.md` y `canvas.json`) y los componentes Cajetin (`tejente_web/lib/tejente_web/cajetin.ex`, CSS en `assets/css/app.css`).
- Decisión del usuario (2026-12-17): comprobaciones automatizadas en el repo, sin dependencias nuevas, más revisión en navegador de teclado y 390 px.

## Alcance

### Dentro

- Test que calcula el contraste de cada pareja de colores (texto/fondo, estados, avisos, enlaces, foco) de las variables CSS de Cajetin y falla bajo AA (4,5:1 texto normal, 3:1 grande y componentes).
- Test sobre el HTML renderizado de las pantallas principales: `lang` en la página, una sola `h1`, `label` o `aria-label` en cada campo, texto o `aria-label` en botones y enlaces de icono, `alt` en imágenes, roles de los avisos (`role="alert"`/`status`), orden de encabezados sin saltos.
- Revisión del CSS: objetivo táctil mínimo de 44 px en botones, enlaces de fila y casillas en móvil; indicador de foco visible en todo elemento interactivo; `prefers-reduced-motion` desactiva transiciones y animaciones.
- Revisión en navegador, escritorio y 390 px, de todas las pantallas (Acceso, Invitación, Decidir, Explorar, Fichas y ficha, Documentos, Trabajo, Actividad, Conectar, Ajustes, hub de administración con sus pestañas, páginas de miembro y área, alta y restablecer contraseña, páginas legales), sin desbordamiento horizontal y con el recorrido por teclado completo.
- Revisión de diseño contra el lienzo: lista de diferencias en el plan, corrigiendo las que sean de estilo y anotando las que cambien comportamiento para otro sprint.
- `docs/plans/2026-12-17-redesign-f8b-accessibility.md` con la lista de comprobación y los resultados; `docs/PARITY.md` si afecta a alguna pantalla con paridad TS.

### Fuera

- Añadir axe-core u otra dependencia de auditoría.
- Cambiar el diseño visual salvo lo necesario para cumplir AA o 44 px.
- Nuevas funciones o pantallas.
- Traducciones u otros idiomas.

## Plan de implementación

1. Plan en `docs/plans/` con la lista de pantallas y de comprobaciones; sin código.
2. Tests primero (verlos fallar donde haya incumplimientos reales): contraste de Cajetin y comprobaciones de HTML sobre las pantallas.
3. Corregir CSS y plantillas hasta que pasen: contraste, foco, 44 px, movimiento reducido, etiquetas, encabezados.
4. Recorrer en navegador cada pantalla con teclado y a 390 px; anotar y corregir.
5. Comparar con el lienzo y registrar diferencias.
6. SPEC si se añade algún requisito, CONTEXT_MAP, estado del plan; `scripts/verify.sh`.

## Decisiones ya tomadas

- Comprobaciones automatizadas en el repo y sin dependencias nuevas (decidido el 2026-12-17).
- Nivel AA de WCAG 2.1.
- Anchura de referencia móvil: 390 px.
- Código, nombres y docs en inglés; textos de interfaz en español.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] El test de contraste pasa para todas las parejas de colores de Cajetin con AA — test.
- [ ] Ninguna pantalla listada tiene campos sin etiqueta, botones sin nombre accesible, saltos de encabezado ni más de una `h1` — tests de HTML.
- [ ] Todo botón, enlace de fila y casilla mide al menos 44 px en móvil y todo elemento interactivo muestra foco visible — comprobación en el CSS y en navegador, descrita en el plan.
- [ ] Con `prefers-reduced-motion: reduce` no hay transiciones ni animaciones — comprobación en el CSS y test del CSS.
- [ ] Ninguna pantalla tiene desbordamiento horizontal a 390 px — comprobación en navegador de todas las pantallas, anotada en el plan.
- [ ] El recorrido por teclado completa las acciones principales de cada pantalla — comprobación en navegador, anotada en el plan.
- [ ] La lista de diferencias con el lienzo está en el plan, con cada diferencia corregida o enviada a otro sprint — revisión del plan.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
scripts/verify.sh
```

- Probar a mano con base temporal: recorrer con teclado el alta, el restablecer, Conectar y el hub; redimensionar a 390 px.

## Riesgos y límites

- Qué podría romperse: estilos de componentes compartidos que muchas pantallas usan; un cambio de color o tamaño se nota en todas.
- No tocar: contratos MCP, eventos, dominio.
- Migraciones o cambios de API pública: no.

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
- Inicio: 2026-12-17T14:17:04+01:00
- Rama: sprint/sprint-010-f8b-accesibilidad-y-revision-de-diseno
- PR: PR 34
- Fin: 2026-12-17T14:42:38+01:00

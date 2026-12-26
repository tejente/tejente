---
id: SPRINT-104
title: "Network home as a grid menu instead of the top section bar"
slug: network-menu-grid
status: done
priority: 30
created_at: 2026-12-23
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [web, navigation, ux]
---

# SPRINT-104 — Network home as a grid menu instead of the top section bar

## Objetivo

A member who opens a network lands on a grid menu with icons that leads to every section they may use, and
inside any section the header has a grid icon that brings them back to it; the top section bar and the
mobile bottom bar are gone.

## Contexto

- Case `case_7a445a12-f2e5-4c04-afd3-28c6940dc862`, planning work `work_f22f9a73-f39c-4e59-ae75-ad993b040d82`.
  Code read at `dev` 2b7ca40.
- Design: canvas "Tejente: rediseño para miembros", screen "Variante · Menú en cuadrícula con todas las
  secciones de Tejente" (`MenuGrid`), https://claude.ai/artifact/4DrJ7mgsQrVxjY4wcXpGMj. Its `.dc.html` files
  do not open from disk; the texts and the order needed are in this file, the look is the current `cj-*` style.
- Today `Layouts.net` (`apps/tejente_web/lib/tejente_web/components/layouts.ex`) draws brand, network name,
  the four sections (Conectar · Decidir · Actividad · Explorar) and the avatar; at phone width the sections
  become a bottom bar. 52 LiveViews use it. `/n/:network` is `InboxLive` (Decidir).
- Sections that exist and where they are reached from today: Hoy (`/today`, only from Decidir), Fichas
  (`/claims`), Documentos, Trabajo, Casos, Skills, Entidades, Punteros, Secretos (the row "Also in this
  network" of `AskLive`), Aportar (`/contribute`), Administrar (`/admin`, network admins) and Ajustes de la red
  (`/settings/network`, network admins).
- Permissions already checked: `Net.can?(socket, :skill_read | :entity_read | :pointer_read)` in `AskLive`;
  `admin` assign of `NetScope` for the administration. Counters already in `NetScope`: `inbox_count`,
  `documents_count`, `work_count`. `TodayLive` already reads what waits for the person.
- Language: `TejenteWeb.Locale.choose/2` and `POST /language` (`LanguageController`) already save the choice
  in the account or the session and go back to where the person came from. Supported languages are
  configuration: `config :tejente_web, locales: ["en", "es"]`.
- Requirement UX1 in `tejente/docs/SPEC.md` ("the network home is Decidir") changes with this sprint.

## Alcance

### Dentro

- New LiveView for the grid menu at `/n/:network` (in the `:network` live_session), in this order:
  - a greeting with the member's name and one line that says how many items wait in Decidir and in Hoy;
  - a search box "Ask what the network knows" that leads to `/n/:network/explore?q=…`;
  - group "Your day": four large tiles with icon — Hoy (with its count), Decidir (with `inbox_count`, and a
    warning mark when an item escalates within one day), Conectar, Actividad;
  - group "What the network knows": medium tiles with icon and one-line description — Fichas, Documentos
    (with `documents_count`), Trabajo (with `work_count`), Casos, Skills (only with `:skill_read`), Entidades
    (only with `:entity_read`), Punteros (only with `:pointer_read`), Secretos, Aportar;
  - group "Administration", only when `admin`: Administrar la red and Ajustes de la red.
- Decidir moves to `/n/:network/decide`. Every link, redirect and `push_navigate` that means Decidir points
  there: `LegacyRedirectController.decide` (old `/inbox`), `TodayLive.where/2` for `:decide` and
  `:access_request`, `ActivityLive` (line ~315), `ContributeLive` ("See what is pending"), `InboxLive`'s own
  `here/2` and its welcome redirect. Links that mean "the network" (`NetworksLive` "Enter", `NetScope :admin`
  refusal, `WelcomeLive`, `WelcomeAgentLive`, `SetupController`, `NetworkWelcome`) keep `/n/:network`, which
  is now the menu. The welcome redirect for a network still in onboarding moves from `InboxLive` to the menu.
- New `Layouts.net` header: brand · network name (to `/networks?todas=1`) · grid icon button to
  `/n/:network` (`aria-current="page"` on the menu, label "Go to the menu") · on section screens, the section
  name (and the Decidir count when it is Decidir) · language dropdown · avatar. The `active` attribute names
  the section (`:menu`, `:decide`, `:connect`, `:activity`, `:explore`, `:today`, `:claims`, `:documents`,
  `:work`, `:cases`, `:skills`, `:entities`, `:pointers`, `:secrets`, `:contribute`, `:admin`) and every
  screen passes the one it is.
- Language dropdown in the header: a button "Language / <current>" that opens a menu with the supported
  locales (`Locale.options/0`), the current one checked; choosing one posts to `/language` with the current
  path as the way back. Works with the keyboard and closes with Escape or a click outside.
- Remove the section bar and the mobile bottom bar; at phone width the header keeps brand, grid icon, language
  and avatar on one row (network name may wrap below).
- Remove the row "Also in this network" from `AskLive`; keep "See all claims, with filters".
- Gettext: every new text in English in code, with its Spanish translation in
  `priv/gettext/es/LC_MESSAGES/default.po`.
- Docs: amend UX1 in `tejente/docs/SPEC.md` (network home = grid menu; Decidir at `/decide`) and add the
  requirements of the menu, the grid icon and the language dropdown with the next free ids; update
  `docs/SPEC_INDEX.md` if it lists them.

### Fuera

- Counts for Fichas, Casos, Skills, Entidades, Punteros, Secretos, Conectar and Actividad (decided: only the
  counts that already exist, plus Hoy).
- New languages beyond the configured ones, and translating anything outside this sprint's texts.
- Redesigning the content of any section screen.
- Changing domain behaviour, MCP tools or data.

## Plan de implementación

1. Tests first (red): rewrite `test/tejente_web/live/shell_live_test.exs` for the new requirements (menu at
   `/n/:network`, tiles and their visibility, grid icon and section name in the header, no section bar, old
   `/inbox` → `/decide`, Decidir at `/decide`, language dropdown) and adjust the tests that reach Decidir at
   `/n/:network` or look for the "Also in this network" row (`inbox_live_test`, `connect_live_test`,
   `pointers_live_test`, `skills_live_test`, `entities_live_test`, `accessibility_test`, `contrast_test`).
2. Router: `/n/:network` → the menu LiveView, `/n/:network/decide` → `InboxLive`; legacy redirect to
   `/decide`.
3. The menu LiveView, with the tiles above and the counters from `NetScope`/`Net` and the read `TodayLive`
   already uses for Hoy.
4. `Layouts.net`: new header, grid icon, section name, language dropdown; remove `section/1`, the nav and the
   bottom-bar CSS; update `active` in every screen.
5. Repoint the Decidir links listed in "Dentro"; move the welcome redirect to the menu.
6. Remove the "Also in this network" row of `AskLive`.
7. CSS in `assets/css/app.css` with the existing `cj-*` tokens: tiles (2 px border, no radius, no shadow),
   icon cell, grid that wraps, dropdown, phone width.
8. Gettext Spanish strings; SPEC and SPEC_INDEX.

## Decisiones ya tomadas

- Ricardo, 2026-12-23 (chat): replace the top section bar with the grid menu of the canvas, with every section
  of the app; the grid icon sits right after the network name; the language selector is a dropdown like the
  network one.
- Ricardo, 2026-12-23, accepting these recommendations: the menu is `/n/:network` and Decidir moves to
  `/n/:network/decide`; the mobile bottom bar is removed; tiles show only the counts that exist (Decidir,
  Documentos, Trabajo) plus Hoy; the language dropdown goes in this sprint and reuses `POST /language`; the
  "Also in this network" row of Explorar is removed; one sprint, reviewed by a person before merging.
- Settled while planning: tiles of sections the member may not use are not drawn (not disabled); Aportar
  stays as a tile for people without an agent; icons are inline SVG with `aria-hidden`, the tile's text is
  its accessible name.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A member opening `/n/:network` sees the grid menu with the greeting, the search box and the groups in the
  order above — LiveView test in `shell_live_test.exs`.
- [ ] Skills, Entidades and Punteros tiles appear only with their capability, and the Administration group
  only for a network admin — LiveView tests with a member with the capabilities, a member without them and a
  network admin.
- [ ] Decidir, Documentos, Trabajo and Hoy tiles show their counts, and a member with nothing pending sees no
  count on Decidir — LiveView test.
- [ ] Decidir answers at `/n/:network/decide`, and `/n/:network/inbox` redirects there — controller/LiveView
  tests.
- [ ] Every section screen shows the grid icon linking to `/n/:network`, its section name, and no section bar;
  the menu marks the grid icon with `aria-current="page"` — LiveView tests over the sections.
- [ ] The search box of the menu leads to Explorar with the question — LiveView test.
- [ ] The language dropdown lists the configured locales with the current one checked, and choosing English
  then Spanish changes the page language and comes back to the same path — test through `/language`.
- [ ] A network still in onboarding sends its admin from `/n/:network` to `/welcome`, as Decidir did —
  LiveView test.
- [ ] `AskLive` has no "Also in this network" row — LiveView test.
- [ ] Every new text is extracted and translated to Spanish — the `mix gettext.check` step of
  `scripts/verify.sh` passes.
- [ ] `scripts/verify.sh` is green — real output in the PR.
- [ ] The person who reviews the PR compares the menu, a section screen and the 390 px view with the canvas —
  screenshots in the PR description.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test
scripts/verify.sh
```

And by hand, with the development server:

- Open a network as a member and as a network admin: the menu, each tile, the grid icon from a section, the
  language dropdown with the keyboard; the same at 390 px wide.
- Expected result: matches the canvas screen `MenuGrid`; no section bar anywhere.

## Riesgos y límites

- What could break: links that still point to `/n/:network` meaning Decidir (notifications or mails that build
  the address). Search the web app for `"/n/#{` without a sub-path and check each one.
- Fewer clicks lost: changing section now goes through the menu; the grid icon must be on every network
  screen.
- What must not be touched: domain use cases, MCP tools and schemas, migrations.
- Migrations, schema or public API changes: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-23 (in parallel to SPRINT-095, by the user's request)
- Branch: sprint/sprint-104-network-menu-grid
- Worktree: ../tejente-SPRINT-104
- Executor agent: sprint-executor (sonnet)
- PR: https://github.com/tejente/tejente/pull/47
- CI: green on 0e715d5 (architecture, test, web-test 1/2, install-smoke, commitlint)
- Review: sprint-reviewer approved, no blockers; two findings fixed in 6c7a389
- Merge (commit): 04a684d (squash, merged by the user's request)
- End: 2026-12-23
- Notes / blockers: auto_merge false; merged after the user asked for it

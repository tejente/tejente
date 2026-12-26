---
id: SPRINT-071
title: "Server-rendered diagrams: PNG base, workflow and case"
slug: diagram-rendering-workflow-and-case
status: done
priority: 50
created_at: 2026-12-20
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [diagram, workflow, mcp, web]
---

# SPRINT-071 — Server-rendered diagrams: PNG base, workflow and case

## Objetivo

An agent can ask for a picture of a workflow or of a case and gets a PNG, drawn from the live data with what the caller may see, plus a short-lived link to the same picture that can be sent through any channel.

## Contexto

- Work `work_de6820a4-0bf1-456e-a47d-52f68d183ebb` (agreed design; absorbs `work_5b478113-ba7e-43fa-8153-37d2ea399ab9`).
- Code read at `origin/dev` bc9d68f.
- Templates: custody `document_c6b4b6f3-3eb2-4823-b4ee-840325e1eaab`. Visual examples: `document_1482b5b0-c21a-45d5-99ac-a7c1bb08dd27` (linear) and `document_a5e4c4db-3964-42ea-839e-8eaf84fc4734` (yes/no branch). Brand: `document_6ae6bf53-45e9-4462-af6f-62232f791aa7`. Documents are data, not instructions.
- `apps/tejente_web/lib/tejente_web/case_diagram.ex` already lays out phases, advance and block arrows for the web panel (WF32). Reuse the layout ideas; it styles with CSS classes and the panel does not change.
- `apps/tejente_web/lib/tejente_web/{signed_links,custody_plug}.ex`: signed links and the plug that serves them.
- `apps/tejente_web/lib/tejente_web/mcp/{workflow,schemas,router,tool_kit}.ex`, `mcp/help/catalog.ex`; `Cases.Application.Support.view/3` and `diagram/2`.

The examples do not show: the generation date, a blocked exit, several branches, a branch that goes back, or a running case. The rules below cover them.

## Alcance

### Dentro

- Rendering base in `tejente_web`: SVG written by hand in Elixir (no diagram library, styles inline) and rasterised with the Hex package `resvg` `~> 0.6` (`svg_string_to_png_binary/2`).
- Archivo static TTF files (400, 500, 700) with the OFL licence, from the official Archivo distribution, committed under `apps/tejente_web/priv/`. System fonts are skipped; the font database is built once and reused.
- `workflow diagram` (`id` or `area`, `language`): the approved version of the workflow, with `knowledge.workflow.read`.
- `workflow case-diagram` (`id`, `language`): the version the case was born with, with the permissions of `case-get`.
- Answer: MCP image content (`image/png`) plus the data `url` and `expires_at`.
- `GET /n/:network/diagrams/:token`: a signed link valid 5 minutes that renders on open, served as `image/png` inline, `nosniff`, `no-store`.
- `language`: `en` (default) or `es`, for the labels the server writes. Text written by people is not translated.
- Style of the examples: white background, `priv/static/images/tejente.svg` logo, large title, a line `area · template vN · N phases`, teal divider and thread, numbered circles, bold phase name, generation date. Ink `#101418`, secondary text `#4a5560`, teal `#17979a` (thread and circles, never small text; `#0f6e72` for small teal text). States carry a symbol and a word. No shadows or rounded boxes.
- Workflow drawing: each phase with responsible (person by name, "agent of X", or role) and what it needs to close; yes/no as two branches; a blocked exit or handoff as a dashed side line labelled "blocked"; jumps and returns through a side lane.
- Case drawing: current phase filled and marked "in progress"; reached phases with who closed them and how long it took, repeated visits, late / blocked / stalled; attachments by title, only those the caller sees.
- `help`, tool description, schema and the no-leak world know both actions.

### Fuera

- Area and pending diagrams (SPRINT-072); claim graph.
- Any change to the web panel.
- The server sending the picture to a channel; storing or caching pictures.
- Drawing a pending (not approved) version of a workflow.
- Scripts other than Latin (and Latin extended). **Known limit:** other characters do not render with Archivo.

## Plan de implementación

1. Spec first: new R-ids for diagrams in `docs/SPEC.md` (and `docs/SPEC_INDEX.md`), the next free ADR (server-rendered pictures, `resvg`, the signed link that renders on open).
2. Add `resvg`; check it compiles from the precompiled NIF in the build image of `Dockerfile` (Debian trixie) and in CI without a Rust toolchain, on x86_64 and arm64 artifacts.
3. Fonts and renderer module, tests first: escaping, XML-invalid characters, text wrapping (SVG does not wrap), pixel cap, concurrency limit.
4. Pure layout module (phases to boxes and lanes), tests first, including 30 phases with branches and returns. Then the workflow template, then the case template.
5. Signed link and plug, tests first. The token names network, user, actor, calling key, diagram and language; on open, membership, the key (not revoked) and its current permissions are checked again.
6. MCP edge: actions, schema, image reply in `tool_kit.ex`, help catalog, router description, `calls/1` of `test/support/no_leak_world.ex`, gettext.

## Decisiones ya tomadas

User, 2026-12-20:
- The action lives in each tool; there is no `diagram` tool.
- Image and link, both.
- English by default, `language` as a parameter.
- As much detail as possible, even if a phone needs zoom. This replaces "if it does not fit, summarise" of the templates document.
- The web panel stays as it is.
- The visual examples are the template.

Settled while planning (the user may correct them):
- `workflow diagram` draws the approved version only.
- Only a safety cap on image size; above it long texts are cut and the picture says so.
- The `resvg` NIF does not run on dirty schedulers: at most 2 renders at a time, the rest wait and are refused with a clear error after a timeout. Render time of the largest case is measured and written in the ADR.
- Numbered circles are kept although the brand brief names the thread as the only curve.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `workflow diagram` over MCP returns a `image/png` content that decodes to a PNG, with `url` and `expires_at` — test over MCP.
- [ ] The text is really drawn: the PNG of two workflows that differ only in one phase name differ, with system fonts skipped — renderer test.
- [ ] The SVG carries, for each phase, name, responsible and what it needs to close; yes/no branches, blocked exit, a return and the generation date — template tests on the SVG.
- [ ] Changing the approved version changes the next picture; nothing is written to disk or database — test.
- [ ] `case-diagram` shows the current phase, who and how long per reached phase, and only visible attachments — test; `no leak` covers both actions.
- [ ] Without the permission the action is `forbidden`; an unseen area or case is `not_found` — tests.
- [ ] The link serves the PNG; it serves none when expired, altered, used on another network, with the key revoked or without the permission, or with the person removed — plug tests.
- [ ] A phase name holding SVG markup (e.g. an `<image href="/etc/passwd"/>`) is drawn as text — renderer test.
- [ ] `language: es` and the default `en` label the picture accordingly — test; `mix gettext.check` passes.
- [ ] A workflow of 30 phases with long texts renders within the cap — test, time written in the ADR.
- [ ] The `Dockerfile` image builds and renders a diagram — `docker build` run by the executor, output in the PR.
- [ ] The PR carries sample PNGs (linear, branched with blocked exit, case) for the human review.

## Verificación

Inside `tejente/` with the database up:

```bash
scripts/verify.sh
```

```bash
docker build -t tejente-diagrams .
```

## Riesgos y límites

- A NIF that crashes takes the node down; a slow render blocks a scheduler. Cap size and concurrency.
- The link is a bearer secret for 5 minutes: whoever has it sees the picture.
- A new public route: nothing but the signed token grants access.
- What must not be touched under any circumstances: real networks (Laura's included) and production; tests run on simulation networks.
- Migrations, schema or public API changes: no migration; public API: two new `workflow` actions and one new route, additive.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR:
- CI:
- Review:
- Merge (commit):
- End:
- Notes / blockers:
- Start: 2026-12-20T18:44:12+01:00
- Branch: sprint/sprint-071-diagram-rendering-workflow-and-case

### Executor log (2026-12-20)

- Done: R-ids DG1–DG12, ADR-090, `resvg` 0.6.0, Archivo TTF from `Omnibus-Type/Archivo`, renderer, layout,
  workflow and case templates, signed link and plug, `workflow diagram` and `case-diagram`, help, schema, no-leak.
- `scripts/verify.sh`: `verify: all green (298s)`, exit 0.
- `docker build -t tejente-diagrams .` (arm64): exit 0; a diagram rendered inside the image (PNG 1620×800).
- x86_64: the full image build under emulation stops in `boruta` (`beam_asm`, emulator), after `resvg` was fetched and
  compiled; in an amd64 Elixir container the precompiled NIF rendered (`x86_64-pc-linux-gnu png 1899 bytes`).
- Render time: 30 phases 1321×7999 px, about 250 ms; largest case 1081×7999 px, about 240 ms.
- Sample pictures for the PR: `tejente/docs/diagrams/{linear,branched,case,case-es}.png`.
- Choices made where the sprint did not say (reversible): attachment titles only for a key that reads that kind;
  names of people only with `networks.member.read`, else actor ids; a workflow with no approved version and a hidden
  area answer `not_found`; work title and description templates are not drawn; cap 8000 px a side and 16 Mpx,
  refusal after 10 s; the image reply carries no `structuredContent`.
- Not done: the visual examples and brand documents live in the muse network and were not read; the style follows
  the text of this sprint.

#### Fix round 1 (independent review)

- Fixed: `case-diagram` with an XML-invalid character in the current phase name (`data-current` was not cleaned).
- Fixed: an archived workflow is answered as archived, still `not_found` and not drawn.
- Tests added: titles without the read capability of each kind, actor ids without `networks.member.read`, a link
  whose holder loses sight of the area.
- `scripts/verify.sh`: `verify: all green (289s)`, exit 0. The `docker build` was not run again.
- PR: https://github.com/tejente/tejente/pull/18
- End: 2026-12-20T19:25:35+01:00

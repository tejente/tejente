---
id: SPRINT-145
title: See on the web what a work waits for
slug: waiting-works-on-the-web
status: done
priority: 41
created_at: 2026-12-28
depends_on: [SPRINT-144]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: S
tags: [work, web]
---

# SPRINT-145 — See on the web what a work waits for

## Objetivo

A person who looks at the works of the network tells at a glance which ones cannot start yet, opens one to read what it waits for, and does not start it by mistake.

## Contexto

Case `case_eae05a2c-1eb3-49cc-b120-8b555ab6c565`, planning work `work_ded289ae-3b49-4fa7-be30-912c3b319613`. Code read at `dev` a0f9e2d, not run. SPRINT-144 brings the dependencies, `waiting`, `waitingOnHidden`, `dependents` and `startAnyway`.

- The screens are `/n/:network/work` (list and board) and `/n/:network/work/:id` (`work_live.ex`), with WK13 to WK15.
- After SPRINT-144 a person on the web starts a waiting work with no notice.
- SPRINT-138 adds the section "Notes" to the same page.

## Alcance

### Dentro

- **List and board**: a mark "Waiting" on the works that wait, in words and not only by colour.
- **The page of a work**: what it waits for, with title, state and link; which ones ended `rejected` or `obsolete`, saying that somebody has to decide; and the works that depend on it. Of a hidden one, only "Something you cannot see".
- **Starting a waiting work** asks for confirmation, saying what it waits for, from every place of the web that starts one. If it became free meanwhile, it just starts.
- The page and the lists refresh by themselves when a dependency ends or changes.
- Texts in English and Spanish. `docs/SPEC.md` (the next free WK ids) and its index.

### Fuera

- Adding or taking off dependencies on the web: it is done from the agent.
- A diagram of dependencies, and a filter by waiting on the web.
- Any change in the rules of SPRINT-144.

## Plan de implementación

Tests first in each step.

1. The mark in the list and the board.
2. The sections of the page.
3. The confirmation, wherever a work is started.
4. Texts, docs, and captures for the pull request.

## Decisiones ya tomadas

- Ricardo, 2026-12-28 (chat), accepting the recommendations: the mark in list and board, what it waits for and what depends on it in the page, confirmation to start, changes only from the agent, and a person reviews before merging.
- Settled while planning, not asked:
  - A section with nothing to show does not appear.
  - The confirmation is asked by the server, not only drawn: a screen left open does not start a waiting work without it.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A waiting work has the mark in list and board, and loses it without reloading when its last dependency is done — LiveView tests.
- [x] The page shows what it waits for and what depends on it, with links; a stuck one says so; a work with none shows no section — LiveView tests.
- [x] Of a hidden dependency the HTML has no title, id, area or number — test over the whole page.
- [x] Starting a waiting work asks first; confirming starts it and the history says so; cancelling leaves it as it was; an old screen is asked too — LiveView tests.
- [x] On a suspended network it is read only, and who may not change the work sees no button — LiveView tests.
- [x] In `en` and `es`, usable at 390 px and by keyboard — tests, with AX2 passing.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, before the merge: Ricardo looks at the captures, desktop and phone, of the list, the board, a page that waits for two, one stuck, one with something hidden, and the confirmation.
- Every test creates its own network; never the one of Laura.

## Riesgos y límites

- What could break: the page of a work, shared with SPRINT-138.
- What must not be touched: who may use each button (WK15).
- Migrations: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: ../tejente-work-notes-to-who-knows
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-138 to 147, `feat/work-notes-to-who-knows` to `dev`
- CI: not run
- Review: sprint-reviewer: no blocker; lesser findings (texts, an old Start button that resumed a blocked work, focus, long titles, missing tests) closed in b67d5c0 and 65794f7
- Merge (commit): none
- Notes / blockers: local tests with --stale; not run: S3, CI, scripts/verify.sh as a whole, a real browser until the captures at the end of the chain. Known limits: a renamed dependency is not refreshed by itself; a work blocked in the instant between reading and starting is still resumed. Pending before the merge: Ricardo looks at the captures.
- Start: 2026-12-28T17:57:15+01:00
- Branch: feat/work-notes-to-who-knows
- End: 2026-12-28T18:42:42+01:00

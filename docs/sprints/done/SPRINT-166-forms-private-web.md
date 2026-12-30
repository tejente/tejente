---
id: SPRINT-166
title: Fill in a form on the web, and a page to manage its submissions
slug: forms-private-web
status: done
priority: 39
created_at: 2026-12-29
depends_on: [SPRINT-165]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [forms, web]
---

# SPRINT-166 — Fill in a form on the web, and a page to manage its submissions

## Objetivo

A member fills in a form at a fixed address without an agent and without seeing its area, and who manages the area sees and clears its submissions on a small page.

## Contexto

Case `case_eebddf46-9e9c-45eb-9e5a-c93f2bd9fe19`, planning work `work_8ea9beb0-6a6b-4fbb-8f00-6922d88bd46a`. Code read at `dev` 7dc2882, not run. SPRINT-165 brings the forms, their bag and the use cases.

- `NetScope` turns the session into the member of the network and sends anybody else away. Screens ask `Net` for the capability; a member who does not see an area gets nothing of it.
- `documents_live.ex` and `cases_live.ex` are the pattern of a list with filters and a detail.
- Decisions to respect: ADR-071 (no leak) and the light theme only.

## Alcance

### Dentro

- **`/n/:network/forms/:id`**: the page of a published form, for any signed-in member of the network, also one who does not see the area. It shows the name, the description and the fields, and nothing else: not the area, not other submissions.
- **Sending** says it was received, with a reference, and offers to send another. The submission says which member sent it, by the web.
- **Errors** are shown beside each field and what was written stays. A double click or a repeated request leaves one submission.
- **If the version changes** while somebody fills it in, the page says so, shows the new fields and keeps what still fits.
- **A form that is a draft, paused, archived or does not exist**: the same page, saying it takes nothing now.
- **Management, in the area's forms page** (`/n/:network/forms`): for who decides in an area, its forms with state and how many wait; the bag with filters by state, date and origin; a submission with its data, version and origin; mark as done, spam, delete, pause and resume, with a confirmation for spam and delete.
- **Forms to fill in**, on the same page and for every member: those `list` gives them, with name and description, and the way in. `hidden` ones are reached only by their address.
- **Address to share**: shown with a button to copy it. `form get` also gives it.
- Submitted text is always shown as text: no link, image or format is made of it.
- On the management page, the visibility and the daily limit, with how many came today.
- Entry in the menu only for who has some form to fill in or manage. Texts in English and Spanish. `docs/SPEC.md`, its index and captures.

### Fuera

- Creating, editing or publishing the first version of a form on the web: the agent does it. Resuming a paused one is on the page.
- Cases (SPRINT-167) and people who are not members (SPRINT-168).

## Plan de implementación

Tests first in each step.

1. The use case of reading and submitting for a member who does not see the area, with an authority that reaches that form only.
2. The page to fill in, with a component by type of field that SPRINT-168 can use.
3. The management page.
4. Texts, docs and captures.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (document `document_69a7574f-6a26-4e23-a096-3121d3340a19` and chat): any member with the address may fill it in without seeing the area and gets only the confirmation; the private address is fixed; the management page is small, and creating and editing are the agent's.
- Settled while planning, not asked:
  - The private address is made of the id of the form, with no token and nothing to create or revoke: pausing or archiving closes it.
  - The page follows the visibility of the form: a member learns of a form that is not listed to them only by its address.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A member who does not see the area sends a submission and reads nothing of the area, by the page, the socket or its errors — LiveView test, `no leak`. Evidence: `forms_live_test` FM27 no leak and FM27 the same page for a closed and a missing form, `forms_page_test` FM22.
- [x] Somebody who is not signed in goes to sign in and comes back to the form; a member of another network gets nothing — tests. Evidence: `forms_live_test` FM31, also after a temporary password.
- [x] Every type of field is filled in, refused and corrected without losing the rest — tests. Evidence: `forms_live_test` FM27 every type.
- [x] Publishing another version with the page open warns and keeps what fits; pausing it refuses the send and says so — tests. Evidence: `forms_live_test` FM28, `forms_page_test` FM23.
- [x] Sending twice at once leaves one submission — test. Evidence: `forms_live_test` FM27 sending twice and from two pages; at once with real connections, `postgres/forms_test` FM11.
- [x] A member sees in the list the forms they may, and no bag, unless they decide in the area — tests. Evidence: `forms_live_test` FM29 (list and visibility), `forms_page_test` FM24.
- [x] Each button shows only to who may, and its event is refused to who may not or stopped being able to with the page open — tests. Evidence: `forms_live_test` FM29, also filtering, opening a row and sending again after losing the role or the membership.
- [x] HTML and addresses in submitted data come out as text — test. Evidence: `forms_live_test` FM30.
- [x] In `en` and `es`, usable at 390 px and by keyboard — tests, with AX2 passing. Evidence: `forms_live_test` FM34, `screens_accessibility_test` AX2 FM34, `contrast_test`; the captures are taken at the end of the chain.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.
- By hand, before the merge: Ricardo looks at the captures, desktop and phone, of the form, its errors, the confirmation, the bag and a submission.

## Riesgos y límites

- What could break: the menu of the network.
- What must not be touched: what a member sees of an area.
- Known limit: whoever has the address and is a member can send until the form is paused.
- Migrations: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Worktree: `../tejente-forms`
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-165 to SPRINT-168, from the branch `feat/forms`
- CI: not run
- Review: sprint-reviewer: one blocker in the code (the bag was read with the permissions of when the page opened), fixed in one round and checked by the orchestrator: 46 and 84 passed
- Merge (commit): none
- Notes / blockers: Run with `mix test --stale` before the fixes: core 3881, networks 324, accounts 250 and web 2698 passed; after them, the affected files. Decisions: a paused form with a draft is not resumed from the page, since that would publish a draft nobody saw there; the privacy text is shown to who fills it in; `1.000` in Spanish and `1,000` in English are refused instead of guessed; the way back after signing in is kept only for the addresses of forms. For the person: in an open area every member may write, so a `hidden` form there is listed to all of them (FM14). An address `?form=%FF` is refused by Plug with 400. Not run: `scripts/verify.sh` whole, S3, `outbox_e2e`, CI
- Start: 2026-12-30T12:14:28+01:00
- Branch: feat/forms
- End: 2026-12-30T13:12:14+01:00

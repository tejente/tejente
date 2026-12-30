---
id: SPRINT-167
title: A submission becomes a case of the workflow of its area
slug: submission-becomes-a-case
status: running
priority: 38
created_at: 2026-12-29
depends_on: [SPRINT-166]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [forms, workflow]
---

# SPRINT-167 — A submission becomes a case of the workflow of its area

## Objetivo

A form says where its submissions go, and each one opens a case with its data beside the first work, without copying them.

## Contexto

Case `case_eebddf46-9e9c-45eb-9e5a-c93f2bd9fe19`, planning work `work_8ea9beb0-6a6b-4fbb-8f00-6922d88bd46a`. Code read at `dev` 7dc2882, not run. SPRINT-165 brings forms and submissions, 166 their pages.

- `Cases.Application.Start` needs a member who writes in the area, and makes them the author of the case. `Support.open_phase/7` copies the name of the case into the title and description of the work, and from there it goes to handoffs and mails.
- `Notify` tells nobody when who opens the case is also the responsible (`:self`), and counts the handoffs of a member against `handoff_per_hour` (30). `Notify.run/6` with `:network` sends in the name of the network, as for what an external system closed (ADR-143).
- `ExternalSystems.Application.Notice` composes the case when it is sent (ADR-142).
- Only the `workflow` tool starts cases today; no screen does.

## Alcance

### Dentro

- **Destination**, part of the version of a form: the workflow of the same area or none; the prefix of the name; up to 10 highlighted fields; and whether the submission completes the first phase. Checked on `publish`.
- **On each submission** of a form with a destination, by agent or web, a case opens on the approved version of the workflow. The submission is stored first, on its own: if the case cannot be opened it stays in the bag with the reason, and `submission-process` or the page tries again. One submission opens one case at most.
- **Name**: prefix and a code of 6 characters that is not in sequence, unique in the form. For who is signed in it may add one field of type option, number or date. Never free text, e-mail or phone.
- **The network opens the case.** The responsible is always told and nobody's limit is spent. The case says it came by a form and the submission says who sent it; the sender gets no right over the case nor notices of it.
- **Completing the first phase**: refused on `publish` when that phase needs approval, asks a question or is of an external system. If the workflow changed since, the submission waits with the reason.
- **Data beside the work**: `work get`, `case-get` and their pages show the highlighted fields of the submission and a link to it, only to who may read it, read each time and marked as data from outside. Nothing is copied to the case, the work, a handoff or a mail. `submission-delete` therefore takes them away everywhere, and the case stays.
- **Who reads the submission of a case**: who decides in the area, and whoever has a work of that case (assignee, or holder of the role of its phase) while it is open. The rest of who sees the case is told that it came by a form, and nothing of its data.
- **`case-start`** on a workflow whose area has a published form with that destination is refused and names the form and `form submit`. With the form paused, archived or without destination it works as today.
- **External systems** that are told of the case get the submission whole, marked as data from outside. `update` and `publish` warn, when the workflow tells any, that what was sent cannot be deleted there.
- **Spam**: one or several, showing first the list; it cancels their cases only when nobody has started or changed them, and says which were left.
- A copy of a form into another area has no destination.
- The network skill says that collecting data again and again is a form, in the core of the release (ADR-084). `help`, `calls/1`, `docs/SPEC.md`, its index, `docs/CONTEXT_MAP.md`, the page for who receives the notices and the next free ADR.

### Fuera

- Workflows of other areas, routing by value, a dry run, adding data to an open case, and any new action of `workflow`.

## Plan de implementación

Tests first in each step.

1. Destination in the version and its checks.
2. Opening a case by the network, with its first phase completed or not, and how an earlier release reads it.
3. The data beside the work and the case, and their deletion.
4. `case-start`, the notices of external systems and spam with cases.
5. Pages, skill, docs and captures.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (document `document_69a7574f-6a26-4e23-a096-3121d3340a19` and chat): same area only; automatic name, with option, number or date at most; fields read and never copied; the first phase is not completed unless declared, and never with approval or a question; `case-start` is refused when there is a published form; external systems get the submission, with a warning; the network is the author.
- Settled while planning, not asked:
  - `case-start` works while the form is paused: otherwise pausing it because of spam would stop the workflow.
  - The network opens the case for every origin, not only for the open one: a member who does not see the area cannot be its author.
  - Who does the work has to read the data although they do not decide in the area; nobody else who sees the area does.
  - The code has 6 characters instead of the 4 of the example, so that it does not repeat.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] A submission by agent and one by the web open a case with its first work, and the responsible gets the handoff also when they sent it — tests.
- [ ] 40 submissions in an hour send their 40 handoffs — test.
- [ ] If the workflow is archived, or nobody can do its first phase, the submission stays with the reason and a later try opens the case; two tries at once open one — tests with two connections.
- [ ] No text of the submission is in the case, its works, events, handoffs or mails, and after deleting it no answer or page shows it — test that looks for the text in all the tables.
- [ ] `publish` refuses to complete a phase with approval, a question or an external system, and a workflow of another area — tests.
- [ ] With the option, the case is born on the second phase, or ended when there is one — tests.
- [ ] `case-start` is refused with the published form and works with it paused, archived or without destination — tests.
- [ ] A system that is told of the case gets the submission marked; after deleting it, a notice sent later has no content of it — test over the bytes.
- [ ] Marking spam leaves alone the cases somebody touched — test.
- [ ] Who sees the case without having a work of it nor deciding gets no field of the submission, by tool, page or search; who has the work gets it until it is closed — tests, `no leak`.
- [ ] The release before reads the cases and works opened by the network without failing — test over the stored data.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- Every test creates its own network; never the one of Laura.
- By hand, before the merge: Ricardo looks at the captures of a case and a work that came by a form, and runs one from the page to the end in a test network.

## Riesgos y límites

- What could break: `case-start`, closing the first phase, the notices of external systems, and whatever takes the author of a case for a member.
- What must not be touched: who may close or approve a phase.
- Known limit: what an external system received cannot be deleted there.
- Migrations: yes, expand only.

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
- Start: 2026-12-30T13:12:15+01:00
- Branch: feat/forms

---
id: SPRINT-126
title: Own titles and templates, final summary and leaving from the mail of a workflow
slug: workflow-mail-templates
status: done
priority: 86
created_at: 2026-12-25
depends_on: [SPRINT-125]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [workflows, mail, templates]
---

# SPRINT-126 — Own titles and templates, final summary and leaving from the mail of a workflow

## Objetivo

Each person decides how the mail of each event reads, gets the whole story of a case when it ends, and can stop the mails from the mail itself.

## Contexto

Asked for by Ricardo on 2026-12-23 and 2026-12-25. Third of three sprints, over the subscriptions and the queue of SPRINT-125. Case `case_c83233b6-b514-40d3-a3bf-329f3fedb31b`, planning work `work_c1cecfb0-8baa-46b9-a511-0392871ee9ec`, custody document `document_176ca099-d82e-4b9b-9c96-56b5b7797d92` (its text is summed up here; no need to open it). Code read at `dev` e82873c; nothing was compiled or run. Paths are under `tejente/`.

- `Cases.Application.Get` already gives the phases of a case with who closed and approved them and how long they took, only with what the reader sees.
- `Mail.Smtp.Message` cleans control characters of the subject; Resend receives it as JSON.
- `/s/paste` (`SecretPasteController`) is the model of a public page: an empty `GET`, the token after `#`, and a `POST` that acts. `ListenToken` is the model of a signed token with a salt of its own.
- Mail scanners open the links of a mail, so a `GET` must not end anything.

## Alcance

### Dentro

- Each entry of `events` in `subscribe` and `subscription` takes an optional `title` (up to 200 characters) and `body` (up to 4,000), plain text with fields in double braces. Without them, the default text.
- Fields: `workflow.name`, `case.name`, `case.id`, `phase`, `phase.previous`, `work.title`, `work.state`, `work.outcome`, `assignee`, `actor`, `reason`, `area`, `link`, `date` and, only in `case.finished`, `summary`. A closed table says which ones each event has.
- A field that does not exist, or that the event does not have, is refused when saving, naming the field and the ones that can be used. One that is empty when sending (a block without assignee) is left blank.
- Fields are replaced once: a case named `{{reason}}` is shown as written. In HTML, everything is escaped, the text of the template too; only `link` becomes a link. The title is one line.
- An event with its own title or body goes in its own mail. The rest are still grouped.
- At most 30 mails per person, network and hour. Above that, what waits goes grouped in one default mail that says so: nothing is lost.
- `case.finished`: the summary of the case, made when sending with what the person sees then: phases, visits, who closed each, result, durations and total. The default mail includes it.
- A link in every mail to stop it. The page says which workflow it is and asks to confirm; only the `POST` ends the subscription. It needs no session, works while the subscription lives and does nothing else. A used, forged or unknown link gets the same answer.
- `help`: the table of events of SPRINT-125 gains the fields each one has, from the same table that validates them, with an example of a title, of a body and of a filter by phase, and says how to stop the mails.
- `docs/SPEC.md` (next free WF ids), `docs/SPEC_INDEX.md`, the ADR of SPRINT-125, texts in `en` and `es`.

### Fuera

- HTML, images, conditions or loops in a template. Templates shared by a network.
- Changing one's events or templates from the public page.
- The `List-Unsubscribe` header: the messages of `Mail` carry no headers of their own.
- Webhooks.

## Plan de implementación

1. Tests first, seen red: a pure module that checks and fills a template.
2. The two fields in the subscription and in the tool.
3. Sending: own mail or grouped, the hourly limit and the summary.
4. The token, the public page and its route, with the headers and the filter of parameters `/s` has.
5. `help`, docs and a run in simulation with the console mail.

## Decisiones ya tomadas

- Ricardo, 2026-12-23: title and body with fields, checked when saving; the final mail carries the summary; leaving from the mail.
- Ricardo, 2026-12-25: what has its own title or template goes apart, so that an "URGENTE" is not hidden in a group; the default ones are grouped.
- Ricardo, 2026-12-25: never descriptions of works, nor the content of claims or documents. There is no field for them.
- Settled when planning: the link is not of a single use by itself; it stops working because the subscription is gone. It asks to confirm because of the scanners.
- Settled when planning: 30 mails per hour, so that a loop of an agent does not spend the mail quota of the network.
- `auto_merge: false`: Ricardo looks at the mails and the page.
- Ricardo, 2026-12-25: the help tells the agent every event and field there is, and a test keeps it so.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] With the title `URGENTE: {{case.name}} bloqueado en {{phase}}`, a block sends a mail with that title filled in, apart from the grouped one — test. Evidence: `mcp/workflow_mail_templates_test.exs` (WF50), `follows_test.exs` (WF50); simulation mail 2.
- [x] An unknown field and one of another event are refused when saving, naming the ones that can be used — tests. Evidence: `follows_test.exs` (WF49), `mcp/workflow_mail_templates_test.exs` (WF49).
- [x] A case name with braces, HTML or a line break appears as text and adds neither fields, tags nor headers — tests. Evidence: `mcp/workflow_mail_templates_test.exs` (WF54), `follow_templates_test.exs` (one pass); simulation, a case named with `<2027> {{reason}}`.
- [x] Ending a case sends the summary with its phases and durations, without what the person cannot see — test. Evidence: `follows_test.exs` (WF52: phases, visits, durations, only phase keys; nothing after losing the area), `mcp/workflow_mail_templates_test.exs` (WF52).
- [x] Mail 31 of an hour goes grouped and says so, and every event is told once — test. Evidence: `follows_test.exs` (WF51).
- [x] `GET` of the link ends nothing; `POST` ends it, and the next event sends nothing — tests. Evidence: `mcp/workflow_mail_templates_test.exs` (WF53), `follows_test.exs` (WF53).
- [x] A forged link, a used one and one of a deleted network get the same answer; a token of another kind is not taken — tests. Evidence: `mcp/workflow_mail_templates_test.exs` (WF53: forged, used, unknown, other salt, suspended, deleted, same status and body).
- [x] A subscription made in SPRINT-125, without templates, goes on as before — test. Evidence: `follows_test.exs` (WF50, an entry with no templates).
- [ ] The whole path in simulation, in a network made for it: three events, a filter by phase, own title for the block, final summary and leaving from the mail — the four mails and the page, as captures in the pull request.
- [x] `help` lists for each event exactly the fields the code accepts, and its examples are valid calls; adding a field without its text fails — `help_test.exs`. Evidence: `mcp/help_test.exs` (WF54 two tests; the existing test runs every example against the schema).

## Verificación

```bash
cd tejente
mix test --stale
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

## Riesgos y límites

- Whoever gets a forwarded mail can stop the subscription with its link. It reads nothing and the person can subscribe again.
- Changing `SECRET_KEY_BASE` breaks the links already sent; `unsubscribe` still works.
- Without PostgreSQL within reach, or if it would take local Docker, say that the simulation was not run; do not start Docker or OrbStack.
- Migrations, schema or public API changes: optional fields, and one public page. To go back, revert: check that the earlier release reads a stored subscription that has a template.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-26T03:04:32+01:00
- Branch: feat/sprint-122-to-126 (chain branch, local)
- Worktree: tejente-SPRINT-122-126
- Executor agent: sprint-executor
- PR: none (local chain)
- CI: pending; nothing was pushed
- Review:
- Merge (commit):
- End:
- Notes / blockers:

### Execution (executor, 2026-12-26)

- Commits: `feat(knowledge): own mail templates, hourly limit and final summary for followed workflows`, `feat(web): stop the mails of a workflow from the mail itself`, `feat(mcp): take a title and a body by event in workflow subscribe`, `test(mcp): keep own templates inside the no-leak world`, `docs: record the own templates and leaving from the mail of a workflow`, `fix(knowledge): classify the mail log in the entity purge inventory`.
- Checks (from `tejente/`, `TEJENTE_TEST_S3=off`, Postgres of the chain on 5436): `mix format --check-formatted`, `mix compile --warnings-as-errors`, `mix credo --strict` (no issues), `mix gettext.check`, `scripts/verify_boundaries.sh`, `MIX_ENV=test mix ddd.check_migrations` all passed.
- `mix test --stale`, first full run: shared 23, networks_contracts 1, accounts_contracts 1, event_bus 36 (2 excluded), accounts 249, knowledge_contracts 1, knowledge 2572 of 2573, networks 285, web 2298 (13 excluded). The failure was the purge inventory without the new table; fixed.
- `mix test --stale` after the fix: knowledge 2573 passed (126 excluded), web 2139 passed (13 excluded), the other apps no stale tests.
- Not run: `scripts/verify.sh` as a whole (no S3 server here, so the `:s3` tests did not run), `:timing` and `outbox_e2e` tests, CI.
- Red tests seen before the code: core, 32 of 52 failed (`follows_test.exs`, `follow_templates_test.exs`); web, 12 of 28 failed (`workflow_mail_templates_test.exs`, `help_test.exs`). The two tests of the carried suggestions (the two reads of `deliver`, one visibility check by subscription) were in the core red run.
- Three suggestions of the SPRINT-125 review: done (subject strips bidirectional overrides; what waits is read before the subscriptions; one visibility check by subscription), each with a test.

#### What a reviewer should look at

- Migration (not foreseen by the sprint, expand only): a new table `knowledge.workflow_mail_log`, one row by mail sent, so that the limit survives a restart and the end of a subscription. The earlier release ignores it, but does not purge it when a network is deleted.
- A stored subscription with templates and the earlier release: the struct has the same fields; `title` and `body` are two more keys of an entry, which its patterns ignore. Checked by reading its code, not by running it.
- The mail of each event kind is now counted apart in `follow_mails_per_run` (before, one by person).
- Above the limit, the grouped mail takes at most 100 events (`follow_items_per_mail`); the rest goes when the hour passes. Events not sent in 48 hours are dropped, as before.
- What a failed mail holds back: see fix round 1.
- Delivery stays at least once: a server that dies between sending and recording sends again, and that mail is not counted.

#### Simulation

- Dev app on `127.0.0.1:4126` with the console mail, own network `sim126-…` in the development database of the chain's Postgres, driven over MCP: three events, a phase filter on `case.advanced`, own title and body on `case.blocked`, four mails (advanced, blocked, advanced again, finished with summary), leaving from the link, and a later case that sent nothing. The server was stopped.
- Captures, uncommitted, in `.claude/sprint-126-shots/`: `mail-1-advanced.png`, `mail-2-blocked-own-title.png`, `mail-3-advanced-again.png`, `mail-4-finished-summary.png`, `page-1-confirm-desktop.png`, `page-2-confirm-phone.png`, `page-3-done-phone.png`, `page-4-used-link-phone.png`. Attaching them to a pull request is pending: there is none, so that criterion stays open.
- The captures were taken again after fix round 1: the label is `Flujo`, the dates say `UTC` and the HTML shows words for the link that stops the mails.

#### Fix round 1 (executor, 2026-12-26)

- Blocker, a mail that always fails starving the others: what waits is read never tried first, then by last try, then by age (SQL, in-memory store and `deliver`). Waiting for the hour is no longer marked as a try; the recipient query leaves out who waits for it, so they do not take the places of a run (the port `waiting_recipients` takes the window and the limit).
- Added beyond the order asked for, because the order alone does not cover a grouped mail: a mail takes only what was never tried or what failed together, so a grouped mail that fails is not joined by later events.
- Still held back: in the run in which a mail fails, everything else that person had waiting, until the next run. While a mail keeps failing, the events that were in it when it first failed (one with own text goes alone) are held with it and dropped 48 hours after they were queued. A mail server that refuses and one that is down look the same, so after an outage what was tried goes in the mails it was tried in. Also dropped at 48 hours: a backlog larger than 30 mails and one grouped mail of 100 events an hour, and what waits while no mail can be delivered.
- Index: `EXPLAIN` shows the partial index `(network_id, recipient, seq)` serving the filter, with a sort of one person's waiting rows. No new migration.
- Small fixes: titles and bodies also bounded to four bytes by allowed character; cleaned before they are checked and kept (`Template.clean`, shared with the mail); direct test of the visibility check of `Summary.of`; the text above the limit says that what fits comes and that what is not sent in 48 hours is dropped; `Flujo`, `UTC` after the dates (also in `{{date}}`) and words instead of the address for the stop link in HTML. WF45, WF49, WF51 and the amendment of ADR-125 say it.
- Red before the code: 7 of 60 in `follows_test.exs` and 3 of 11 in `workflow_mail_templates_test.exs`; with the final tests against the previous code, 12 of 292 in `follows_test.exs` and `contract_test.exs` (two of them only by the changed signature); without the visibility check, the `Summary.of` test fails.
- Pinned texts: no assertion removed or loosened. Added to `workflow_mail_templates_test.exs`; the existing contract test calls `waiting_recipients` with the two new arguments and expects the same.
- Checks: the named test files (knowledge 520 passed, web 58 passed), the tenant guard files (59 and 3 passed), `mix test --stale` (knowledge 2180 passed, 126 excluded; web 2245 passed, 13 excluded; no stale tests in the other apps), format, compile with warnings as errors, credo --strict, gettext.check, verify_boundaries and check_migrations all passed. Not run: `scripts/verify.sh` as a whole, `:s3`, `:timing`, `outbox_e2e`, CI.

#### Fix round 2 (executor, 2026-12-26)

- Key order: the summary test compares sorted keys. No other test added by the branch depends on the order of the keys of a map.
- The store contract of the follows now runs on Postgres too (`postgres/contract_test.exs`); it was the only contract added by SPRINT-125 and SPRINT-126. Putting `waiting/3` back to `ORDER BY seq` fails the order test, and disabling the exclusion of `waiting_recipients` fails its test.
- Above the limit the mail takes all that waits, up to 100. When it fails only the rows never tried are marked. No mail configured or no address is not a try. Below the limit nothing changed. This replaces what fix round 1 says of the mail above the limit.
- Limit of "at most the hour": it holds for a row that had already failed apart. A row that fails for the first time inside the mail above the limit is marked with everything that mail tried first, and they stay together as long as it keeps failing, then are dropped at 48 hours (WF51 and the amendment of ADR-125 say so).
- Risk: without the mark, a member with waiting events and no address keeps the front of the recipients; with 50 or more of them in a network (`follow_mails_per_run`), others would not be reached until theirs are dropped.
- The text of the mail above the limit is unchanged: it already says what the code does now. The error of the length limit names the characters and the bytes.
- Tests: one of fix round 1 asserted that the mail above the limit left out what had failed; it now asserts that it takes it, and that the healthy event goes when the hour passes.
- Checks: the sprint test files with seeds 1, 42, 1234, 98765 and 555555 (knowledge 533 passed, web 58 passed each time), `mix test --stale` (knowledge 2193 passed, 126 excluded; web 2140 passed, 13 excluded; no stale tests in the other apps), format, compile with warnings as errors, credo --strict, gettext.check, verify_boundaries and check_migrations all passed. Red before the code: 4 of 282 failed in `follows_test.exs` and `postgres/contract_test.exs`. Not run: `scripts/verify.sh` as a whole, `:s3`, `:timing`, `outbox_e2e`, CI.

#### Review

- Pending. `auto_merge: false`: Ricardo looks at the mails and the page.

#### Review

- Round 1: a mail that always failed held back the others of that person. Round 2: a test that depended on the order of keys, the store contract missing on Postgres, and a grouped mail with one event after an outage. Final check by the same reviewer: no blockers.
- The run in simulation is done; its criterion stays open until Ricardo looks at the captures (`.claude/sprint-126-shots/`, not committed) and they are in the pull request.
- Closed on the local branch `feat/sprint-122-to-126`, with no pull request yet: the S3 tests and the complete suites are pending on CI.
- End: 2026-12-26T04:37:25+01:00

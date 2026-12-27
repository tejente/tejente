---
id: SPRINT-131
title: "AI credit 1/3: a network with credit stops at its limit and at the monthly cap"
slug: ai-credit-brake
status: done
priority: 60
created_at: 2026-12-27
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [ai, networks, knowledge, costs]
---

# SPRINT-131 — AI credit 1/3: a network with credit stops at its limit and at the monthly cap

## Objetivo

A network that has been granted an AI credit uses the key of the instance until it spends the credit or the instance reaches its monthly cap; then its AI calls stop before leaving, with a clear reason. Nobody can grant a credit yet: that is SPRINT-132.

## Contexto

Requested by Ricardo on 2026-12-27. Case `case_397935e6-db99-4f8a-a435-14be42033bd2`, planning work
`work_6fe70db7-609a-48cb-94df-591fb6ae8c48`. Code read at `dev` a7a69a0. Specification in custody:
`document_f675f2d7-04ec-471c-b03d-91eda4bc7ea1` (area `sprints`); where it and this file differ, this file rules.

- Every AI call (embeddings, language model, judge) goes through `OpenRouter.post_classified/5` (`apps/tejente_knowledge/lib/tejente/knowledge/shared/infrastructure/open_router.ex`), which asks `network_key: {TejenteWeb.NetworkAiKey, :load}` once per call which key pays (AIK3, ADR-120).
- `knowledge` cannot depend on `networks`: the web edge joins them.
- Each call writes a row in `knowledge.ai_usage_log` with `cost` and `key_source`. The rows of a deleted network are purged, so the monthly total needs a counter of its own.
- `AiBudget` (AI6) is an alert, never a block. It is not touched.
- `AskLlm.ask/4` drops the error of the model and answers `nil`. So an import with no key today fails after 3 attempts with "The model could not extract segment N", without the reason.
- `Answers.safe_judge/3` turns any error into "does not answer". In `ExpectQuestions` a judge refused after the embedding passed would declare a gap for something already answered.
- Precedents: `network_expiries` (a table per network, `Removal.purge/2`) and the storage ledger (OR10).

## Alcance

### Dentro

- **`networks`, storage** (expand only): table `networks.network_ai_credits` (`network_id` primary key, `credit_usd` numeric > 0, `granted_at`), with its domain, port and repository, deleted in `Removal`; and `ai_monthly_cap_usd` in `networks.registration` (numeric, default 100.00, more than 0 and at most 100,000, two decimals) in the `Registration` aggregate, its schema and its repository. No screen for it yet.
- **Who pays** (`LoadNetworkAiKey`), in this order:
  1. a key of its own: as today, and the credit is not looked at;
  2. a credit granted: `{:credit, %{credit_usd, granted_at, monthly_cap_usd}}`, also when `own_ai_key_required` is true;
  3. `own_ai_key_required`, or a network of open origin with no credit: `:required`;
  4. otherwise `:none`, the key of the instance.
- **The demand of a key in networks of open origin** can no longer be changed: `RequireNetworkAiKey` refuses it for them and `/admin/networks` does not show the two buttons for them.
- **`knowledge`, storage** (expand only): `ai_credit` boolean, default false, in `knowledge.ai_usage_log`; and `knowledge.ai_credit_months` (`month` date primary key, first day of the UTC month of the call; `spent_usd` numeric; `updated_at`), with no network and no data of one.
- **The stop**, in `OpenRouter`, once per call, before the first attempt and with no transaction held during the HTTP call: refuse when the spend of the network with `ai_credit` since `granted_at` is equal to or more than the credit; then when the month's counter is equal to or more than the cap. If either cannot be read, refuse too. A refused call is not sent nor metered.
- **Metering:** a call paid with credit is recorded with `key_source = instance` and `ai_credit = true`, and its cost is added to the counter of the month in the same transaction as its row. A failure to record does not change the answer, as today (AI1).
- **Three errors**, by web and MCP, in English and Spanish, with no amounts: `ai_credit_exhausted`, `instance_ai_credit_exhausted` (both say that the administrators can add their own OpenRouter key in Settings, AI) and `ai_credit_unavailable` (try again later).
- **The reason reaches whoever called.** The three errors, `network_ai_key` and `network_ai_key_missing` are "AI stopped" errors: `AskLlm` and the judge raise them as `DomainError` instead of dropping them. What is best effort stays so: the suggested links of an import, the phrasings sweep (`IndexAliases`, `:unavailable`) and the indexing of pointers write nothing and are tried again later. One network with its AI stopped does not stop the tick of the others.
- **Imports wait.** With an "AI stopped" error the job stays to be run, does not spend an attempt, keeps its last segment and stores the reason; the next run goes on once there is credit or a key. `list_imports` and the web show the reason, in the language of the reader on the web.
- **No false notice:** a network with a credit is not told that its key is missing. `GetNetworkAiKey`, `ListNetworks`, `NetworkAiKey.alert/1`, `/n/:network/settings/ai` and `/admin/networks` say that its AI is paid with a credit of the instance. Amounts and notices of a spent credit are SPRINT-133.
- `docs/SPEC.md` and its index, `docs/CONTEXT_MAP.md`, `docs/GLOSSARY.md` and a new ADR (the next free one) that amends ADR-120 and ADR-121.

### Fuera

- Choosing the mode, granting credits and the sign-up (SPRINT-132).
- Amounts and notices on the screens (SPRINT-133).
- Limits per API key or for an agent in a loop (`work_7de5466d-914a-477a-8f26-527223e8c020`), topping up a credit, other AI providers.

## Plan de implementación

Tests first in each step.

1. `networks`: migration, credit (domain, port, repository, fakes), cap in `Registration`, purge, `LoadNetworkAiKey`, `GetNetworkAiKey`, `ListNetworks`, `RequireNetworkAiKey`.
2. `knowledge`: migration, metering with the counter, reads of the spend, the stop in `OpenRouter`, in-memory doubles and the `ai_usage` contract.
3. `knowledge`: the errors through `Context.embed!`, `AskLlm`, `Answers`, `ExpectQuestions` and `RunImports`.
4. Web: `NetworkAiKey.load/1`, messages in `Net` and MCP, buttons and labels, gettext.
5. Docs; `mix ddd.check_migrations --lock` after the review.

## Decisiones ya tomadas

- Ricardo, 2026-12-27 (specification): a fixed credit in USD per network, not renewed; a monthly cap for the whole instance; with either reached the AI stops and the network stays; it may go on with its own key, with no fallback if that key fails; the credit left is usable again if the key is removed.
- Ricardo, 2026-12-27 (chat), accepting these recommendations:
  - a network with credit is born with `own_ai_key_required = true`. The credit wins over it in this version, and the previous one, which does not know the credit, stops its AI instead of paying it with no limit;
  - a network of open origin without credit never uses the key of the instance, also one whose demand was lifted before. It changes what happens today;
  - an import with its AI stopped waits and goes on by itself, also for the own key that fails or is missing;
  - this sprint merges without his review, with CI green.
- Settled while planning, not asked: one function answers who pays (the specification proposed a second callback); the month is the UTC one; a call with no reported cost counts as zero (AI3); the limit is checked before each call, so calls at once may go a little over it.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] With credit left, embeddings, language model and judge send the key of the instance and are recorded with `key_source = instance` and `ai_credit = true` — tests with a fake transport.
- [x] With the spend equal to the credit, none of the three sends a request nor writes a row, and the error is `ai_credit_exhausted` — tests.
- [x] With the counter at the cap, a network with credit left gets `instance_ai_credit_exhausted`; raising the cap or changing the month lets it go on — tests with a fixed clock.
- [x] If the spend cannot be read, nothing is sent and the error is `ai_credit_unavailable` — test.
- [x] With a key of its own the call is `key_source = network`, does not count and does not read the spend; if that key fails the credit is not used; removed, the credit left is used — tests.
- [x] A network of the instance sends exactly the request of today, with `ai_credit = false`, and does not touch the counter — test.
- [x] A network of open origin with no credit gets `network_ai_key_missing` with `own_ai_key_required` true and false; `RequireNetworkAiKey` refuses networks of open origin and their buttons are not shown — use case and LiveView tests.
- [x] Two calls recorded at once add both costs to the counter; deleting the network removes its credit and its rows and leaves the counter — PostgreSQL tests.
- [x] An import whose AI is stopped at the second segment keeps the first, does not spend attempts after more than 3 runs, shows the reason and finishes when the AI is back, with no proposal twice — test for a spent credit and for a missing own key.
- [x] `ExpectQuestions` with the judge refused gives the error and declares no gap for that question — test.
- [x] In a run with two networks, the one with its AI stopped does not prevent the work of the other — test.
- [x] A network with credit and `own_ai_key_required = true` works with no key and shows no "key is missing" on any screen — LiveView test.
- [x] No error carries an amount, by web or MCP — test; `mcp/no_leak_test.exs` passes.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
MIX_ENV=test mix ddd.check_migrations
```

- Expected result: both green, with their real output in the PR.

## Riesgos y límites

- What could break: every AI call goes through the changed function. A network of the instance must behave as today.
- `ImportLinks.ask_links/3` runs in a linked `Task`: what `AskLlm` raises there must stay inside it.
- A call under way when its network is deleted may not be recorded: its cost is not in the counter.
- The spend is read on every call with credit: use the index `(network_id, at)`.
- What must not be touched: prompts, models, data retention, `AiBudget`, and the rule of no fallback (AIK4).
- Migrations: yes, expand only. The previous version ignores them; no credit exists until SPRINT-132.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-27
- Branch: `feat/ai-credit`, one branch for SPRINT-131 to 133 by the user's order
- Worktree: ../tejente-ai-credit
- Executor agent: sprint-executor (sonnet)
- PR: one for SPRINT-131 to 133, `feat/ai-credit` to `dev`
- CI: see the pull request. Local, before it: `mix test --stale` with `TEJENTE_TEST_S3=off`, format, compile with warnings as errors, credo, gettext, boundaries and `ddd.check_migrations`, green
- Review: independent (sprint-reviewer), no blockers. Two of its suggestions were fixed: an import waiting for the AI flagged the claims of an older version on every run, and a stopped segment left its links call unawaited
- Merge (commit): see the pull request
- Notes / blockers:
  - Not run: `scripts/verify.sh` as a whole, the S3 tests and `outbox_e2e`. They are due before the merge.
  - A waiting import has no time limit and no way to be cancelled: until its AI is back it counts as running for the end of a custody and the removal of its area.
  - An import waiting because its own key fails sends one refused request on each run, with its error row in `ai_usage_log`.
  - If the credit itself cannot be loaded, the call is refused with the message of the own key (`network_ai_key`), as before this sprint.
- End: 2026-12-27T18:05:47+01:00

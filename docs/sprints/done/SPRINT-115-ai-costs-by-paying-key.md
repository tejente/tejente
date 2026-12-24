---
id: SPRINT-115
title: AI costs say which key paid, and the budget counts only the instance's
slug: ai-costs-by-paying-key
status: done
priority: 50
created_at: 2026-12-24
depends_on: [SPRINT-114]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: S
tags: [ai, costs]
---

# SPRINT-115 — AI costs say which key paid, and the budget counts only the instance's

## Objetivo

The administrators of a network and the instance account see how much of the AI spend was paid with the network's own OpenRouter key and how much with the one of the instance, and the monthly budget warns only about what the instance pays.

## Contexto

Requested by Ricardo on 2026-12-24. Case `case_3a817938-ea3f-49e9-b972-7d604d13c31d`, planning work `work_3e559b82-9f5e-4723-9c5c-7c15b26d4cc1`. Code read at `dev` 80f7d53.

- SPRINT-114 records `key_source` (`instance` or `network`) on every row of `knowledge.ai_usage_log`.
- Reports: `Tejente.Knowledge.Shared.Application.AiCosts` and `EctoAiUsageLog` (`report/1`, `report_network/2`, `network_budget`, `budgets`), with their contract in `apps/tejente_knowledge/test/support/contracts/ai_usage.ex`.
- Screens: `TejenteWeb.AdminHub.CostsTab` (network) and `TejenteWeb.AdminAiCostsLive` (instance, with its CSV).
- ADR-048, AI5 and AI6: the budget is set by the instance, is an alert and never blocks.

## Alcance

### Dentro

- **Budget:** what counts against the monthly budget of a network is only `key_source = 'instance'`, in the network screen, in the instance screen and in every notice that depends on it.
- **Network screen:** the spend of the period split in «Key of the network» and «Key of the instance», shown when there is spend with the key of the network in the period. The rest of the breakdowns keep adding up both. The latest calls say which key paid each one.
- **Instance screen:** for each network, its spend with the key of the instance and, apart, with its own; the total of the instance is what the instance pays, with the spend of the networks with their own keys next to it. The CSV gains one column at the end.
- The instance account sees that a network has spend with its own key, and nothing about the key: neither its last characters nor its failures.
- Texts in English with their Spanish translation; AI5 and AI6 in `docs/SPEC.md`, and the ADR of SPRINT-114.

### Fuera

- A budget or an alert that a network sets for its own key.
- Blocking calls by spend, or reading the balance or the limit of the key from OpenRouter.
- Changing the cost of a document or an import (AI8, AI9): they keep adding up every call.

## Plan de implementación

1. Contract and repository tests with rows of both keys; then the queries of the reports and the budget.
2. The network screen.
3. The instance screen and its CSV.
4. Gettext and docs.

## Decisiones ya tomadas

- Ricardo, 2026-12-24, accepting these recommendations: the budget of the instance counts only what the instance pays; the instance administrator sees that a network uses its own key and its spend apart, never the key; this sprint merges by itself when CI passes.
- Settled while planning, not asked: the instance total stops including what the networks pay, and shows it next to it; the CSV column goes last so that whoever reads it by position is not broken; the instance knows that a network uses its own key by its spend, so a key that has not been used yet does not appear.
- «By key» in today's screen is the key of the agent that made the call. The new texts must not be confused with it.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] With spend of both keys in one month, the budget and its state count only the one of the instance, in both screens — repository contract and LiveView tests.
- [x] A network that spends only with its own key never goes over its budget — test.
- [x] The split of the network screen adds up to its total, and does not appear without spend of its own key — LiveView tests.
- [x] The instance screen separates both amounts per network and in the total, and the CSV has the new column at the end with the others unchanged — tests.
- [x] The instance screen shows neither the last characters of a key nor its failures — test.
- [x] A network sees only its own rows — the existing isolation tests pass with the new queries.
- [x] A network without its own key sees the same amounts as before — the existing tests of both screens pass.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, optional: open the AI costs of a network with calls of both keys.
- Expected result: the two amounts add up to the spend of the period, and the budget bar moves only with the one of the instance.

## Riesgos y límites

- What could break: the instance total goes down for whoever has networks with their own key; the screen has to say why.
- What must not be touched: how calls are recorded (SPRINT-114), and that the budget never blocks.
- Migrations, schema or public API changes: no; only the last column of the CSV.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-24
- Branch: feat/onboarding-sign-out, by Ricardo's request, with its other changes
- Worktree: none, in the main checkout
- Executor agent: none, implemented in the planning session
- PR:
- CI:
- Review:
- Merge (commit):
- End:
- Notes / blockers: implemented together with SPRINT-114, do not execute it again; it stays in queue/ only because one sprint runs at a time, and moves with the pull request.
- PR: https://github.com/tejente/tejente/pull/51
- End: 2026-12-24T15:56:53+01:00

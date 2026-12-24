---
id: SPRINT-114
title: A network may pay its AI with its own OpenRouter key
slug: network-own-openrouter-key
status: done
priority: 50
created_at: 2026-12-24
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [ai, networks, settings, security]
---

# SPRINT-114 — A network may pay its AI with its own OpenRouter key

## Objetivo

An administrator of a network can, if they want, store the network's own OpenRouter key on the web, and every AI call of that network is made and paid with it. A network without one works as today, with the key of the instance, unless the instance account demands that it brings its own.

## Contexto

Requested by Ricardo on 2026-12-24. Case `case_3a817938-ea3f-49e9-b972-7d604d13c31d`, planning work `work_3e559b82-9f5e-4723-9c5c-7c15b26d4cc1`. Code read at `dev` 80f7d53.

- Every call to OpenRouter goes through `OpenRouter.post_classified/5` (`apps/tejente_knowledge/lib/tejente/knowledge/shared/infrastructure/open_router.ex`), which already receives the `Scope` with the network. The key is read there from the application configuration.
- The precedent is the mail of a network (SPRINT-109, ADR-118, ML5 to ML7): `apps/tejente_networks/lib/tejente/networks/settings/` (`SaveNetworkMail`, `NetworkMailAccess`, `LoadNetworkMail`, `RecordNetworkMailDelivery`, `NetworkMailCipher`), `TejenteWeb.NetworkMailLive` and `TejenteWeb.Mail.TestLimit`. Follow it, except in the fallback (see the decisions).
- `knowledge` cannot depend on `networks`. The web already gives it functions through configuration (`config :tejente_knowledge, Scheduler, deps: {m, f}`).
- Metering: ADR-048, AI1 to AI9 in `docs/SPEC.md`.
- OpenRouter: `GET /api/v1/key` describes the key that asks, with `is_management_key`; management keys cannot call models (https://openrouter.ai/docs/api/api-reference/api-keys/get-current-key, https://openrouter.ai/docs/guides/overview/auth/management-api-keys, read 2026-12-24). The limits page gives both 402 and 403 for a spent key limit, so the two have to be handled.

## Alcance

### Dentro

- **Storage** in `networks`: at most one row per network with the key encrypted (AES-256-GCM, its own key derived from `SECRET_KEY_BASE`, the network as additional data), its last four characters, when it was saved, and when and why it last failed. Expand-only migration. Deleted with the network; not in its export.
- **Use cases** to read (never the key), save and remove it, for administrators by membership who are signed in; and, for the system actor, to load it and to record a failure or a success. A suspended network takes no writes. Each change leaves one entry `settings.changed` in the admin log, with no value.
- **Test before saving**, outside any transaction, with the key that is written: `GET /key` (refused when the key is not valid or is a management key) and then the smallest request with each configured model: embeddings, language model and judge, those that are configured. If one fails nothing changes and the page says which reason it was. At most 10 tests per network and hour.
- **Choice of the key** in `OpenRouter.post_classified/5`, once per call and before the first attempt, through a function given by configuration. Three answers: the network has none (key of the instance), it has one, or it has one that cannot be read. A call with no network, and the scope `_instance`, use the key of the instance.
- **No fallback.** When the key of the network fails or cannot be read, the call fails; the key of the instance is not tried.
- **Failure kept and shown.** A 401, 402 or 403, or a key that cannot be read, is recorded with its reason; the next call that works clears it. It is written only when the state changes, and only if the key is still the same one. A timeout, 429 or 5xx is not a failure of the key.
- **What people read.** A search or a write that fails for this reason says that the AI key of the network does not work and that its administrators can check it in the settings, in the web and in the MCP tools, instead of the generic message of today.
- **Page** `/n/:network/settings/ai`, a third tile «AI» in the settings grid: whether the network uses its own key (last four characters and date) or the one of the instance; the failure when there is one; the form with «Test and save»; «Stop using it». It says that with its own key the network pays its AI, that searching stops if the key stops working, and that a spending limit is set on the key in OpenRouter.
- **Metering:** a column `key_source` (`instance` or `network`) in `knowledge.ai_usage_log`, written on every call, `instance` for the rows that exist. The calls of the test are metered in the network as `network`.
- **Demanded by the instance** (added on 2026-12-24, during the implementation): the instance account can make the own key mandatory for a network, and undo it. While it is missing the network's setup is pending: its AI calls fail before leaving, the list of networks says so, and its administrators see a message on every screen with the way to the page.
- Texts in English with their Spanish translation; `docs/SPEC.md` and its index, `CONTEXT_MAP.md`, `DECISIONS.md` (the next free ADR) and README.

### Fuera

- Showing the spend by key and changing what the budget counts (SPRINT-115).
- Choosing models, providers or data retention per network; other AI providers (`work_f9dfc572-8362-4790-af4f-01713858fec7`).
- Blocking calls by spend from Tejente (`work_7de5466d-914a-477a-8f26-527223e8c020`).
- Configuring the key from an agent (MCP), or by the instance account.
- Starting an instance without its own key.

## Plan de implementación

1. `networks`, tests first: migration, domain, encryption port and adapter, repository, use cases, deletion and export.
2. `knowledge`, tests first: `key_source` migration and metering; the choice of the key and the report of its failure in `OpenRouter`; the probe with a given key (`OpenRouterProbe` uses the one of the instance today, and `Http` only has `post`).
3. `web`: the functions that join both contexts and their configuration, then the message of the failure in web and MCP.
4. The page, its tile and its tests.
5. Gettext and docs; `mix ddd.check_migrations --lock` after the review.

## Decisiones ya tomadas

- Ricardo, 2026-12-24 (chat): administrators of a network may set its OpenRouter key; it is optional.
- Ricardo, 2026-12-24, accepting these recommendations: if the key of the network fails the one of the instance is not used, since the instance would pay without knowing; the network sees a clear notice and may remove its key; Ricardo looks at the page before the merge.
- Ricardo, 2026-12-24 (chat, during the implementation): the instance account has an action on a network to demand its own key; without it the setup is pending and the administrator is told that it is missing for it to work. Both sprints are implemented directly on `feat/onboarding-sign-out`.
- Settled while implementing, not asked: demanded and missing, only what needs AI stops; the demand does not suspend the network; the message is for the administrators of the network.
- Part of the design Ricardo approved: only from the web, never through an agent; tested with the real models before saving; never shown again; used also in imports and background work.
- Settled while planning, not asked: the last four characters are shown so that an administrator knows which key it is; 10 tests per hour; the test includes the judge; the key is read on every call, so a change counts from the next one, also in an import under way; `key_source` is recorded from this sprint so that no spend is left unclassified.
- The key of an agent (`api_key_id` in the log) and `is_byok` (a provider key inside OpenRouter) are other things: do not reuse those columns or names.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] An administrator saves, replaces and removes the key; a test that fails saves nothing and keeps what there was — LiveView and use case tests.
- [x] A key that is not valid, a management key, one with no credit and one that cannot use a configured model are each refused with their reason — tests with a fake transport.
- [x] A member, an administrator of another network, an agent key and the instance account can neither read nor change it — use case and web tests.
- [x] Embeddings, language model and judge of a network with its own key send that key; those of another network, and the calls with no network, send the one of the instance — tests that look at the `authorization` header, with two networks at once.
- [x] An import and a scheduled run of the network use its key — tests.
- [x] With 401, 402, 403 and an unreadable key, no request goes out with the key of the instance — test.
- [x] The failure appears on the page and goes away with the next good call; a 429, a 5xx and a timeout do not mark it; the failure of a replaced key does not mark the new one — tests.
- [x] A search with the key failing gives the message that names the settings of the network, in web and MCP — tests.
- [x] The key is in no answer, HTML, log, event, admin log, export or metering row, and is stored encrypted; the row of one network does not open with the identity of another — tests.
- [x] Every metered call has its `key_source`; the existing rows read `instance` — tests.
- [x] Deleting the network deletes the row — `DeleteNetwork` test.
- [x] No transaction is open while the key is tested — test or reading by the reviewer.
- [x] A network that must bring its own key and has none sends and meters no AI call, appears as pending in the list of the instance and tells its administrators; saving a key ends it; nobody but the instance account changes the demand — tests.
- [x] `mcp/no_leak_test.exs` and `MIX_ENV=test mix ddd.check_migrations` pass — real output in the PR.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, before the merge: Ricardo opens `/n/:network/settings/ai`, saves a real key and makes a search.
- Expected result: the page shows the last four characters, and the call appears in the activity of that key in OpenRouter.

## Riesgos y límites

- What could break: every AI call goes through the changed function. A network without its own key must send exactly the request of today.
- The key travels in memory: wrap it in a function, as the mail does, so that no crash report or log prints it.
- With the key failing, the search of that network fails until it is fixed or removed. It is the decision taken, and the page says it.
- Changing `SECRET_KEY_BASE` makes the stored keys unreadable: they are asked again.
- One more read of the database per AI call; it must happen outside the transactions of the use cases.
- What must not be touched: the prompts, the models and the data retention rules.
- Migrations: yes, a new table in `networks` and a column with a default in `knowledge.ai_usage_log`, both expand-only; the previous version ignores them. Going back to it makes the networks with their own key use the one of the instance: say so in the ADR.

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
- Notes / blockers: implemented and tested; the tests that need a local S3 server were not run here. Ricardo still has to try a real key on the page before the merge.
- PR: https://github.com/tejente/tejente/pull/51
- End: 2026-12-24T15:56:45+01:00

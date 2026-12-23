---
id: SPRINT-096
title: "Instance onboarding: language choice and system check"
slug: onboarding-system-check
status: done
priority: 32
created_at: 2026-12-22
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [onboarding, web, i18n]
---

# SPRINT-096 — Instance onboarding: language choice and system check

## Objetivo

Whoever signs in with the instance account on a new installation sees whether the system works and how to fix what does not. The language can be chosen from the sign-in page.

## Contexto

- Case `case_27e76e13-fcb8-4505-a4e2-9aecbe6d4fdb`, planning work `work_57942ac1-c532-42a7-809d-42751a250994`. Code read at `dev` 518d747.
- Screens (private to the user, who compares them in the PR): https://claude.ai/artifact/UF9zPajatE7ebzQZ86a7SN. The texts needed are in this file; the look is the current `cj-*` style.
- An instance account is never a member of a network (user, 2026-12-22). The general rule is `work_fc0f60b2-6fbd-4c46-a96d-2d947876b81b`, not this sprint.
- `TejenteWeb.Locale` already resolves user, session, browser and then English; `ChangeLocale` stores it in the account. Visitors have no selector.
- `NetworksLive` tells an account without networks to ask to be added: a dead end for the instance account.
- The application does not start without database, secret key, OpenRouter key and a valid vault key, and migrates before starting. The checks are therefore real probes, not "is the variable set".
- `OpenRouter.post/5` returns its error as text and retries 429 and 5xx. `ListNetworks` keeps deleted networks as tombstones.

## Alcance

### Dentro

- [x] Language selector (English, Español) on the sign-in page and the onboarding. For a visitor it is kept in the session, and saved in the account when they sign in or change it signed in.
- [x] After sign-in, an account that may create networks goes to `/setup` while the installation has never had a network (deleted ones count). `/setup` answers only to that account, and redirects to `/admin/networks` once it does not apply.
- [x] An instance account without networks lands on `/admin/networks`, never on "You do not belong to any network yet".
- [x] Side panel on every step: the three steps with number, word (done, now, pending) and title, and "Instance account: creates and manages networks. It does not enter them", with its e-mail.
- [x] Checks, one row each, with symbol and word: database and migrations; vault (write, read back, remove); AI (one minimal real call for the language model and one for embeddings); mail; public URL and HTTPS.
- [x] Blocks: database, vault, and AI with a rejected key, no credit or an unknown model. Warns: no mail, no HTTPS, AI timeout, 429 or 5xx. Each failure says in one sentence what to do, naming the variable and the `tejente config` command.
- [x] "Check again" repeats the checks. "Continue" is disabled while something blocks; for now it leads to `/admin/networks`.
- [x] R-ids (next free prefix) in `docs/SPEC.md` and `docs/SPEC_INDEX.md`; texts in English with their Spanish translation.

### Fuera

- Creating the network (SPRINT-097); the network onboarding (SPRINT-098, SPRINT-099).
- Changing keys or mail from the web; creating the instance account from the web.
- Sending a test e-mail: mail is only checked as configured.

## Plan de implementación

1. Selector for visitors and its storage; tests first.
2. Checks: a use case in `knowledge` for vault and AI, with its ports; the web adds database, mail and URL.
3. `/setup`, its gate and the redirect of the instance account.
4. Screen, translations, docs.

## Decisiones ya tomadas

User, 2026-12-22:
- Two onboardings; the instance one runs with the instance account, after the normal sign-in.
- Multilingual from the first screen, no fixed texts; states always with symbol and word.
- Only what prevents working blocks.

Proposed by the planner and not objected (correct if wrong):
- The language belongs to the account, not to the network (ADR-059).
- The probe of the vault uses a reserved scope that cannot be a network id, and leaves nothing behind, also when it fails halfway.
- The AI probe has a short timeout and no retries, runs outside any transaction, and one runs at a time per installation.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] A visitor changes the language and the sign-in page, the onboarding and the account keep it — controller and LiveView tests.
- [x] With no network ever created the instance account lands on `/setup`; with one, also if deleted, on `/admin/networks`; any other account never reaches `/setup` — tests.
- [x] Each check has a test of its correct, warning and blocking result: 401, 402, unknown model, 429, 5xx and timeout for the AI; a vault that cannot write and one that reads back something else.
- [x] The vault holds the same files before and after the probe, on disk and on S3 — test. (S3 with the stub; the test against a real server is tagged `:s3` and runs in CI)
- [x] No answer or log of a check contains a key — test.
- [x] "Continue" cannot be used while something blocks, neither from the page nor by sending the event — test.
- [x] `mix gettext.check` passes and the accessibility tests cover the new screen.
- [ ] A person compares the screens with the design, desktop and mobile, in both languages — the PR, with screenshots.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

By hand, on a disposable installation and never on a real network:

- Start with a wrong OpenRouter key, see it blocked with the explanation, fix it, check again and continue.

## Riesgos y límites

- The probes call a paid service: only when the page opens and on "Check again".
- Do not touch production, secrets or deployment configuration.
- Migrations, schema or public API changes: none.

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
- Orchestrator, 2026-12-22: run on the branch `onboarding`, as the user asked, together with SPRINT-100, 097, 098 and 099, with one pull request to `dev` at the end. The dependency on SPRINT-094 was removed to start: nothing here uses its code, only the texts name its `tejente config` command. That pull request must not be merged before SPRINT-094.
- Start: 2026-12-22T23:58:33+01:00
- Branch: sprint/sprint-096-onboarding-system-check
- Executor, 2026-12-23: `verify-local.sh` (verify.sh without S3) all green in 194 s; S3 against a real server, the CI and the check by hand with a wrong OpenRouter key are not done.
- Executor, 2026-12-23, review fix round 1. Known limits: a process killed in the middle of the vault probe can leave files in `_system_check`, removed by the next probe; the one-at-a-time lock and the shared check are per server.
- End: 2026-12-23T00:41:04+01:00
- Orchestrator: one independent review (2 blockers), fixed in round 1 and checked in the diff. The person's comparison of the screens is still pending: it is done in the final pull request of `onboarding`.

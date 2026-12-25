---
id: SPRINT-121
title: Each account keeps which legal texts it accepted and is told when they change
slug: acceptance-of-the-legal-texts
status: running
priority: 59
created_at: 2026-12-25
depends_on: [SPRINT-120]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [legal, registration, accounts, web]
---

# SPRINT-121 — Each account keeps which legal texts it accepted and is told when they change

## Objetivo

Every acceptance of the terms and the privacy policy is stored with its version and date. Whoever has not accepted the texts in force sees a notice with a button to accept them, and goes on working meanwhile.

## Contexto

Requested by Ricardo on 2026-12-24. Case `case_f05e434d-d65a-4fb0-a4b6-20417c24be5e`, planning work `work_c839da54-aba8-4455-b7ba-aedb328fdb2d`. Code read at `dev` a7fc2f8. All paths are under `tejente/`. It builds on the publications of SPRINT-120, and both go in the same release.

- The checkbox is demanded in three places and then forgotten: `UserRegistrationController` (invitation), `SignUpController` (open registration) and `Setup.Administrator.create_own/3` (first administrator).
- An account made by the administrator of a network with a temporary password (AUTH14, `AccountsAdmin`) never accepts anything, nor did the accounts that exist today.
- `RegisterUser` creates the account in one transaction. `Boot` also uses it, for the instance account of the environment, which accepts nothing.
- In the sign-up the code of the e-mail is spent only once the rest is right.
- `DeleteAccount` (OR15) deletes an account with what hangs from it; the tables of `accounts` do it with a foreign key to `users`.
- Notices for everybody in a network go in `Layouts.net` (`components/layouts.ex`), as the date of its end does.
- Decisions to respect: AUTH17, AUTH21, AUTH22, OR7 (nothing says whether an e-mail has an account), OR15.

## Alcance

### Dentro

- **Acceptances**, in `accounts`: account, number of the publication (none while the default text is in force), a hash of the two texts shown, language and date. They are only added; accepting the same twice keeps the first. They are deleted with the account.
- **Creating an account** in the three places stores the account and its acceptance together or not at all.
- **What is accepted is what was shown**: the form carries which texts it showed. If others are in force when it is sent, nothing is created, no code is spent, and the page says that the texts have changed and asks again.
- **Notice** for a signed-in person whose account has not accepted the publication in force: in the pages of a network, in `/networks` and in `/settings`, with links to both texts and «Accept». It blocks nothing and stays until it is accepted. It covers the accounts that never accepted. An instance that has published nothing shows none.
- **Who does not see it**: platform accounts (AUTH21), visitors, API keys and OAuth connections. Nothing changes over MCP.
- **Accept** is a plain request that only the person signed in makes for their own account; it goes back to the page they were on, never to another site.
- `/settings` says which version the person accepted and when.
- `/admin/settings/legal` says how many accounts have accepted the publication in force and how many have not, platform accounts apart, with no names or e-mails.
- The default text says it: point 8 of the terms and of the privacy policy ends with "The version you accepted and its date are kept with your account, and you are told on this server when it changes."
- Screens in English with their Spanish translation; `docs/SPEC.md` and its index (free ids after those of SPRINT-120; AUTH17 amended), `docs/CONTEXT_MAP.md`, and the ADR of SPRINT-120 completed.

### Fuera

- Blocking who does not accept; a grace period; telling it by e-mail.
- Marking a publication as a minor change.
- Showing the administrators who accepted, person by person.
- Asking for the acceptance when an account with a temporary password is created: its owner gets the notice on signing in.

## Plan de implementación

1. `accounts`, tests first: the acceptance and its store (in-memory and Ecto under the contract suite), `RegisterUser` with an optional acceptance in the same transaction, the use cases to accept, to ask what is pending and to count, and the migration.
2. `web`: the three forms carry what they showed and check it before anything is written or spent.
3. `web`: the notice in the layouts, the request that accepts, `/settings` and the counts.
4. The sentence of the default text, Gettext and docs; `mix ddd.check_migrations --lock` after the review.

## Decisiones ya tomadas

- Ricardo, 2026-12-24 (the idea): each acceptance keeps version and date.
- Ricardo, 2026-12-25, accepting this recommendation: when the texts change, and for who never accepted, a notice with «Accept» that does not block the work; the accounts of the instance do not see it.
- Settled while planning, not asked: every publication asks again, a correction included; the acceptance goes with the account when it is deleted; the instance sees totals only; the hash, so that an acceptance of the default text also says which text it was.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] An account created from an invitation, by open registration and as first administrator has one acceptance with the number in force, the language and the date — one test for each way.
- [ ] If storing the acceptance fails there is no account — test with real PostgreSQL.
- [ ] With texts published between showing the form and sending it, nothing is created, the code of the e-mail still works and the page asks again — test for each way that has a code, and for the invitation.
- [ ] After a new publication a member sees the notice in a network, in `/networks` and in `/settings`, keeps working, and stops seeing it once they accept; a new publication brings it back — LiveView tests.
- [ ] An account with a temporary password and one from before this sprint see the notice — tests.
- [ ] A platform account, a visitor and an instance with nothing published see no notice — tests.
- [ ] Accepting twice, also at once, leaves one acceptance with the first date — test with real PostgreSQL.
- [ ] Accepting for another account is not possible, and a return address of another site goes to `/networks` — tests.
- [ ] Deleting an account deletes its acceptances — the test of OR15, extended.
- [ ] The page of the instance shows the totals and no name or e-mail of a member — LiveView test.
- [ ] The tests of OR7 stay green: the page does not say whether an e-mail has an account.
- [ ] `mcp/no_leak_test.exs` passes with no change in the tools — output in the PR.
- [ ] The PR has captures of the notice on a wide and on a narrow screen, of `/settings` and of the totals — read in the PR.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, before the merge: Ricardo publishes a change on a local server and accepts it with another account.
- Expected result: all green, and the notice goes once it is accepted.

## Riesgos y límites

- What changes for those who use it today: once the instance publishes its first texts, every member sees the notice until they accept.
- Nobody is forced to accept: an account may go on without it, by decision of Ricardo.
- One more read of the database per page of a signed-in person.
- What could break: the three ways to create an account.
- What must not be touched: OR7, AUTH22 and what an agent may do.
- Migrations: yes, one new table, expand-only. The previous version ignores it and creates accounts with no acceptance, which get the notice later.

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
- Start: 2026-12-25T21:39:47+01:00
- Branch: sprint/sprint-121-acceptance-of-the-legal-texts

---
id: SPRINT-116
title: "An instance may open registration: a stranger creates an account and a network"
slug: open-registration-own-network
status: done
priority: 50
created_at: 2026-12-24
depends_on: [SPRINT-114]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [accounts, networks, onboarding, security]
---

# SPRINT-116 — An instance may open registration: a stranger creates an account and a network

## Objetivo

When the instance account opens registration, anybody can verify their e-mail, create an account and a network of their own paid with their own OpenRouter key, and connect an agent, with nobody of the instance doing anything. Closed, the default, nothing changes.

## Contexto

Requested by Ricardo on 2026-12-24. Case `case_47307f37-d418-4d20-afdd-84f19525ce71`, planning work `work_8e837db7-60ab-4cbb-9a63-6ae56fa984fa`. Code read at `feat/onboarding-sign-out` 5e59a4a (`dev` 80f7d53 plus SPRINT-114 and SPRINT-115). All paths are under `tejente/`.

- AUTH11 says there is no open registration (`docs/SPEC.md`): this sprint amends it to "closed unless the instance opens it".
- `RegisterUser` (accounts) and `UserRegistrationController` create accounts only from an invitation. `RequestEmailCode` and `VerifyEmailCode` prove an e-mail with a six-digit code (3 per e-mail and 10 per IP and hour); today only `TejenteWeb.Setup.Administrator` uses them.
- `CreateNetwork` needs `networks.network.create`, which only the instance account has. Being a platform account and a member are incompatible (AUTH21).
- SPRINT-114 gives the key of a network: `SaveNetworkAiKey` tests it before saving, and `own_ai_key_required` demands it (AIK6, ADR-120).
- `CreateInvitation` has no limit per day. Invitations of a network with no mail of its own go out through the mail of the instance (ML7): an open instance would send mail for strangers.
- `/legal/terms` and `/legal/privacy` say that the text is pending publication (`TejenteWeb.LegalHTML`).
- A network may already have its own mail, Resend or SMTP, encrypted and saved only after a test (`SaveNetworkMail`, `NetworkMailLive`, ML5 to ML7).
- `TejenteWeb.Onboarding.shell` is the frame of the onboarding of the instance: steps on the side, language on top.
- The welcome of a network (ON19 to ON29) already invites the team and creates the key of an agent.

## Alcance

### Dentro

- **Settings of the instance** in `networks`, one row: registration open or closed (closed by default), maximum of networks born from it (default 50) and invitations per day of each one (default 20). Read and changed only by the instance account, with a new permission.
- **Page** `/admin/settings/registration`, a tile of the settings of the instance. It opens registration only if the instance has mail and the legal texts are published, and says which is missing. It shows how many networks born from it there are.
- **If a condition fails later** (the mail is removed), registration behaves as closed, and the page says why.
- **Legal texts**: the terms and the privacy policy are read from files the instance provides, in a documented place that an update does not overwrite. Without both, they say what they say today.
- **Sign-up**: with registration open, the sign-in page has a second block, «Do you want to try Tejente?», that leads to five steps in the frame of the onboarding of the instance:
  1. *Your e-mail*. It says first what will be needed (an e-mail and an OpenRouter key with credit), and sends a code.
  2. *Your account*: code, name, password and acceptance of the terms, with «send another code» and «change the e-mail». It creates the account and signs in.
  3. *Your network*: name and address, which comes from the name. Nothing is created yet.
  4. *The AI key*: a guide of four points (create an account in OpenRouter, add credit, create a key with a spending limit, paste it) and the field. «Test the key and create the network» creates it; if the key fails, it says why and that nothing was created.
  5. *The mail, optional*: Resend or SMTP, with the fields, the test and the errors of the mail of a network today. «Not now» goes on to the welcome, and the network sends by the mail of the instance.
- On a narrow screen the steps are one line («Step 4 of 5»), so that the form is seen without scrolling past them.
- **An e-mail that already has an account** is told so by mail only: the page answers the same as for a new one.
- **Creating the network**: a use case of its own in `networks` for a signed-in person, without `networks.network.create`. It tests the key outside any transaction and then, in one, holding the locks of the account and of the count: checks that registration is open, that the person is no platform account and has created no other network that still exists, and that the maximum is not reached; and saves the network, its administrator, the demand of a key and the key.
- **Who left half way** (account and no network) finds step 3 on signing in, while registration is open.
- **The network keeps its origin** (`instance` or `open`). The limits of this case apply only to `open`; those that exist are `instance`.
- **Invitations per day** in a network of open origin: sending and resending count, and past the maximum they are refused with the reason, on the web and by MCP. It also counts when the network has its own mail, because a failure of that one sends by the mail of the instance (ML7).
- `/admin/networks` marks the networks of open origin. The instance account may suspend and delete them as any other, and does not see the key.
- Texts in English with their Spanish translation; `docs/SPEC.md` and its index (AUTH11 and TN6 amended), `CONTEXT_MAP.md`, `DECISIONS.md` (the next free ADR) and README, which says that Claude and ChatGPT need `TEJENTE_OAUTH_NETWORKS=*` for these networks.

### Fuera

- The storage limit (SPRINT-117) and the expiry with its notices and the deletion of accounts (SPRINT-118).
- Writing the legal texts: Ricardo does.
- Changing how the mail of a network works: step 5 only offers what exists.
- Entering a shared network, or the instance paying the AI of whoever tries it.
- A CAPTCHA; commercial limits; blocking AI spend (`work_7de5466d-914a-477a-8f26-527223e8c020`).

## Plan de implementación

1. `networks`, tests first: settings of the instance, origin of the network, the use case that creates it with its limits, invitations per day.
2. `accounts`: reuse the code of the e-mail for a visitor, with the same answer whether or not there is an account.
3. `web`: the page of the instance, the legal files, the five steps and the way back; the fields of the mail are shared with `NetworkMailLive`, not copied.
4. Gettext and docs; `mix ddd.check_migrations --lock` after the review.

## Decisiones ya tomadas

- Ricardo, 2026-12-24 (the idea): only the instance account opens it; the front page offers it; the OpenRouter key is mandatory, encrypted and with a simple guide; whoever tries it pays the AI.
- Ricardo, 2026-12-24, accepting these recommendations: the e-mail is verified, and without mail registration cannot be opened; one network per person and a maximum for the instance; limits against abuse are in; Ricardo writes the legal texts and without them it cannot be opened.
- Ricardo, 2026-12-24, after seeing the mock-ups: the screens above, and the mail of the network as an optional step. It is not mandatory because Resend asks for a verified domain of one's own.
- Settled while planning, not asked: the defaults of 50 networks and 20 invitations a day; a person may create another network once theirs is deleted; belonging to somebody else's network does not prevent having one; the legal texts are files.
- The public demo is not opened until SPRINT-117 and SPRINT-118 are done.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] With registration closed, the sign-in page, `/register` and who can create networks are as today — the existing tests pass, and a new one for the closed state.
- [ ] Only the instance account changes the setting; without mail or without the legal texts it cannot be opened, and the page says which is missing — use case and LiveView tests.
- [ ] A visitor goes from the front page to a network with its key, creates the key of an agent in the welcome and that agent answers `whoami` by MCP, with no action of the instance account — end to end test with OpenRouter faked.
- [ ] A key that fails its test creates no network; a failure while saving leaves neither network, membership nor key — tests.
- [ ] «Not now» leaves the network with no mail of its own and enters the welcome; with a mail that passes the test, the invitation goes out by it; a mail that fails is not saved and the network stays — LiveView tests.
- [ ] Whoever left after creating the account finds step 3 on signing in — test.
- [ ] A second network of the same person, and one past the maximum, are refused, also with two requests at once — tests with real PostgreSQL.
- [ ] An e-mail with an account gets the same page as a new one — test.
- [ ] A platform account cannot create a network this way — test.
- [ ] Past the invitations of the day, sending and resending are refused on the web and by MCP; a network of the instance has no such limit — tests.
- [ ] The key and the code are in no answer, log, event or admin log — test.
- [ ] `mcp/no_leak_test.exs` and `MIX_ENV=test mix ddd.check_migrations` pass — real output in the PR.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, before the merge: Ricardo opens registration on a local server and creates a network with a real key and another e-mail.
- Expected result: the network opens on its welcome, and `/admin/networks` marks it as born from open registration.

## Riesgos y límites

- What could break: the sign-in page and `/register`, used by invitations today.
- A person with several e-mails gets several networks: the maximum of the instance is what stops it.
- The id of a deleted network stays reserved, so strangers use up names.
- An instance that offers networks to third parties may need another licence than the one of `LICENSE`: say it in the README, without giving legal advice.
- What must not be touched: AUTH22 (the instance account gains no power over people) and the isolation between networks.
- Migrations: yes, a new table and a column with a default, expand-only. The previous version ignores them: registration is closed again and the networks created stay.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-24 (implemented in the session that planned it, at Ricardo's request; do not execute it again)
- Branch: feat/onboarding-sign-out
- Worktree:
- Executor agent:
- PR:
- CI:
- Review:
- Merge (commit):
- End:
- Notes / blockers: ADR-121, OR1 to OR9. Two migrations in `networks`, locked. Pending: the tests that need the S3 server, and the trial by hand with a real key and another e-mail.
- PR: https://github.com/tejente/tejente/pull/51
- End: 2026-12-24T15:56:53+01:00

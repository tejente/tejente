---
id: SPRINT-098
title: "Network onboarding: welcome and first invitations"
slug: onboarding-network-invite
status: done
priority: 30
created_at: 2026-12-22
depends_on: [SPRINT-097]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [onboarding, web, networks, migration]
---

# SPRINT-098 — Network onboarding: welcome and first invitations

## Objetivo

The administrator of a new network is received by its own onboarding, once per network, and invites the first people or leaves it for later.

## Contexto

- Case `case_27e76e13-fcb8-4505-a4e2-9aecbe6d4fdb`, planning work `work_57942ac1-c532-42a7-809d-42751a250994`. Code read at `dev` 518d747.
- Screens (private to the user, who compares them in the PR): https://claude.ai/artifact/UF9zPajatE7ebzQZ86a7SN. The texts needed are in this file; the look is the current `cj-*` style.
- An instance account is never a member of a network (user, 2026-12-22). The general rule is `work_fc0f60b2-6fbd-4c46-a96d-2d947876b81b`, not this sprint.
- The networks context does not record whether a network went through an onboarding. Networks that exist today must not see it.
- `CreateInvitation` needs a member id, kind, roles and the admin flag; `InvitationLink.deliver/3` says whether the e-mail was sent.

## Alcance

### Dentro

- [x] Migration in the networks context: when the onboarding of a network ended. Existing networks are marked as ended.
- [x] An administrator of the network who opens `/n/:network` while it has not ended goes to `/n/:network/welcome`. Other members and other addresses are not affected.
- [x] Header of the network and two steps on top: invite your team, connect your agent.
- [x] Step 1: e-mails, one per line, up to 20. They join as Member; the member id comes from the e-mail, with a number when it is taken.
- [x] Valid lines are invited and the wrong ones stay in the box with their reason. Repeated e-mails count once.
- [x] E-mails sent are listed; those that could not be sent show their link to copy, with a notice that it is not shown again and lasts 7 days.
- [x] "I will do it later" and "Continue" lead to step 2, which for now is the current Connect screen and ends the onboarding.
- [x] R-ids (next free prefix) in `docs/SPEC.md` and `docs/SPEC_INDEX.md`; texts in English with their Spanish translation.

### Fuera

- Connecting the agent inside the onboarding (SPRINT-099).
- Choosing roles or areas per person; importing files.

## Plan de implementación

1. Migration, `migrations.lock`, domain and use cases to read and end it; tests first.
2. Gate and page.
3. Invitations.
4. Translations, docs.

## Decisiones ya tomadas

User, 2026-12-22:
- The network onboarding is separate from the instance one and runs with the account of its administrator.
- It appears in every new network, not only in the first one.
- Inviting can be skipped; without mail the links are copied by hand.

Proposed by the planner and not objected (correct if wrong):
- It ends once for the network, not once per administrator.
- Role `role:member`.
- A suspended network does not show it.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] After the migration every existing network is ended and a new one is not — migration test and `mix ddd.check_migrations`. Evidence: onboarding_migration_test.exs (ON21) and `mix ddd.check_migrations`: no issues.
- [x] The administrator is sent to the welcome; a member, an instance account and an administrator of another network are not, and cannot open or end it — tests. Evidence: welcome_live_test.exs ON19/ON20, network_onboarding_test.exs ON20.
- [x] Three valid lines, one wrong, one repeated and one already a member give the right invitations and reasons — LiveView test. Evidence: welcome_live_test.exs ON23.
- [x] Two e-mails with the same local part get different member ids — test. Evidence: welcome_live_test.exs ON24.
- [x] Links are shown when there is no mail and when sending fails, and not after reloading — tests. Evidence: welcome_live_test.exs ON25.
- [x] Skipping ends the onboarding and it does not come back — test. Evidence: welcome_live_test.exs ON27.
- [x] `mix gettext.check` and the accessibility tests pass. Evidence: verify-local.sh: gettext.check ok, accessibility tests pass.
- [ ] A person compares the screens with the design, desktop and mobile, in both languages — the PR, with screenshots.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

By hand, on a disposable installation and never on a real network:

- Create a second network from `/admin/networks`, join as its administrator and see the welcome.

## Riesgos y límites

- Invitation links are secrets: never in logs or in the address.
- Do not touch production, secrets or deployment configuration.
- Migrations, schema or public API changes: yes, one column that only adds; the previous version ignores it. Rolled back by leaving it unused.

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
- Start: 2026-12-23T01:50:12+01:00
- Branch: sprint/sprint-098-onboarding-network-invite
- Executor (2026-12-23): commits 9617bc5..161bac4 plus docs 8561a1f on `onboarding`. Verification with the local copy of
  verify.sh: all green (S3 not tested; web 303+838+336+373 passed, networks 196 passed, migrations check and rollback
  ok). Pending a person: the comparison with the design (screenshots taken outside the repo, desktop and mobile, es and
  en) and the check by hand on a disposable installation.
- Fix round 1 (2026-12-23): punctuation and invisible characters of a pasted list, several addresses on a line; the
  batch of e-mails leaves in a supervised task; links and tokens redacted in crash reports.
- Pre-existing, out of scope (not changed): two admins inviting at once can give the same member id to two open
  invitations (memberships are unique, so the second acceptance is refused as an invalid invitation; the welcome does
  not fail); a suspended network can still be invited to; `AccountAdminRole` takes a caller whose member id is
  `instance-admin` for the instance admin.
- End: 2026-12-23T02:15:38+01:00
- Orchestrator: one independent review (2 blockers), fixed in round 1 and checked in the diff. The `instance-admin` member id gives no extra permission by reading (that caller acts with its own permissions, which do not include those of accounts); it only confuses the admin log. The person's comparison of the screens is pending, in the final pull request.

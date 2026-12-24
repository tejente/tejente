---
id: SPRINT-105
title: "The instance account creates networks and invites only their first administrator"
slug: instance-names-only-first-admin
status: done
priority: 36
created_at: 2026-12-23
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [security, networks, accounts, web]
---

# SPRINT-105 — The instance account creates networks and invites only their first administrator

## Objetivo

The instance account creates networks and invites the first administrator of each one; it can no longer add
people to a network, create accounts for it or reset the passwords of its people.

## Contexto

- Case `case_7d0fcbd4-17e1-49b1-9c0b-40ec2f6bcfcb`, planning work `work_3f477fc6-352a-48aa-84bf-c00e0502724e`.
  Code read at `dev` 61dedbf, not tried in the app. SPRINT-106 does the onboarding part of the same case.
- SPRINT-100 (AUTH21) stops one account from being a platform account and a member at once. The instance
  account still reaches a network by other doors: it resets any member's password and receives the new one
  (AUTH15), creates accounts with a password it sees (AUTH14), adds members and administrators to any network
  (`AddMember`, `CreateInvitation`) and is always shown the invitation link.
- Paths below are under `tejente/`. In `apps/tejente_networks/lib/tejente/networks/memberships/application/`:
  - `Invitations.inviter/2` returns the network admin, or `instance-admin` for whoever holds
    `networks.membership.add`. Used by `CreateInvitation`, `AccountAdminRole`, `FindMemberUser` and
    `CheckMemberSlot`.
  - `CreateInvitation` with `first_admin: true` asks `SetupState` under a lock; that serves only the first
    network of the installation (ON16).
  - `WithdrawFirstInvitation` takes back an invitation made by `instance-admin` while the network has no member.
- `apps/tejente_web/lib/tejente_web/accounts_admin.ex` (`create`, `reset`, `preview`) has an `:instance_admin`
  branch. `ResetPassword`, `RevokeUserApiKeys` and `RevokeUserConnections` accept
  `accounts.user.reset_password_any`.
- `config/config.exs` lists the permissions of `instance_admin`. The platform role `admin` holds `:all`, so
  taking permissions from `instance_admin` does not limit it: the use cases must.
- Instance screens: `/admin/networks` (`AdminNetworksLive`), and `/admin/networks/:network/members`,
  `/admin/networks/:network/accounts/new` and `/admin/networks/:network/members/:actor/reset`. The last two
  LiveViews also serve the network admin under `/n/:network/…`.
- Password recovery by mail (PWR1-PWR7) and sign-in with a code (CL1-CL8) exist and do not change.
- Requirements that change: AUTH11, AUTH14, AUTH15, AUTH20, WB15, MB1, IV1, AH6, ON16, ON18, ADM1. ADR-032 is
  amended.

## Alcance

### Dentro

- **Rule in `networks`.** An actor who is not the admin of the network, by membership, may only invite its
  first administrator: a person, `admin: true`, `role:admin`. Refused when the network has a member with
  `admin`, or an open invitation with `admin`. It is asked inside the transaction, holding a lock of that
  network, so of two at once only one is made. Read the invitations before the memberships: an acceptance
  landing in between is then seen as one or the other.
- New permission `networks.membership.invite_first_admin` for that, declared in `Memberships` `Permissions` and
  given to `instance_admin` in place of `networks.membership.add`. The onboarding uses it too and keeps its own
  condition (ON16).
- `AddMember` answers only to the admin of that network, by membership, or to the system actor. Tests that
  seed members with an instance actor move to the system actor.
- `AccountAdminRole`, `FindMemberUser` and `CheckMemberSlot` answer only to the admin of the network. The
  `:instance_admin` branch of `AccountsAdmin` goes away.
- `accounts.user.reset_password_any` is removed, with its branches in `ResetPassword`, `RevokeUserApiKeys` and
  `RevokeUserConnections`. `instance_admin` also loses `accounts.user.create_temporary` and
  `accounts.user.reset_password`; it keeps `accounts.user.find`, which the onboarding needs.
- `WithdrawFirstInvitation` works for any network that has no administrator, only on open administrator
  invitations made by `instance-admin`.
- **`/admin/networks`.** Each network that is not deleted shows one of: no administrator, with the action "Name
  its administrator" (name and e-mail); invited, with "Withdraw the invitation"; or has an administrator, with
  no action about people. The form "Add a member" and the links "Members" and "Sign up with a password" go
  away. Suspend, resume, export, delete, create and AI costs stay as they are.
- The e-mail always gets an invitation, also when it already has an account: nobody is added without
  accepting. A platform account is refused with its reason, as in ON17.
- **The link.** Whoever invites as the instance sees the link only when no mail is configured. With mail, a
  failure says that it was not sent and offers to withdraw the invitation and make another; the link is not
  shown. This also holds for "Someone else" of the onboarding. Network admins see what they see today.
- The three routes under `/admin/networks/:network/…` listed above and `AdminMembersLive` are removed. The
  network-admin routes of the shared LiveViews stay.
- Texts in English with their Spanish translation.
- Docs: the requirements above; an amendment to ADR-032, or the next free ADR; `CONTEXT_MAP.md` if it names
  what is removed; and the README: how a network gets its first administrator, how a lost password is recovered,
  how to configure the instance's mail when there is none, and the three limits below.

### Fuera

- Confirming the e-mail of "Me, with another account" and the real test mail (SPRINT-106).
- SMTP (`case_d3f97862`) and mail per network (`case_7db406c6`).
- What a network admin may do about their people, over the web or MCP.
- Changing or removing existing members, administrators or invitations.
- The administrator of the instance from environment variables (`work_550ec9aa`).

## Plan de implementación

1. Tests first: the rule in `networks` (use cases and concurrency on Postgres), then `accounts`, then the web.
2. `networks`: permission, first-administrator rule with its lock, `WithdrawFirstInvitation`, `AddMember`,
   `AccountAdminRole`, `FindMemberUser`, `CheckMemberSlot`. Move the test seeds to the system actor.
3. `accounts` and `config/config.exs`: remove `reset_password_any` and its branches; permissions of
   `instance_admin`.
4. Web: `AccountsAdmin`, `AdminNetworksLive`, `InvitationLink`, the onboarding answer, routes and
   `AdminMembersLive`.
5. Gettext, `SPEC.md`, `SPEC_INDEX.md` if needed, `DECISIONS.md`, `CONTEXT_MAP.md` and README.

## Decisiones ya tomadas

- Ricardo, 2026-12-23 (chat): the instance account creates the network and invites only its first
  administrator, who invites members and may make them administrators. It does not enter or manage networks.
- Ricardo, 2026-12-23: it does not reset passwords of a network's people. They are recovered by mail. The
  instance may start without mail; when an administrator loses their password and there is none, the mail of the
  instance is configured then.
- Ricardo, 2026-12-23: the invitations made in the onboarding stay valid.
- Ricardo, 2026-12-23, accepting these proposals: with mail configured the instance does not see the link,
  without it it does; it may withdraw its invitation and send another while the first administrator has not
  joined, one open at a time; one single action in the networks screen, gone once there is an administrator;
  existing networks keep their people, and the instance keeps suspend, resume, export, delete and AI costs.
- Discarded: a server command to reset passwords of a network's people; annulling the onboarding invitations
  when the first administrator joins.
- Settled while planning, not asked: the members screen of the instance goes away, since it only served the
  actions removed; an e-mail with an account is invited instead of added at once; when sending fails with mail
  configured the link stays hidden; the limits also hold for the platform role `admin`.
- Limits to document: without mail, whoever sees the link of the first administrator could join with it;
  whoever controls the server or the database can always do more than the app; a network whose only
  administrator also loses their mailbox is not recovered from the app, so two administrators are recommended.
- Settled while implementing (none changes what the sprint states):
  - `networks.membership.add` is no longer declared: no use case checks it once `AddMember` asks the membership.
  - `networks.membership.invite_first_admin` is in the instance-level list that a `full` key never gets (AK1),
    where `networks.membership.add` was.
  - The system actor is not an admin by membership either, so `CreateInvitation` limits it the same way; tests
    that seeded member invitations with it now use the network's admin.
  - `WithdrawFirstInvitation` takes "open" literally (pending and not expired): an expired one already blocks
    nothing. It locks the invitation row, so an acceptance under way is seen first.
  - A network with an open administrator invitation the instance did not make is shown as invited, without the
    withdraw action.
  - A name already used in the network is answered beside the name field; no numbered variant is tried.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] In a network with an administrator, the instance account and an account with the platform role `admin` are
  refused by `CreateInvitation`, `AddMember`, `AccountsAdmin.create`, `AccountsAdmin.reset` and
  `AccountsAdmin.preview`, and nothing is written — use case and web tests for each.
- [ ] In a network without one, the instance account invites a person as administrator, and is refused any other
  kind, role or a member who is not an administrator — use case test.
- [ ] Two first-administrator invitations at once leave one, and an invitation made while another is being
  accepted never leaves two administrators — concurrency tests on Postgres.
- [ ] The instance account withdraws its open invitation and makes another; the old link stops working; once
  there is an administrator it can withdraw none — use case and LiveView tests.
- [ ] Invitations that were open before the first administrator joined, made in the onboarding or by the
  instance before this change, are still accepted — use case test.
- [ ] A network admin still invites, names administrators, creates accounts and resets non-administrators, and
  what was refused stays refused — the existing AUTH14, AUTH15, AUTH19, AUTH20, MB1 and IV tests pass without
  loosening their assertions.
- [ ] `/admin/networks` shows each of the three states with its action, and offers no other action about people —
  LiveView test.
- [ ] The three removed addresses answer 404 to the instance account, and `/n/:network/members/new-account` and
  `/n/:network/members/:actor/reset` still work for the network admin — web tests.
- [ ] With mail, the link is in no answer to the instance account, also when sending fails, in `/admin/networks`
  and in the onboarding; without mail it is shown once — web tests with the three results of the mail.
- [ ] `accounts.user.reset_password_any` is nowhere in `apps/*/lib` or `config` — `grep` with no output.
- [ ] An administrator of a network recovers their password by mail — the PWR tests pass unchanged.
- [ ] The README explains recovery with and without mail and the three limits — the reviewer reads it.
- [ ] `scripts/verify.sh` is green — real output in the PR.

## Verificación

```bash
cd tejente
mix format --check-formatted
mix compile --force --warnings-as-errors
mix credo --strict
mix test
scripts/verify.sh
```

And by hand, with the development server, for the person who reviews the PR (screenshots in its description):

- As the instance: create a network, name its administrator, withdraw, name another, accept in another browser.
- Expected result: once accepted, the row offers nothing about people.

## Riesgos y límites

- What could break: about 45 test files seed members through `AddMember` or an instance actor. Change who
  seeds, never what a test asserts about permissions.
- A person who belongs to two networks was reset only by the instance. Now they recover by mail only; without
  mail, it has to be configured. Say so in the README and in the refusal the network admin reads.
- Before removing `reset_password_any`, check that no stored key or role can hold it; if one can, an unknown
  permission must not stop the start.
- What must not be touched: memberships, administrators and invitations already stored.
- Migrations, schema or public API changes: none expected. The permissions of a role are configuration, so
  going back is deploying the previous version.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start: 2026-12-23 (chain SPRINT-105..111 on one branch, by the user's request)
- Branch: sprint/chain-105-111
- Worktree: ../tejente-chain-105-111
- Executor agent: sprint-executor (sonnet)
- PR: https://github.com/tejente/tejente/pull/49 (single PR for the chain)
- CI:
- Review: sprint-reviewer, no blockers left; findings fixed before the next sprint
- Merge (commit):
- End: 2026-12-24
- Notes / blockers: auto_merge false; left for human review

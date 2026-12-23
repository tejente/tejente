---
id: SPRINT-100
title: A platform account is never a member of a network
slug: platform-accounts-outside-networks
status: done
priority: 36
created_at: 2026-12-22
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [security, accounts, networks]
---

# SPRINT-100 — A platform account is never a member of a network

## Objetivo

No account can hold a platform role and belong to a network at the same time, whichever way it is tried. Whoever needs both uses two accounts.

## Contexto

- Case `case_9cd03b9d-196d-4141-bca0-8c438d0f974b`, planning work `work_c1183846-d975-4a4f-8050-97b967b06d55`. Code read at `dev` 518d747.
- ADR-032 says the instance admin has no membership, but nothing prevents it: `AddMember` and `AcceptInvitation` do not look at the roles of the account, and `GrantRole` does not look at its memberships.
- `GrantRole` is used by `GrantRoleByEmail`, which the start (`TEJENTE_ADMIN_EMAIL`) and `Release.make_instance_admin/1` call.
- `networks` and `accounts` have their own Repo on the same database and never call each other. Precedent of a port implemented in the web: `TejenteWeb.AreaConfigValidator`.
- `McpHelpers.member/6` gives every member of the MCP tests the account role `admin`, and `first_admin_test` promotes an account registered from an invitation: both depend on what this sprint forbids.

## Alcance

### Dentro

- [x] Platform account: one with any configured role (`instance_admin`, `admin`, `operator`). `default_roles` must stay empty, checked at start with the rest of the roles.
- [x] `AddMember` and `AcceptInvitation` refuse a platform account. The invitation stays open.
- [x] `GrantRole` refuses a platform role to a member of any network that is not deleted, suspended ones included.
- [x] Each context asks through its own port; the web implements both with use cases of the other context.
- [x] Both sides take the same PostgreSQL transaction lock, by account, before asking, and keep it until they commit.
- [x] Creating an account for a network (`AccountsAdmin.create`) is refused before it revokes any agent.
- [x] Start: when `TEJENTE_ADMIN_EMAIL` belongs to a member, the application starts, does not grant the role and logs what to do. Any other failure stops the start as today.
- [x] `make_instance_admin/1` answers that the account belongs to a network and a different one is needed.
- [x] Messages: the account itself (invitation page) and the instance admin read that two accounts are needed. A network admin, on the web and over MCP, reads only that this account cannot be a member.
- [x] Test helpers and tests stop mixing both. `docs/SPEC.md`, its index, an amendment to ADR-032, the README, and the help of the `member` tool if it changes.

### Fuera

- Separating accounts that already hold both: the user says there are none.
- The instance admin resetting the password of a member, or adding a new account to a network in use (its own case).
- The password of the administrator from the environment (`work_550ec9aa-6b43-4166-812b-0d88e8dc6b95`).
- Warning when inviting an address of a platform account.

## Plan de implementación

1. Make the test helpers create members without account roles; the suite stays green before any rule exists.
2. Ports, lock and refusal in `networks`; tests first.
3. The same in `accounts`; start and operator command.
4. Adapters, messages on web and MCP, translations.
5. Race test with real connections; docs.

## Decisiones ya tomadas

User, 2026-12-22:
- An instance account is never a member of a network, neither its admin nor a plain member. They are two accounts.
- No account holds both today, so nothing is migrated; it only has to be blocked.

Proposed by the planner and not objected (correct if wrong):
- The rule covers every platform role, not only `instance_admin`.
- Changing side is allowed after leaving the other one: the rule forbids having both at once.
- The start warns and goes on: a wrong address must not take an installation down.
- A network admin is not told that an address is a platform account.
- When inviting, nothing is said: the refusal comes when accepting.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Adding an account with each of the three roles is refused by the use case, `/admin/networks`, the account form and the `member` tool — tests.
- [x] A platform account that accepts an invitation gets the explanation and no membership, and another account can still accept it — controller test.
- [x] Granting each role to a member is refused, also in a suspended network; it works once they left or the network was deleted — tests.
- [x] Revoking the role lets the account join a network — test.
- [x] With `TEJENTE_ADMIN_EMAIL` of a member the start goes on, the role is not granted and the log says so without the password — test.
- [x] Granting and joining at the same time, in both orders, never leave both; the second waits and is refused — test with real connections, as `role_race_test`.
- [x] A refused creation revokes no key or connection — test.
- [x] The answer to a network admin does not say that the account is a platform one — tests on web and MCP.
- [x] No test helper creates a member with an account role — `grep` and the suite.
- [x] A configuration with `default_roles` not empty stops the start — test.

Evidence (2026-12-23): `apps/tejente_web/test/tejente_web/platform_accounts_test.exs` (21 passed, real connections), the `AUTH21` tests of `invitations_test.exs` and `user_use_cases_test.exs`; `grep 'create_user(\[' apps/tejente_web/test/support` finds nothing. Full verification: every test passed with `--include outbox_e2e` (web 685+390+374+344, other apps 2388 and 178; S3 not tested); credo found one unsorted alias, fixed and re-run clean; `ddd.check_migrations` and the rollback passed. Not done: the check by hand on a disposable installation.

## Verificación

```bash
cd tejente
scripts/verify.sh
mix test --include outbox_e2e
```

By hand, on a disposable installation: add the instance account to a network from `/admin/networks` and open an invitation with it. Expected: both refused with the explanation.

## Riesgos y límites

- Many MCP tests may rely on the role `admin` of the helper. If one needs it to pass, find which permission it was hiding; do not loosen the rule.
- A transaction holds one connection while it asks through the other Repo: only for these rare operations, and always the lock first.
- The lock only works because both contexts share the database; the amendment to ADR-032 must say so.
- Behaviour change: the start and the operator command stop promoting accounts that are members.
- Do not touch production, secrets or deployment configuration.
- Migrations, schema or public API changes: no migration; the `member` tool gains one refusal.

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
- Start: 2026-12-23T00:41:04+01:00
- Branch: sprint/sprint-100-platform-accounts-outside-networks
- Fix round 1 (2026-12-23), from the independent review:
  - Blocker "`mix setup` fails on an empty database because `seeds.exs` cannot load `TejenteWeb.NetworkMemberships`": **not reproduced**, nothing changed. On a throwaway `tejente_dev` on port 5436 with a fresh build path, `mix setup` (twice), `mix ecto.setup` and `mix do --app tejente_accounts ecto.setup` from the umbrella root all passed; every app is compiled before the seed and the port runs. `mix ecto.setup` inside `apps/tejente_accounts` fails in `config/runtime.exs` before reaching the seed, as on `dev`.
  - Hardening done: only grant and revoke write the roles of an existing account (`save_roles/1`), and `RevokeRole` takes the account lock.
  - Finding, not changed: no key of an ordinary network admin gets `knowledge.entity.trust`, neither before nor after this sprint (it needs an account role); the web form works. For the user to decide.
  - `scripts/seed_map_benchmark.exs` fails on `role_not_in_catalog` before adding members (it never fills the role catalog); not from this sprint, not changed. Its `AddMember` start-up path works.
- End: 2026-12-23T01:17:09+01:00
- Orchestrator: one independent review; its blocker (`mix setup` on an empty database) did not reproduce when run twice. Hardening of the roles write added in round 1 and checked in the diff.

---
id: SPRINT-097
title: "Instance onboarding: first network and its administrator"
slug: onboarding-first-network
status: done
priority: 31
created_at: 2026-12-22
depends_on: [SPRINT-096, SPRINT-100]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [onboarding, web, networks]
---

# SPRINT-097 — Instance onboarding: first network and its administrator

## Objetivo

The instance account creates the first network and leaves it with an administrator that is a different account: its owner enters with it at once, or another person receives an invitation.

## Contexto

- Case `case_27e76e13-fcb8-4505-a4e2-9aecbe6d4fdb`, planning work `work_57942ac1-c532-42a7-809d-42751a250994`. Code read at `dev` 518d747.
- Screens (private to the user, who compares them in the PR): https://claude.ai/artifact/UF9zPajatE7ebzQZ86a7SN. The texts needed are in this file; the look is the current `cj-*` style.
- An instance account is never a member of a network (user, 2026-12-22). The general rule is SPRINT-100: reuse its check, do not write another.
- `CreateNetwork` takes id and name; the id is a slug and cannot change later. `CreateInvitation` with `admin: true` is how the instance account gives a network its first administrator.
- A LiveView cannot write the session cookie: accounts are created and signed in from a controller, as `UserRegistrationController` does.
- `InvitationLink.deliver/3` returns the link and whether the e-mail was sent.

## Alcance

### Dentro

- [x] Step 2: name and address. The address follows the name (lower case, no accents) until it is edited; says that it cannot be changed later. A taken address, also by a deleted network, is explained on the field.
- [x] Step 3, "Me, with another account": name, e-mail, password and acceptance of the terms. Creates the account, makes it administrator of the network, ends the instance session and enters the network with the new one.
- [x] Step 3, "Someone else": name and e-mail. Creates the invitation as administrator and shows step 4: sent by e-mail, or the link to copy when there is no mail or it failed, and the way to `/admin/networks`.
- [x] The e-mail of the instance account, or of any account with instance permissions, is refused in both ways with the reason.
- [x] Resume: with exactly one network, active, without members or open invitations, `/setup` opens step 3 for it. With a member or an open invitation the onboarding is over.
- [x] "Back" from step 2 to the checks; no way back once the network exists.
- [x] R-ids (next free prefix) in `docs/SPEC.md` and `docs/SPEC_INDEX.md`; texts in English with their Spanish translation.

### Fuera

- The general rule that an instance account is never a member (SPRINT-100).
- Language, areas or sector templates for the network; the network onboarding (SPRINT-098).
- Redesign of `/admin/networks`.

## Plan de implementación

1. State of the onboarding from the networks, members and invitations; tests first.
2. Step 2.
3. Step 3 with its controller, and step 4.
4. Journey test of the whole instance onboarding, translations, docs.

## Decisiones ya tomadas

User, 2026-12-22:
- The instance account and the administrator of the network are always two accounts, with different e-mails.
- The person who installs may create the second account there and enter directly, or name somebody else.

Proposed by the planner and not objected (correct if wrong):
- No new state is stored: the step is derived.
- The first administrator goes through the existing invitation (create, register, accept) so that names, limits and the admin log stay in one place; if registering fails the invitation is revoked and the step can be repeated.
- They get the role Admin of the network. The member id comes from the name; the typed name is the display name.
- The instance session is revoked on the server, not only replaced in the browser.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] Creates the network with the derived and with an edited address; refuses a taken one — LiveView test. Evidence: `network_step_test.exs` (ON11, ON12).
- [x] "Me": the new account is administrator and the only member, the browser is signed in as it, and the old instance token no longer opens anything — controller test. Evidence: `administrator_test.exs` (ON15 Me).
- [x] An existing e-mail, the instance e-mail in another letter case, a weak password and unaccepted terms are refused without leaving an account, a member or an open invitation — tests. Evidence: `administrator_test.exs` (ON15 refuses, ON17).
- [x] "Someone else": the invitation is for an administrator, and the link is shown when there is no mail and when sending fails — tests. Evidence: `administrator_test.exs` (ON18).
- [x] Leaving after step 2 and signing in again opens step 3 with no second network; two submissions at once create one network and one administrator — tests. Evidence: `network_step_test.exs` (ON13, ON11), `concurrency_test.exs` with real connections.
- [x] The endpoint that creates the administrator is refused to other accounts, and once the network has a member or an open invitation — tests. Evidence: `administrator_test.exs` (ON16).
- [x] The journey (sign in, checks, network, administrator, inside the network) passes in English and Spanish — test. Evidence: `journey_test.exs` (en, es).
- [ ] A person compares the screens with the design, desktop and mobile — the PR, with screenshots.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

By hand, on a disposable installation and never on a real network:

- Complete both ways of step 3; in the second, open the link in another browser and join.

## Riesgos y límites

- The new endpoint creates an administrator account: it must check the permission and the state of the network on every call.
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
- Start: 2026-12-23T01:17:09+01:00
- Branch: sprint/sprint-097-onboarding-first-network
- Known limit: in "Someone else" the typed name gives the member id and is not kept as the display name (invitations carry no name; keeping it needs a schema change, out of scope).
- Known limit: a process killed between the invitation and the registration leaves the network with an open invitation nobody holds. It is recovered from `/admin/networks` by adding the administrator with another member id, or when the invitation expires.
- End: 2026-12-23T01:50:12+01:00
- Orchestrator: one independent review without blockers and one polish round. The person's comparison of the screens is pending, in the final pull request of `onboarding`.

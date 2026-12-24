---
id: SPRINT-118
title: Networks born from open registration expire, with notice, and take their account with them
slug: expiry-of-open-networks
status: done
priority: 50
created_at: 2026-12-24
depends_on: [SPRINT-116]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [networks, accounts, privacy]
---

# SPRINT-118 — Networks born from open registration expire, with notice, and take their account with them

## Objetivo

The instance account can give the networks of open registration a life in days. Their administrators are told before, and when it ends the network, its key and the account that created it are deleted.

## Contexto

Requested by Ricardo on 2026-12-24. Case `case_47307f37-d418-4d20-afdd-84f19525ce71`, planning work `work_8e837db7-60ab-4cbb-9a63-6ae56fa984fa`. Code read at `feat/onboarding-sign-out` 5e59a4a (`dev` 80f7d53 plus SPRINT-114 and SPRINT-115). All paths are under `tejente/`.

- `DeleteNetwork` deletes the settings, members, invitations, roles, mail and AI key, and `knowledge` purges its rows and files with the delivery of the event (TN10, ADR-119). The row of the network stays as a tombstone and its id cannot be used again.
- There is no way to delete an account. Sessions and API keys hang from `accounts.users` with `on_delete: :delete_all`; OAuth pins and connections and the sign-in codes keep `user_id` with no reference.
- The scheduled processes of today belong to `knowledge` and run per network. `networks` has none.
- What lets a person into their account goes by the mail of the network only in some cases (ML8); these notices are of the instance.

## Alcance

### Dentro

- **Setting of the instance**: life in days of the networks of open origin, 0 for never (the default), on the page of SPRINT-116.
- **The date is fixed when the network is created.** Changing the days affects only the new ones.
- **Step 1 of the sign-up** says how many days the network lasts, that it is deleted afterwards and that a notice comes before. With 0 days it says nothing.
- **The instance account** sees the date in `/admin/networks` and may put it off or remove it. It leaves an entry in the admin log.
- **Notices by mail** to the administrators of the network, 7 days and 1 day before, once each, with the date and that it cannot be undone. A network with a shorter life gets those that fit.
- **Notice on every screen** of the network to its administrators during the last 7 days.
- **On the date**, a process deletes the network as `DeleteNetwork` does, and then the account that created it if it belongs to no other network that is not deleted. One server does it at a time, and a failure is tried again.
- **Never without notice**: if the notice of 1 day before could not be sent, the deletion waits until one goes out and a day passes. The page of the instance says which networks wait for this.
- **Deleting an account** in `accounts`: its sessions, keys, OAuth connections, codes and requests go with it, and its e-mail can register again. A platform account is never deleted this way. It publishes an event with ids only.
- Texts, `docs/SPEC.md` and its index, `CONTEXT_MAP.md`, the ADR of SPRINT-116 and README.

### Fuera

- A person deleting their own account when they want.
- Deleting the accounts of the people invited to the network: only the one of who created it.
- Expiry of the networks that the instance creates.
- Recovering a network after it was deleted.
- Exporting the knowledge of a network: today only its configuration is exported, and only by the instance account (TN6). The notice must not promise it.

## Plan de implementación

1. `networks`, tests first: the date, its change by the instance, the process and the notices sent.
2. `accounts`: deleting an account.
3. `web`: the join of both contexts, the mails, the notice on the screens and the page of the instance.
4. Gettext and docs; `mix ddd.check_migrations --lock` after the review.

## Decisiones ya tomadas

- Ricardo, 2026-12-24 (the idea): configurable in days, 0 for never; on expiry the network and the key are deleted.
- Ricardo, 2026-12-24, accepting these recommendations: notices 7 days and 1 day before; the account of who created it goes too if it is in no other network; the instance may put the date off; changing the days affects only new networks.
- Settled while planning, not asked: nothing is deleted without a notice sent; the accounts of the invited people stay; networks created before this sprint do not expire unless the instance gives them a date.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] With 0 days nothing expires — test.
- [ ] A network created with a life keeps its date when the setting changes; the instance account puts it off and removes it, and nobody else can — tests.
- [ ] Each notice goes out once, also with two servers and after a restart — tests with real PostgreSQL.
- [ ] On the date the network, its key, its rows and its files are gone, and the account of who created it too — end to end test.
- [ ] The account stays if it belongs to another network, suspended ones included, or is a platform account — tests.
- [ ] If the notice could not be sent the network is not deleted, and the instance sees it — test.
- [ ] Putting the date off while the process runs never deletes the network — test with real PostgreSQL.
- [ ] A deleted account has no session, key, OAuth connection or code left, and its e-mail registers again — tests.
- [ ] A network of the instance is never deleted by the process — test.

## Verificación

From `tejente/`:

```bash
scripts/verify.sh
```

- By hand, before the merge: Ricardo sees the notice, the mail and the page of the instance.
- Expected result: the date is clear, and it says that the deletion cannot be undone.

## Riesgos y límites

- What could break: this deletes data by itself and cannot be undone. The origin of the network and the date are read again under its lock just before deleting.
- Deleting an account touches several tables; none may keep its e-mail.
- Backups keep the data until they rotate: say it in the README.
- Migrations: yes, expand-only. The previous version deletes nothing.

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
- Notes / blockers: OR12 to OR15. `networks` did have a scheduled process (the roles that end), against what the context says: the new one shares its lock. A notice may go out twice if the server dies between sending it and noting it. Still to do by hand: Ricardo sees the notice, the mail and the page.
- PR: https://github.com/tejente/tejente/pull/51
- End: 2026-12-24T15:56:53+01:00

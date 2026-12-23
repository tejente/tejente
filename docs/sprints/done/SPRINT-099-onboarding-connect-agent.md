---
id: SPRINT-099
title: "Network onboarding: name the agent, listen and see it connected"
slug: onboarding-connect-agent
status: done
priority: 29
created_at: 2026-12-22
depends_on: [SPRINT-098]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [onboarding, web, mcp]
---

# SPRINT-099 — Network onboarding: name the agent, listen and see it connected

## Objetivo

The administrator names their agent, gets its first full key ready to paste, and the screen says by itself when the agent has connected.

## Contexto

- Case `case_27e76e13-fcb8-4505-a4e2-9aecbe6d4fdb`, planning work `work_57942ac1-c532-42a7-809d-42751a250994`. Code read at `dev` 518d747.
- Screens (private to the user, who compares them in the PR): https://claude.ai/artifact/UF9zPajatE7ebzQZ86a7SN. The texts needed are in this file; the look is the current `cj-*` style.
- An instance account is never a member of a network (user, 2026-12-22). The general rule is `work_fc0f60b2-6fbd-4c46-a96d-2d947876b81b`, not this sprint.
- `last_used_at` of a key is empty until its first use and is written on that first call (`FindActorByApiKey`). That is the signal: nothing new is stored.
- `TejenteWeb.Connect.Clients` holds the clients and what to paste in each; `claude` and `chatgpt` only support OAuth. OAuth connections keep their own `inserted_at` and `last_used_at`.
- `ConnectLive` refreshes every 30 s: too slow to wait in front of it.
- `CreateApiKey` with `full: true` acts with the current permissions of its owner; 90 days is its default.

## Alcance

### Dentro

- [x] Step 2a: choose the assistant and write the name of the agent. "Create key and connect" creates a full key of 90 days for this network, and says so before.
- [x] Step 2b: what to paste, from `Connect.Clients`, with a copy button; notice that the key is not shown again; "Listening. Waiting for <name>…" with what to ask the assistant.
- [x] While it waits, and only then, it looks every 2 or 3 seconds. On the first use it changes by itself to "connected": agent, on whose behalf, permissions, expiry, a first request to copy and "Enter the network".
- [x] Reload: it keeps listening to the same key without showing it, and offers to create another, which revokes the previous one if it was never used.
- [x] Claude and ChatGPT: no key and no name; it shows the address to add and listens for a new OAuth connection of this person in this network. Without mail, or with OAuth off, they are disabled with the reason.
- [x] "I will do it later" ends the onboarding and enters the network. Connecting ends it too.
- [x] R-ids (next free prefix) in `docs/SPEC.md` and `docs/SPEC_INDEX.md`; texts in English with their Spanish translation.

### Fuera

- Changes to the current Connect screen, beyond sharing components with it.
- Telling the clients apart by what they say about themselves; push notices instead of looking every few seconds.
- New MCP tools.

## Plan de implementación

1. Extract from `ConnectLive` what both screens share, without changing it.
2. Name and key; tests first.
3. Waiting and connected, for keys and for OAuth.
4. Journey test of the network onboarding, translations, docs.

## Decisiones ya tomadas

User, 2026-12-22:
- The person writes the name, confirms, a first full key is created, and the screen listens until the agent connects.
- The design of the screens is approved.

Proposed by the planner and not objected (correct if wrong):
- The address carries the id of the key, never the key, so that a reload can go on; the id only works for its owner and network.
- Any authenticated call of the key counts as connected.
- With OAuth the name is the one the assistant gives.
- The first request suggested is to create the first areas: a network is born without any.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] The key created is full, of 90 days, for this network and with the given name; an empty name is refused — test. Evidence: `welcome_agent_live_test.exs` ON29 (one full key of 90 days with the name; empty and 81 characters refused).
- [x] A real MCP call with the key changes the waiting screen to connected in less than 5 s, without touching the page — test through the MCP endpoint. Evidence: ON32, through the MCP endpoint served by Bandit, at the real 2.5 s interval, within 5 s; also `journey_test.exs` ON36.
- [x] A call with another key, or of another person, does not — test. Evidence: ON32 (another key of the same person and a key of another one).
- [x] After reloading, the page does not contain the key; creating another revokes the previous one when unused and keeps it when used — tests. Evidence: ON30 (no key in the page or the address; unused revoked, used kept).
- [x] The id of a key of another person or network is ignored — test. Evidence: ON31 (other person, other network, read, 30 days, revoked, unsigned, malformed).
- [x] Claude and ChatGPT create no key, change to connected with a new OAuth connection, and are disabled with the reason without mail or with OAuth off — tests. Evidence: ON34 and ON35.
- [x] It stops looking once connected or when the page is closed — test. Evidence: ON33 (counts the reads of the store after connected and after closing).
- [x] The tests of `ConnectLive` pass unchanged, and so do `mix gettext.check` and the accessibility tests. Evidence: `connect_live_test.exs` untouched and passing; `mix gettext.check` ok; `screens_accessibility_test.exs` passing, step 2 added.
- [ ] A person connects a real agent on a disposable installation, and compares the screens with the design, desktop and mobile, in both languages — the PR, with screenshots.

## Verificación

```bash
cd tejente
scripts/verify.sh
```

By hand, on a disposable installation and never on a real network:

- Create the key, paste it in Claude Code, ask who I am, and see the screen change by itself.

## Riesgos y límites

- A full key can do what its owner can: it appears once, never in logs, in the address or in the saved state of the page.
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
- Start: 2026-12-23T02:15:38+01:00
- Branch: sprint/sprint-099-onboarding-connect-agent
- Executor (2026-12-23): commits after d5751ba on `onboarding`. Verification with the local copy of verify.sh: format,
  compile, gettext.check, boundaries and tests passed (web 355+423+772+333, other apps 2388, networks 196; S3 not
  tested); credo failed on one alias order, fixed, then `mix credo --strict` (no issues), the affected tests (104
  passed), `mix ddd.check_migrations` and rollback/migrate run on their own.
  Pending a person: a real agent on a disposable installation and the comparison of the screens (screenshots outside
  the repo, desktop and mobile, es and en).
- Where who leaves step 2 comes back: step 1 (nothing about step 2 is stored; the id lives only in the address). If
  they then create a key again, the earlier unused one stays and can be revoked on the Connect screen. An agent that
  connects while no step 2 page is open does not end the onboarding until its address is opened again, or "later".
- The address carries the key id signed by the server (the same for the OAuth baseline), so a crafted link cannot
  name another key of the person.
- Left as they are: revoking the unused key reads and then revokes (a first call in between is served, then the key
  revoked); a call of the new key to the MCP of another network is refused but counts as its first use
  (`FindActorByApiKey`); the look reads the person's keys of this network with `ListApiKeys`.
- Review (2026-12-23): independent, no blockers, 104 focused tests passed. The full verification ended `FAILED: credo` (alias order, fixed in 8b598c1) and was not run again: it is pending.
- Pending polish from the review, in `welcome_agent_live.ex`: (1) read `email_off` again in `create`; (2) "create another" with Claude or ChatGPT leaves the unused full key alive without saying so; (3) picking another assistant there changes the text of what is still awaited; (4) a store error after the key is committed crashes the page and leaves a key never shown; (7) focus after "Create another key" and the name error in `aria-describedby`.
- Pending: walk through the whole onboarding in a real browser. Only the sign-in and step 1 were seen, on a disposable server whose document store was not configured, so the check answered "error" as it should.
- Fix round 1 (2026-12-23, after merging SPRINT-094): done the review's points 1 to 4 and 7, "connected" without
  "has just entered" for OAuth, and the system check aligned with the `tejente` command (`sudo`, one `restart` per
  row, no `config set` of what the compose sets; SPEC ON6, README "Install on a server").
- Noted, not changed: two tabs can create two keys; the list of known connections signed into the OAuth address
  grows with them.
- Verification of the fix round (local copy of verify.sh, S3 not tested): the run ended `FAILED: tests` because web
  partitions 1 and 2 did not start (the script asks for 300 connections and the test Postgres allows 100). Compile,
  format, credo, gettext.check, boundaries, partitions 3 and 4 and the other apps passed in that run; partitions 1
  and 2 (355 and 432 tests), `mix ddd.check_migrations` and rollback/migrate passed afterwards, one at a time, on the
  same code. No single run ended "all green".
- End: 2026-12-23T04:10:03+01:00
- Closed (2026-12-23): the pending polish above is done, and SPRINT-094 was merged into the branch: the system check now names the commands the installed `tejente` accepts, and what failed in the document store is written in the log (5d850cd). The full verification ended all green in one run (297 s, S3 not tested).
- Walked through in a real browser on a disposable server: check, network, administrator (the instance e-mail is refused), invitations from a messy list, key, reload while waiting, connected after a call to the MCP endpoint, network entered and no more onboarding. The call was made by hand, not by a real assistant: that and the comparison of the screens are left to a person, in the pull request.

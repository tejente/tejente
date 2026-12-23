---
id: SPRINT-099
title: "Network onboarding: name the agent, listen and see it connected"
slug: onboarding-connect-agent
status: running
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

- [ ] Step 2a: choose the assistant and write the name of the agent. "Create key and connect" creates a full key of 90 days for this network, and says so before.
- [ ] Step 2b: what to paste, from `Connect.Clients`, with a copy button; notice that the key is not shown again; "Listening. Waiting for <name>…" with what to ask the assistant.
- [ ] While it waits, and only then, it looks every 2 or 3 seconds. On the first use it changes by itself to "connected": agent, on whose behalf, permissions, expiry, a first request to copy and "Enter the network".
- [ ] Reload: it keeps listening to the same key without showing it, and offers to create another, which revokes the previous one if it was never used.
- [ ] Claude and ChatGPT: no key and no name; it shows the address to add and listens for a new OAuth connection of this person in this network. Without mail, or with OAuth off, they are disabled with the reason.
- [ ] "I will do it later" ends the onboarding and enters the network. Connecting ends it too.
- [ ] R-ids (next free prefix) in `docs/SPEC.md` and `docs/SPEC_INDEX.md`; texts in English with their Spanish translation.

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

- [ ] The key created is full, of 90 days, for this network and with the given name; an empty name is refused — test.
- [ ] A real MCP call with the key changes the waiting screen to connected in less than 5 s, without touching the page — test through the MCP endpoint.
- [ ] A call with another key, or of another person, does not — test.
- [ ] After reloading, the page does not contain the key; creating another revokes the previous one when unused and keeps it when used — tests.
- [ ] The id of a key of another person or network is ignored — test.
- [ ] Claude and ChatGPT create no key, change to connected with a new OAuth connection, and are disabled with the reason without mail or with OAuth off — tests.
- [ ] It stops looking once connected or when the page is closed — test.
- [ ] The tests of `ConnectLive` pass unchanged, and so do `mix gettext.check` and the accessibility tests.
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

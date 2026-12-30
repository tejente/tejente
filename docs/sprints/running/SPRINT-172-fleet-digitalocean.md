---
id: SPRINT-172
title: tejente-fleet creates and removes the server in DigitalOcean
slug: fleet-digitalocean
status: running
priority: 43
created_at: 2026-12-29
depends_on: [SPRINT-171]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [fleet, opentofu, digitalocean]
---

# SPRINT-172 — tejente-fleet creates and removes the server in DigitalOcean

## Objetivo

With a token of DigitalOcean, `create` also makes the server, its firewall and its address, and `destroy` removes them without losing the data by mistake.

## Contexto

Read first `docs/fleet-design.md`: the whole design, the folder and the rules that hold in every sprint. Agreed with Ricardo in the chat of 2026-12-29; case `case_b8506647-c7de-431a-b8c2-207286184f04`, planning work `work_7b1c0a14-475c-4b6a-9f79-7cf32f6af628`. Code read at `dev` fb57627, not run.

- In DigitalOcean, changing `user_data` or `ssh_keys` recreates the droplet, with its data.
- The state is encrypted by OpenTofu, with its passphrase in `TF_ENCRYPTION`; the token goes in the environment.
- The server and the DNS may be in different accounts.

## Alcance

### Dentro

- Two modules in `deploy/fleet/digitalocean/`, each with its state and the token of its account. `server`: droplet, reserved IP, firewall and weekly backups of the droplet. `dns`: the record of the instance.
- Droplet: Ubuntu LTS, 4 GB and 2 vCPU by default, never less than 2 GB, monitoring, tags `tejente-fleet` and the name.
- Firewall: 80/tcp, 443/tcp and 443/udp open, and 22 open or only for the addresses that the account lists. SSH only with a key, set by `user_data`, which carries no secret.
- The SSH public keys of the account are registered in DigitalOcean when they are not there; `user_data`, `ssh_keys` and `image` are ignored after creation.
- State and plan encrypted, with `enforced`, in the folder; the lock file of the providers goes with the module.
- Before applying: what will be created, its price per month taken from the API, and a yes. If something fails later, it says that the server already costs money and how to remove it.
- The guard: every plan is read in JSON, and one that deletes or replaces a droplet or its IP is refused outside `destroy`.
- Domain: the record is created when the base domain is in the account of the DNS; otherwise it is said, as in SPRINT-171.
- `destroy`: last backup, downloaded and opened (SPRINT-173 brings the reading: here, checked in the store); shows what is removed; asks to type the name; removes DNS and server; moves the record to `archived/`, recovery key included. If the backup cannot be made, it stops, and `--without-backup` needs another confirmation.
- `destroy` of a server of the user's own: last backup, stops Tejente and archives. It removes no data, and says how to do it.

### Fuera

- Other providers, Spaces for the documents, load balancers, changing the size from the fleet.
- Removing backups of the store in `destroy`: it says where they are.

## Plan de implementación

Tests first in each step.

1. Modules, with `tofu test` and a simulated provider.
2. States, plans and guard.
3. `create` in the account of type `digitalocean`.
4. `destroy`.
5. A stand-in of the DigitalOcean API for keys and prices.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (chat): OpenTofu; one state for each client; SSH open with a key only, with an optional list of addresses; deleting with a last backup and typing the name; the price shown and confirmed before creating.
- Settled while planning, not asked: two states for each instance, so that a token of one account never reaches the other.
- Settled while planning, not asked: weekly backups of the droplet are on by default, 20 % over its price, and can be turned off in the account: they are a second way out, not the backup.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] The plan has exactly the resources of the scope, with their ports, tags and size, for the default account and for one with a list of addresses — `tofu test`, with no token.
- [ ] A change of `user_data`, SSH keys or image in the account plans nothing on an existing droplet — `tofu test`.
- [ ] A plan that deletes or replaces the droplet is refused in every command but `destroy` — test with the JSON of such a plan.
- [ ] Neither state nor plan can be read without the passphrase, and neither they nor `user_data` have the token, the OpenRouter key or the password — test.
- [ ] With the token of the DNS wrong, the server stays recorded and the next run goes on without making another — test.
- [ ] `destroy` with a failed backup, or with another name typed, removes nothing — tests.
- [ ] After `destroy`, the recovery key is still in `archived/` — test.

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
deploy/fleet/tofu_test.sh
deploy/fleet/fleet_e2e.sh
```

- By hand, before the merge and with Ricardo's yes to the spending: `create` and `destroy` of a droplet in an account only for tests, and in the panel nothing is left.

## Riesgos y límites

- What runs on the computer follows the rules of portability of `docs/fleet-design.md`; it is tested on Linux only, and on macOS in SPRINT-174.
- What could break: nothing of an existing installation; it is all new.
- It creates things that cost money: the executor runs nothing against the real API. That is only done by hand.
- The first connection trusts the host key that the new droplet shows.
- Migrations, schema or public API changes: no.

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
- Start: 2026-12-30T16:11:39+01:00
- Branch: feat/tejente-fleet

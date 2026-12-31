---
id: SPRINT-178
title: tejente-fleet asks for the mail of an instance, and what the first real droplet found
slug: fleet-mail-and-first-droplet
status: running
priority: 41
created_at: 2026-12-31
depends_on: [SPRINT-177]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: S
tags: [fleet, shell, mail]
---

# SPRINT-178 — tejente-fleet asks for the mail of an instance, and what the first real droplet found

## Objetivo

An instance can leave `create` with its mail working, and `create` on DigitalOcean goes from the first question to the end with no question that is not needed.

## Contexto

Read first `docs/fleet-design.md`. On 2026-12-31 Ricardo created the first real droplet with `tejente-fleet`. It worked, with a real domain, certificate and backup, and showed this:

- The mail has to be set by hand on the server (`docs/FLEET.md`, "Mail, on DigitalOcean"). Ricardo asked for the key of Resend as an optional question.
- The account had the public key that `prepare` makes for this computer. `create` registered it in the droplet, and then tried to enter without it: `Permission denied`, and an offer of `prepare` that was not needed.
- An empty answer to `Are they stored? (yes)` ended the command.
- An interrupted `create` first spoke of what costs money and of `destroy`, and only then, between brackets, of running it again.

## Alcance

### Dentro

- **Mail in `create`**, for every type of server: after the OpenRouter key, an optional question for a Resend API key (empty: no mail, and what is lost without it in one line) and, with a key, the sender. They reach the server as the OpenRouter key does and are written with the first `.env`, before the application starts.
- **`config <name> resend`** sets or changes both later, and **`config <name> resend --clear`** takes the mail away, after a yes. They restart the application, saying so, as `config <name> openrouter` does. With an SMTP server already set, it says so and changes nothing.
- **Check of the key**, before it is saved: its shape and a question to Resend that sends nothing. A refused key is not taken; one that may only send is good; with no answer, it asks whether to go on. When Resend says so, that the domain of the sender is not verified is told, and one may go on.
- A restore keeps the mail of the backup and asks nothing.
- **The key of this computer** is used, and remembered, for a new droplet whose account has its public half.
- **`Are they stored?`** asks again after any answer that is not `yes`; only the end of the input or Ctrl-C ends it.
- **The warning of an interrupted `create`** says first that running it again goes on, and then what may cost money and how to remove it. After an interruption where nothing can be billed, it says nothing of money.
- Guide, `help`, design, `FL` requirements.

### Fuera

- SMTP in `create` and `config`: it stays by hand. Creating or verifying a domain in Resend. Sending a test message. `TEJENTE_OAUTH_NETWORKS`.

## Plan de implementación

Tests first in each step.

1. The key of this computer in a droplet; the question that repeats; the warning.
2. The check of a Resend key and its sender; `create`.
3. `config <name> resend` and `--clear`.
4. Guide and requirements.

## Decisiones ya tomadas

- Ricardo, 2026-12-31 (chat): the key of Resend is asked, and is optional; these four go before the pull request.
- Settled while planning: the sender is asked too, since the application does not start with a key and no sender; `config` can set it later, for who has no key yet.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] `create` with an empty answer makes an instance with no mail variable; with a key and a sender, its first `.env` has both and the application starts once — tests, and `fleet_e2e.sh`.
- [ ] A key that Resend refuses, or that has not its shape, and a sender that the application would not take, are asked again — tests with a stand-in of Resend.
- [ ] `config <name> resend` changes both or neither, `--clear` leaves an instance that starts, and neither touches an SMTP server that is set — tests.
- [ ] No key in an argument, output, log or the fleet folder — tests.
- [ ] A droplet whose account has the key of this computer is entered with it, with no offer of `prepare` — test.
- [ ] `Are they stored?` with an empty answer asks again, and the end of the input ends it with the step not recorded — tests.
- [ ] The warning of an interrupted `create` begins with how to go on — test.
- [ ] An instance created before is not asked for mail when `create` runs again — test.

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
deploy/tejente_test.sh
deploy/fleet/fleet_e2e.sh
```

- By hand, with Ricardo: `config <name> resend` on the droplet.

## Riesgos y límites

- What Resend answers to a key that may only send is to be read in its documentation before writing the check.
- The files of the release that `create` sends are of the version it installs: an older `install.sh` or `tejente` must not be asked for what it does not know.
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
- Start: 2026-12-31T14:08:24+01:00
- Branch: feat/tejente-fleet

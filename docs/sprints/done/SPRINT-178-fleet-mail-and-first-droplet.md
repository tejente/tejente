---
id: SPRINT-178
title: tejente-fleet asks for the mail of an instance, and what the first real droplet found
slug: fleet-mail-and-first-droplet
status: done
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

- [x] `create` with an empty answer makes an instance with no mail variable; with a key and a sender, its first `.env` has both and the application starts once — tests, and `fleet_e2e.sh`.
  - `fleet_test.sh`, part `mail`: "an empty answer: create ends", "its .env has no variable of mail", "its first .env has both", "it was installed, and started, once" (installs and `install` calls of the stand-in). `fleet_e2e.sh`: "the first .env has the key of Resend and the sender, and the application runs with the key", and the second run does not make its container again. The end to end does not count the starts of the first run.
- [x] A key that Resend refuses, or that has not its shape, and a sender that the application would not take, are asked again — tests with a stand-in of Resend.
  - part `mail`, with a stand-in of Resend: six keys refused or misshapen (`invalid_api_key` among them) and seven senders stop a run with no terminal; at a terminal "each is asked again, and create ends"; a 403 or 429 of another kind is told with its status.
- [x] `config <name> resend` changes both or neither, `--clear` leaves an instance that starts, and neither touches an SMTP server that is set — tests.
  - part `mail`, with the `tejente config` of this tree and with that of v0.6.1 (136 ok in each shell): the sender put back when the key is not taken (empty before, and with quotes, `$`, `#` and accents), one that cannot be read exactly changes nothing, an undo that fails is said, `--clear` cut at its second value finishes when run again, another holder of the lock keeps what it wrote, a symbolic link stays one, a signal does not end the change (red with `trap ""` removed), SMTP untouched. `fleet_e2e.sh`: healthy after `--clear` and after setting it again.
- [x] No key in an argument, output, log or the fleet folder — tests.
  - part `mail`: "no key of Resend in an argument, output or the folder"; the last check of the part (SECRETS holds the two keys of create); `fleet_e2e.sh` looks for both of its keys.
- [x] A droplet whose account has the key of this computer is entered with it, with no offer of `prepare` — test.
  - part `mail`: "the droplet is entered with the key of this computer", "with no offer of prepare", "it is remembered"; on a droplet made by an earlier run, remembered when the key enters and not when it does not (red with that condition removed); a key the account lacks and `TEJENTE_FLEET_SSH_IDENTITY` behave as before. Stand-ins only: no real droplet.
- [x] `Are they stored?` with an empty answer asks again, and the end of the input ends it with the step not recorded — tests.
  - part `mail`: "an empty answer and a no ask again, and the end of the input stops it" (`1:recovery:3`), "yes, after others, goes on". "Ctrl-C at the question records nothing".
- [x] The warning of an interrupted `create` begins with how to go on — test.
  - part `mail`: "the warning of an interrupted create begins with how to go on", "then what may cost money", "an interruption before anything is made says nothing of money". The interruption of the test is the end of the input.
- [x] An instance created before is not asked for mail when `create` runs again — test.
  - part `mail`: "a finished instance is not asked for mail", "one whose .env was written goes on with no question of mail"; part `restore`: "no question of mail".

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
deploy/tejente_test.sh
deploy/fleet/fleet_e2e.sh
```

- By hand, with Ricardo: `config <name> resend` on the droplet. **Not done**: Ricardo chose to skip it on 2026-12-31. Mail was never tried with the real Resend.

Results (2026-12-31, after fix round 1):

- `shellcheck -x`, the command above: exit 0.
- `deploy/fleet/fleet_test.sh`: dash 1630 ok, 0 FAIL; bash 1630 ok, 0 FAIL.
- `deploy/release_assets_test.sh`: exit 0, 262 ok.
- `deploy/fleet/fleet_e2e.sh` (server without systemd, the timer not tested): 55 ok, "All checks passed".
- Part `mail` with `tejente` of v0.6.1 behind the stand-in: dash 136 ok, bash 136 ok.
- After the last fix (the undo with the connection lost): part `mail` 137 ok in dash and in bash, shellcheck exit 0; the whole `fleet_test.sh`: dash 1631 ok, bash 1631 ok, 0 FAIL. The end to end was not repeated.
- `member_tool_test.exs`: 11 passed, before fix round 1.
- `deploy/tejente_test.sh` and `install_test.sh`: not run, their files did not change.
- On 2026-12-31 `destroy` removed the real droplet, with the command of this sprint: a wrong name removed nothing; with the right one, a last backup, opened and checked, then the droplet, the reserved IP and the firewall.
- Not proved: the real answers of Resend, the fixes of `create` on a real droplet, `config resend` on the server of v0.6.1, macOS.

## Decisions taken while executing

- **The check of the key** is `GET /domains?limit=100`. Refused only with these codes: 403 `restricted_api_key`, `suspended_api_key` or `invalid_api_key`, and 400 or 401 `validation_error` with "API key is invalid". `invalid_api_key` was not found on the page of errors by the first reading; the review asked to take it as a refusal. Any other answer is told with its status and asked about.
- **A listed domain** is taken as verified when its status is `verified` or `partially_verified`; a subdomain is its own domain, as the list shows it. With a list that has more pages than the first, a domain that is not in it is not told.
- **With no answer of Resend** and a no, `create` stops, as with OpenRouter; it does not go back to the question of the key.
- **The warning** starts with how to go on only in `create`; `destroy` keeps its order, as `create` is not how it goes on.
- **A droplet made by an earlier run** remembers the key of this computer only when it enters; one made by the run itself remembers it with no question to the server.
- **`config resend`** ignores HUP, INT, TERM, QUIT and PIPE on the server while it changes the two values. It writes only with `tejente config set` and never copies `.env` (review, fix round 1: a copy put back could undo what another `tejente` wrote). When the undo of the sender, or the second step of `--clear`, fails, or on a `SIGKILL` between the two, a sender with no key may stay: the application runs, `tejente restart` refuses it, and running the command again finishes it.
- **A previous sender that cannot be read exactly** (hidden by `config show`, not writable by `config set`, or written by hand between double quotes with `$` or `\`) stops `config resend` before any change. It is read before the lock is taken, so a restore between the two steps could have it put over the sender of the backup.
- **The end of the input** at `Are they stored?` ends the run, and so does Ctrl-C.
- **The guide** says nothing new of `droplet_test.sh`; the script now says to press Enter at the Resend key.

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
- PR: one for the whole chain, from `feat/tejente-fleet` to `dev`, opened on 2026-12-31
- CI: not run
- Review: 1 blocker (a failed `config resend` put back an old copy of the whole `.env`) and suggestions; 1 round of fixes, whose diff the orchestrator read. That reading found that a lost connection ended the script before the undo: fixed by the orchestrator, test red then green
- Merge (commit):
- End:
- Notes / blockers:
- Start: 2026-12-31T14:08:24+01:00
- Branch: feat/tejente-fleet
- End: 2026-12-31T17:09:14+01:00

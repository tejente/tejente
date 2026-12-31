---
id: SPRINT-176
title: tejente-fleet prepares the server, opens the web and checks the OpenRouter key
slug: fleet-guided-setup
status: done
priority: 40
created_at: 2026-12-31
depends_on: [SPRINT-174]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [fleet, shell, ssh]
---

# SPRINT-176 — tejente-fleet prepares the server, opens the web and checks the OpenRouter key

## Objetivo

Whoever has a new server of their own reaches a working Tejente with `tejente-fleet` alone: no SSH, `sudo`, LVM or tunnel command written by hand.

## Contexto

Read first `docs/fleet-design.md`: the whole design, the folder and the rules that hold in every sprint. Asked by Ricardo in the chat of 2026-12-31, after installing a first real instance (Ubuntu Server 26.04 in a virtual machine). By hand they had to:

- make an SSH key, copy it, allow `sudo` without a password, and name the key in `TEJENTE_FLEET_SSH_IDENTITY` in every command;
- grow the disk: the installer of Ubuntu leaves half of the volume group unassigned, and `install.sh` asks for 10 GB free;
- open a tunnel with `sudo ssh -L 80:...`: with `TEJENTE_PUBLIC_URL=http://localhost`, `config/runtime.exs` accepts a websocket only from port 80;
- change the OpenRouter key with `tejente config set` and restart. A command pasted in place of the key was accepted (`secret_problem` only refuses control characters and spaces at the ends), and nothing said that the key did not work.

The pull of the images also wrote hundreds of lines.

To rebuild that instance on another server, Ricardo used a clone of the first virtual machine. Both had the same host key, with which `create --from-backup` takes the old server as alive and refuses.

## Alcance

### Dentro

- **`prepare [user@]host[:port]`**, for a server of one's own with Debian or Ubuntu:
  - shows the host key and asks, as `create` does; nothing is sent before;
  - makes an SSH key of this computer, once, outside the fleet folder and with mode 600, or uses the one of `TEJENTE_FLEET_SSH_IDENTITY`; its public half is added to the account;
  - with one `ssh` whose password is asked by `ssh` and `sudo` themselves, adds the key to `authorized_keys` and, for a user that is not root, writes `/etc/sudoers.d/tejente-fleet`, checked with `visudo -c` before it is put in place. It first says what that permission means and asks;
  - by that key, checks what `install.sh` needs: system, architecture, memory, disk, ports, systemd, and no Tejente already there;
  - with less than 10 GB free, and free space in the volume group of `/`, says how much and asks before growing it;
  - when the host key is one the folder keeps for another instance, archived ones too, says that the server is a copy of
    that one, and offers to make new host keys; the new key is read over the open session, shown and kept;
  - run again, it changes only what is missing.
- **`prepare --undo <host>`** removes the sudoers file and that key from the server, and nothing else. It refuses while an instance of the folder uses the server, saying what would stop working.
- **The key is remembered** by this computer and used by every command. `TEJENTE_FLEET_SSH_IDENTITY` still wins. `create` offers `prepare` when it cannot enter or has no `sudo`.
- **`open <name>`:** with a domain, says the address and opens it. With `localhost`, opens a tunnel on a free port of 127.0.0.1, opens the browser when there is one, says the address, and closes it at Ctrl-C.
- **The application** accepts a websocket from any port of `localhost` when the host of `TEJENTE_PUBLIC_URL` is `localhost`, and only then.
- **`config <name> openrouter`:** asks for the key hidden, checks it, passes it by the input to `tejente config set OPENROUTER_API_KEY --stdin`, restarts saying that the web stops for some seconds, and says whether it is healthy.
- **Check of the key**, there and in `create`: its shape, and a question to OpenRouter that costs nothing. A refused key is not saved. With no answer, it says so and asks whether to go on.
- `tejente config set` and `install.sh` refuse an OpenRouter key with a space inside, which no key has.
- The pull of the images is quiet: what is being done, and the whole output only when it fails.
- `docs/FLEET.md` begins with `prepare`, `create` and `open`; `help`, `docs/fleet-design.md`, `FL` requirements.

### Fuera

- Making the virtual machine, partitions without LVM, other distributions, a firewall. Other settings in `config`. The test store (SPRINT-177). DigitalOcean, which needs no `prepare`.

## Plan de implementación

Tests first in each step.

1. The key of this computer and `prepare`, with the stand-ins of the server.
2. Disk and `--undo`.
3. The origin of the web, and `open`.
4. The check of the OpenRouter key, `config` and the quiet pull.
5. The path from a clean server in `fleet_e2e.sh`, and the guide.

## Decisiones ya tomadas

- Ricardo, 2026-12-31 (chat): what was done by hand goes into `tejente-fleet`, as far as possible; the plans are reviewed before any code.
- Settled while planning, and approved by Ricardo on 2026-12-31 (chat):
  - `sudo` without a password stays while the instance is managed: `backup`, `destroy` and the restore need it. Whoever has the key of the computer has the server.
  - The key has no passphrase, as each command opens several connections. Who wants one names their own key and an agent.
  - The passwords of the server are typed to `ssh` and `sudo`, never read nor kept by `tejente-fleet`.
  - Any port of `localhost` is accepted as origin rather than asking for `sudo` to use port 80. Pages of other ports of the same computer already share its cookies. An instance with a domain does not change.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] From a clean server with a user, a password and nothing else, `prepare` and `create` leave an instance, with no other command on the server — `deploy/fleet/fleet_e2e.sh`.
  - Evidence: `fleet_e2e.sh` against a real Debian server with sshd and sudo: "the key added and sudo with no password, each password asked once by ssh and sudo", "created, installed once: the same .env byte for byte", "All checks passed" (42 ok, 370 s).
- [x] With the host key not confirmed, nothing is sent; run twice, `prepare` leaves one key and one sudoers file — tests.
  - Evidence: `PART=prepare`: "with the host key not confirmed, it stops / and nothing was sent", "run again, it changes nothing"; e2e: "prepare again changes nothing and asks no password". Caught by mutation (host key not asked: 9 FAIL).
- [x] A sudoers file that `visudo` refuses is not put in place, and `sudo` still works — test.
  - Evidence: `PART=prepare`, stand-ins of `visudo` and `su`: "visudo_refuses / su_fails / visudo_refuses_all: no file of sudoers is left in place, and sudo is as before", "and one that was there comes back". Caught by mutation (no `visudo -cf`: 1 FAIL).
- [x] The disk grows only after a yes, and nothing is touched without LVM or without free space — tests with stand-ins.
  - Evidence: `PART=prepare`: "the disk is not grown without a yes", "and grown after it", and no_lvm, fstype, dmount, vgfree: "nothing is grown, only said". Stand-ins of LVM only. Caught by mutation.
- [x] A server with the host key of another instance is told, gets new host keys only after a yes, and `create --from-backup` then takes it — tests.
  - Evidence: `PART=prepare`: told, kept without a yes, new and shown with one. `fleet_e2e.sh`: a second clean server with the host key of the first (a clone made before Tejente was installed): "new host keys after a yes", "restored and finished" (`create --from-backup latest`). Caught by mutation. A clone that carries an installed Tejente (review, round 1) is not ready: `PART=prepare` for `prepare`, with new host keys already too, and for a new `create` on it; `PART=restore` for `create --from-backup`; each says what it holds and how to remove it, and nothing is removed. Red first: `prepare` said "is ready".
- [x] `--undo` leaves the other keys and files as they were, and refuses with an instance on that server — tests.
  - Evidence: `PART=prepare`: "with an instance on the server it refuses" (also by another name), "without it, it takes its key and its line", other keys and files kept. Caught by mutation (4 FAIL).
- [x] `open` on a port that is not 80 signs in and the websocket connects; with a domain, the origin of another port is refused — e2e and a test of the configuration.
  - Evidence: `fleet_e2e.sh`: "signed in and the websocket connects on port 4180; another host is refused". `runtime_config_test.exs` FL14, with a domain another port is refused: red 3/4 before, 4 passed after (run without the database).
- [x] A command pasted as the key, one of another provider and one that OpenRouter refuses are not saved, and the instance keeps the one it had — tests with a stand-in of OpenRouter.
  - Evidence: `PART=open`: `sudo tejente restart`, `sk-ant-...` and a refused `sk-or-` key "is not saved, and the instance keeps the one it had"; no answer asks. `tejente_test.sh` FL12 (space, tab). e2e: refused key leaves `.env` byte for byte.
- [x] No password nor key in an argument, output, log or the fleet folder — tests.
  - Evidence: `PART=prepare` and `open`: private key and OpenRouter keys in no argument, output nor file of the folder; "no secret in a folder, its history, an argument or the output". e2e "neither", which includes the password of the server.
- [x] A `create` that goes well shows no line of the pull; one that fails shows why — test.
  - Evidence: `tejente_test.sh` FL13: "an install that goes well shows no line of the pull" (red `0:3` before), a failing one shows "manifest unknown". e2e: "no line of the pull of the images" with real Docker.
- [x] Instances created by the release before still work with every command — test with a record of that release.
  - Evidence: One-off run on a copy where every `create` is made by the script of before this sprint and the rest by the new one: `backup` 91 ok 0 FAIL, `destroy` 47 ok 0 FAIL, `open` part (list, ssh, open, config, create, unlock) all ok but the two checks of the new key check inside `create`. The suite keeps the check that an instance with no remembered key works (`PART=open`).

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
deploy/tejente_test.sh
deploy/install_test.sh
deploy/fleet/fleet_e2e.sh
mix format --check-formatted && mix compile --warnings-as-errors && mix credo --strict
MIX_ENV=test mix test --stale
```

- By hand, with Ricardo: a virtual machine just installed, from `prepare` to signing in.

## Riesgos y límites

- A wrong sudoers file can leave a server without `sudo`: it is checked before, and the session that writes it stays open until it is proved.
- Growing the volume cannot be undone easily: it only takes free space, and asks.
- `open` without port 80 needs a release with the change of the origin; with an older one it says so and gives the command with `sudo`.
- The address that OpenRouter gives to check a key is to be read in its documentation before writing it.
- The time of `fleet_test.sh` (about 6 minutes) must not grow by more than 10 %.
- The rules of portability of `docs/fleet-design.md` hold. Migrations and schema: no.

## Decisions taken while executing

- `sudo` is proved inside the session that writes the file (`visudo -c` and `su <user> -c "sudo -k -n true"`, with
  the old state put back when it fails), and the key is proved afterwards in a new connection, which says how to go
  back. No second connection is held open during the first one.
- No file of `sudoers` is written for a user that already has `sudo` with no password. A file of that name without
  the marker line of `prepare` is left as it is; one rule per user.
- A server without systemd is a warning of `prepare`, not a refusal. One with neither `unzip` nor `python3` is
  offered `apt-get install unzip`, after a yes, so that no command is needed on the server.
- The remembered key is per `user@host:port`, used with `IdentitiesOnly`; if the file is gone, the keys of the user
  are used. `TEJENTE_FLEET_SSH_IDENTITY` wins.
- `prepare` needs a fleet folder: that is where it looks for the host keys of other instances.
- A server with a kept host key is not a copy when it is at the same address and either carries the claim of that
  instance with Tejente installed, or that instance is not installed yet.
- `prepare --undo` refuses by address or by host key.
- `open` does not ask before it connects, like `ssh` and `list`; `config` asks, as it sends a secret.
- An older release is detected by trying its websocket (403), not by its version.
- `//localhost` in `check_origin` accepts any scheme and port of `localhost`.
- The pull is quiet at install only; the output of the installation of Docker is left.
- The key of OpenRouter is checked with `GET https://openrouter.ai/api/v1/key`, which calls no model. Only 401 is
  a refusal; any other status is no answer. Its documentation does not state a cost. `TEJENTE_FLEET_OPENROUTER_API` is for tests and takes only
  `http://127.0.0.1:<port>`.
- A clone with Tejente installed is told by its host key, or by the claim of an instance that the folder has at
  another address. The same server reached by another name is told the same, with the address to use.
- When the keys of an agent or of the user do not enter and the server takes a password, the session of `prepare`
  offers no key, so that sshd does not end it before asking.
- No ADR: nothing here is a decision of its own.

### Times of `fleet_test.sh`

686 s before the sprint, 728 s after it and 746 s after the fixes of review round 1 (+9 %), both with `FLEET_TEST_JOBS=4` on 2 CPUs (`taskset -c 0,1`, under
`nice`). The "about 6 minutes" of the risks was measured with more CPUs.

### Not proved

- `fleet_e2e.sh` runs without systemd: the timer of the backups and `systemctl reload ssh` after new host keys were
  not tried for real (a `HUP` to sshd was).
- Growing a volume was tried only against stand-ins of LVM; nothing was tried with `sudo-rs`, on macOS, with a real
  virtual machine, with a droplet or with the real OpenRouter.
- `MIX_ENV=test mix test --stale` was not run: the database of the machine was not started.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR: one for the whole chain, from `feat/tejente-fleet` to `dev`, opened on 2026-12-31
- CI: not run
- Review: 1 blocker (a clone that carries Tejente was called ready) and 10 suggestions; 1 round of fixes, whose diff the orchestrator read. S8 (open does not ask before connecting) stays as designed
- Merge (commit):
- End:
- Notes / blockers: the orchestrator ran runtime_config_test.exs and member_tool_test.exs with the database: 15 passed. `mix test --stale` is run at the end of the chain. To do by hand with Ricardo: a real virtual machine, from `prepare` to signing in
- Start: 2026-12-31T02:13:25+01:00
- Branch: feat/tejente-fleet
- End: 2026-12-31T04:35:10+01:00
- Tried for real with Ricardo on 2026-12-31, on a virtual machine with Ubuntu Server 26.04 in Spanish, a clone of the
  first server: `prepare` (password, `sudo-rs`, new host keys, LVM from 16.5 to 33 GB). It stopped at first at a number
  with a decimal comma, fixed in `f87053f` with its test. `create demo --from-backup latest` then took 2.5 minutes;
  counts and fingerprints of 12 tables were the same, `users` only by the date that the start of the application sets,
  and Ricardo signed in and saw the data. Still not tried: `open` with a release that has FL7's change, the real answer
  of OpenRouter, macOS.

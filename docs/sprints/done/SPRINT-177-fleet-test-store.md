---
id: SPRINT-177
title: tejente-fleet has a test store and checks a destination when it is added
slug: fleet-test-store
status: done
priority: 39
created_at: 2026-12-31
depends_on: [SPRINT-176]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: S
tags: [fleet, shell, backup]
---

# SPRINT-177 — tejente-fleet has a test store and checks a destination when it is added

## Objetivo

Whoever tries `tejente-fleet` sees backups, `verify` and the rebuilding of an instance work without hiring a store, and whoever adds a real one knows at once whether it answers.

## Contexto

Read first `docs/fleet-design.md`. Asked by Ricardo in the chat of 2026-12-31. To try the backups of the first real instance, a SeaweedFS container was started by hand on their computer, with two credentials, a bucket, and an SSH tunnel so that the server reached it: the computer was behind a NAT and the server could not. It worked: the timer of systemd made the backup and `verify` opened it.

- `deploy/fleet/fleet_e2e.sh` already starts that store, with a credential that writes and another that reads.
- The endpoint has to be the same for the server and the computer: 127.0.0.1 and one port, with a reverse tunnel (`ssh -R`).
- `init` checks the shape of a destination and never whether it answers.

## Alcance

### Dentro

- **`store start`:** a SeaweedFS container at a fixed version, on 127.0.0.1 only, with limits of CPU and memory, a volume and a bucket of its own, and two credentials made then and kept as the others. It adds the destination to an account, marked as of test. It needs Docker on the computer, and says so.
- **`store stop`** stops it and keeps the data. **`store remove`** says how many backups it holds, asks, and removes the container, the volume and the credentials; it touches nothing that it did not make.
- **The tunnel:** `create`, `backup`, `create --from-backup` and `destroy` open it while they run when the account has the test store.
- **It is never taken for a real backup:** `init`, `create`, `list` and `verify` say `TEST STORE: it is on this computer`. The nightly backup reaches it only while `store start --keep-open` runs; without it that night fails, which is said when it is scheduled.
- **`init` checks each destination when it is added:** the credential that reads lists the bucket. Wrong credentials, a bucket that is not there and an address that does not answer are told apart. It says that the one that writes is proved by the first backup.
- `docs/FLEET.md`: "Try it first", from `prepare` to a rebuilt instance; and how to move from the test store to a real one. `help`, `docs/fleet-design.md`, `FL` requirements.

### Fuera

- A store for real use, on the computer or on the server. Creating buckets in a provider. Copying the backups of the test store to a real one.

## Plan de implementación

Tests first in each step.

1. The check of a destination in `init`.
2. `store start`, `stop` and `remove`.
3. The tunnel in the commands that need it, and `--keep-open`.
4. The warnings, and the guide.

## Decisiones ya tomadas

- Ricardo, 2026-12-31 (chat): the store is part of what `tejente-fleet` should make easier; the plans are reviewed before any code.
- Settled while planning, and approved by Ricardo on 2026-12-31 (chat):
  - Only for tests: a store on the computer of the administrator is lost with it and is not there at night.
  - No service is installed on the computer to keep the tunnel open.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] `store start`, `create`, `backup` and `verify` end well with the server unable to reach the computer but by the tunnel — `deploy/fleet/fleet_e2e.sh`.
  - From `tejente/`, `E2E_IMAGE=<built from this branch> deploy/fleet/fleet_e2e.sh`, exit 0, `== All checks passed`. The store is on `127.0.0.1` of the computer and the server is a container with no other way to it: `ok   with nothing held, the backup of the night fails`; `ok   made by hand with backup-run (no timer) through the tunnel held, opened with the same recovery key`; `destination 1 (http://127.0.0.1:24332, backups/acme): ok: tejente-backup-20261231T045153Z.tar.age`; `ok   verify, list and backup; no tunnel is left`; `ok   restored and finished`.
- [x] The store answers on 127.0.0.1 and on no other address, and without credentials gives nothing — e2e.
  - e2e (the address is checked to answer on the loopback first): `ok   on 127.0.0.1 and no other address, only its S3 port, and nothing without a credential` (`docker port`, the other addresses of the computer, seven ports of the container, and GET, PUT and DELETE with no credential: 403).
- [x] The credential of the server cannot list, read or delete — e2e.
  - e2e: `ok   the credential of the server writes, and cannot list, read nor delete` (with `rclone`; the object is read back afterwards).
- [x] `store remove` asks, removes what it made, and leaves another container, volume and destination as they were — tests.
  - `fleet_test.sh`, part `store`: `without a yes nothing is removed`, `it says how many backups it holds`, `a container without its label is not removed, nor anything else`, `nor a volume without it`, `by their exact names, and no other`, `the other destination stays`, `the store of the other account and what was never its own stay`. With the label check taken out, the first of the label tests fails.
  - e2e: `ok   it says whose only backups are there, asks, and removes its container, volume and destination`.
- [x] The tunnel is closed when the command ends, fails or is stopped by a signal — tests.
  - `fleet_test.sh`: `FL16 the tunnel is closed when the command ends`, `FL16 a backup that fails leaves no tunnel`, `FL16 INT|TERM|HUP during a backup: the tunnel is closed`, `FL16 stopped, it closes its tunnels and ends well`, `FL16 even killed, no tunnel is left` (stand-in of `ssh`). e2e, with a real `sshd`: nothing listens on the port of the server after `backup` and after `store start --keep-open` is stopped.
- [x] An account with the test store is said to be so in `init`, `create`, `list` and `verify` — tests.
  - `fleet_test.sh`: `FL17 store start says what it is`, `FL17 and says it` (`init`), `FL17 create says what it is`, `FL17 verify` / `says what it is`, `FL17 list says what it is`. With the warning taken out, five tests fail.
- [x] `init` tells apart wrong credentials, no bucket and no answer, and does not save the destination without a yes — tests.
  - `fleet_test.sh`: for `SignatureDoesNotMatch`, `InvalidAccessKeyId`, `AccessDenied`, `NoSuchBucket`, `directory not found`, `connection refused` and an unknown error: `without a yes it is not saved` and its message; `a store that never answers: the check ends by itself`; `with a yes it is saved all the same`. With the check taken out, 22 tests fail. The texts of `rclone` 1.76.1 for wrong secret, unknown key, missing bucket and nobody listening were seen against a real SeaweedFS while developing.
- [x] No credential in an argument, output, log or the fleet folder — tests.
  - `fleet_test.sh`: `no credential of the store in the folders, their history, the arguments nor the output` and the final `no secret in a folder, its history, an argument or the output`.
  - e2e: `ok   docker inspect shows no credential`, and no output shows the secrets of the store.

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
deploy/fleet/fleet_e2e.sh
```

- By hand, with Ricardo: "Try it first" of the guide, whole.

## Riesgos y límites

- Somebody may take the test store for a real one: hence the warnings in each command.
- A port that is taken on the computer or on the server: another is chosen when the store is made, and is kept.
- `ssh -R` may be forbidden by the server (`AllowTcpForwarding`): it says so.
- The user's own containers are never touched. Migrations, schema or public API changes: no.

## Decisions taken while executing

- **In the account** the test destination carries `test_store` (16 hex digits) and `test_computer`, has bucket `backups` and no prefix, and stays last. `init` neither asks about it nor drops it. Its credentials are kept by the identifier of the store, not by the number of the destination, and have no environment variable.
- **Instances made before the store** do not send to it: their record has no `test_store`, and `backup`, `verify` and `destroy` leave it out. `store start` names them.
- **Moving to a real store:** `init`, `store remove`, `create <name>`; `create` replaces the nightly settings only when they point at a test store that the account no longer has.
- **The credential of the server** is a policy with `s3:PutObject` alone: the action `Write` of SeaweedFS can also delete.
- **The network of the container:** the gRPC port of the S3 of SeaweedFS takes orders with no credential and cannot be bound apart, so every port listens on the loopback of the container and `nc` forwards to the S3 port. It runs as root there with `DAC_OVERRIDE` only, to read the mode 600 file.
- **The image** is pinned by tag (`chrislusf/seaweedfs:4.58`), as the rest of the repository does; no digest.
- **The port** is one of 20000 to 31999, chosen when the store is made and kept.
- **The tunnel** is `-R` on the connection that makes the backup, not a process of its own.
- **The check of `init`** is for every destination. One that fails can be saved with a yes; a computer that cannot get `rclone` saves it saying that it was not checked.
- **Not asked** of an account that has only the test store: who hosts the server and who runs the store.
- **`init` of an account with no real destination** asks "Add a backup destination?" instead of "Replace the 0 backup destinations?".
- **The real test** runs with an image built from this branch: `v0.6.1` is older than `tejente-fleet open`.

## Fix round 1

- **No copy is claimed that is not known.** `store remove` asks each other destination, with the credential that reads, what it holds of every instance that sends to the store, archived ones included: `No other destination holds a backup of: <name>`, `holds its newest backup too`, or `its newest backup is ONLY in the test store`.
- **Decision taken while executing:** `create <name>` of an instance that sends to the test store is no longer "nothing to do" while another destination that can be listed lacks its newest backup: it schedules the nightly backups again, to all, and makes one. Without it there was no command to put a backup in a real destination before removing the test store.
- `destroy` (also `--without-backup`) and `backup` say `TEST STORE`; `destroy` says before it asks that the only backups are on this computer.
- A tunnel that the server does not keep to its loopback (`GatewayPorts`) is closed, in the commands and in `--keep-open`.
- After a removed store, `backup` and `destroy` say to run `create` before anything about having no backups. A Docker that stops while `store remove` asks removes and forgets nothing. `store remove` refuses an address that is not the one of this computer. `--keep-open` follows a server whose record changes. The port-taken advice says that `store remove` deletes the backups. `verify` of an instance made before the store says what is true.
- Tests first: 17 failures seen before the code.

Left as they are:

- A second administrator of a folder shared by two computers cannot send to the test store of the other.
- A computer that lost its record of the store is told that the store is on another computer.
- An older `tejente-fleet` on a shared folder would take the test destination for an ordinary one; no release had it.
- `destroy` lists, under what stays, every destination of the account, also one that was added after and never scheduled (as before this sprint). With the last backup, it then stops because that destination does not have it.

## Verification results

- `shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh`: exit 0.
- `deploy/fleet/fleet_test.sh`: exit 0; `with dash: 1493 ok, 0 FAIL`, `with bash: 1493 ok, 0 FAIL`.
- `deploy/fleet/fleet_e2e.sh`: exit 0, 466 s, `== All checks passed`, on the server without systemd (the timer was not tried); with `ok   init accepts it: the real rclone and SeaweedFS list it as empty` for a prefix that does not exist yet.
- `deploy/release_assets_test.sh`: exit 0, 262 ok (before fix round 1; no file of the package was added).
- Time of the suite on 2 processors: 835 s, against 770 s for `f88b965`: +8.4 %. The part `store` starts first: started last, it ended the run by itself (965 s).
- Not tried: "Try it first" by hand, a server behind a real NAT, the timer of systemd with `--keep-open`, Docker Desktop (macOS, WSL), a real server that forbids the tunnel, has the port taken or has `GatewayPorts yes` (stand-ins only), and the move to a real store against a real one.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR: one for the whole chain, from `feat/tejente-fleet` to `dev`, opened on 2026-12-31
- CI: not run
- Review: 2 blockers (`store remove` claimed copies that did not exist; `destroy` and `backup` did not say TEST STORE) and suggestions; 1 round of fixes, whose diff the orchestrator read
- Merge (commit):
- End:
- Notes / blockers: `mix test --stale` with 2 CPUs and the lowest priority, before the fix round: all passed but 7 tests of no_leak_test.exs, over the limit of 60 s; that file alone with a longer limit, 17 passed (the 7 took 62 to 81 s). member_tool_test.exs after the fix round: 11 passed. To do by hand with Ricardo: "Try it first" of the guide, whole
- Start: 2026-12-31T04:35:12+01:00
- Branch: feat/tejente-fleet
- End: 2026-12-31T08:02:07+01:00

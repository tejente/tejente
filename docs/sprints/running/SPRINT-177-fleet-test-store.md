---
id: SPRINT-177
title: tejente-fleet has a test store and checks a destination when it is added
slug: fleet-test-store
status: running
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

- [ ] `store start`, `create`, `backup` and `verify` end well with the server unable to reach the computer but by the tunnel — `deploy/fleet/fleet_e2e.sh`.
- [ ] The store answers on 127.0.0.1 and on no other address, and without credentials gives nothing — e2e.
- [ ] The credential of the server cannot list, read or delete — e2e.
- [ ] `store remove` asks, removes what it made, and leaves another container, volume and destination as they were — tests.
- [ ] The tunnel is closed when the command ends, fails or is stopped by a signal — tests.
- [ ] An account with the test store is said to be so in `init`, `create`, `list` and `verify` — tests.
- [ ] `init` tells apart wrong credentials, no bucket and no answer, and does not save the destination without a yes — tests.
- [ ] No credential in an argument, output, log or the fleet folder — tests.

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
- Start: 2026-12-31T04:35:12+01:00
- Branch: feat/tejente-fleet

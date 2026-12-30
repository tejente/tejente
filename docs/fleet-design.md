# tejente-fleet: create and run instances of Tejente from one computer

Agreed with Ricardo in the chat of 2026-12-29, corrected in that of 2026-12-30 (case `case_b8506647-c7de-431a-b8c2-207286184f04`). Sprints: SPRINT-169 to SPRINT-174. Implemented
so far: the backups of `tejente` (169), the fleet folder and `init` (170), `create`, `ssh` and `list` on a server
of your own (171), and the server in DigitalOcean with `destroy` (172), tried only against stand-ins: no real droplet
yet. The rest is not. Code first read at `dev` fb57627.

## What it is

A command, published with each release of Tejente, for whoever runs several instances: a provider for its clients, or
a company for itself. It runs on the computer of the administrator (macOS, Linux, WSL), only when called. It is not
a service that watches the instances, and it has no web panel.

It is developed and tested on Linux, and tried on macOS at the end (SPRINT-174). The guide names macOS only after that
trial; without it, the first release is for Linux and WSL.

One server per instance. A provider with small clients may still use one instance with several networks; that needs
nothing from this command.

`tejente-fleet` makes the infrastructure and calls, over SSH, the `install.sh` and the `tejente` command that exist
(ADR-109, ADR-110). It does not repeat what they do.

## Commands of the first version

| Command | What it does |
|---|---|
| `init` | Creates or opens a fleet folder and adds an account |
| `create <name> [--from-backup latest\|<file>]` | Server, address, Tejente, nightly backups. Run again, it goes on from the step it reached |
| `list` | Each instance with its address, version, health and last backup; after a failed one, the last good one too |
| `ssh <name>` | Opens a session on its server |
| `backup <name>` | Makes a backup now, and may download it |
| `verify <name>` | Downloads the last backup, opens it and checks it |
| `destroy <name> [--without-backup]` | Last backup, checked; then removes the server, or stops Tejente on one of your own |
| `forget <name>` | Stops managing it and touches nothing on the server |
| `unlock <name>` | Removes the lock of a run that died |

Later: `update`, `rollback`, `move` to another provider, `adopt` an installation that exists; more providers;
documents in S3. Until then an update is `tejente-fleet ssh acme` and `sudo tejente update`, one instance at a time.

## The fleet folder

```text
my-instances/                 a plain folder, or a private Git repository
├── fleet.json                version of the format, public half of the fleet key
├── accounts/<account>.json   provider, region, base domain, SSH public keys, backup destinations; for
│                             DigitalOcean the size, addresses of SSH, weekly backups and whether the DNS
│                             token is another
├── instances/<name>/
│   ├── instance.json         account, address, size, version, step reached, whether it lacks backups
│   ├── known_hosts           host key of its server
│   ├── recovery.age          recovery key of its backups, encrypted for the fleet key
│   ├── server.tfstate        encrypted by OpenTofu
│   └── dns.tfstate           encrypted by OpenTofu
└── archived/<name>/          what is left of a destroyed or forgotten instance, recovery key included
```

- **Never in the folder, encrypted or not:** provider tokens, S3 credentials, the administrator's password, the
  OpenRouter key, `.env` of an instance, backups.
- **The fleet key** is an age identity, made by `init` and kept outside the folder. It opens the recovery keys and the
  passphrase of the state. Whoever loses it keeps the servers running, but cannot open their states nor, without the
  copy of the recovery key, their backups.
- **Secrets of the computer** (fleet key, tokens, S3 credentials): Keychain on macOS, `secret-tool` on Linux when it
  is there; otherwise a file of mode 600 outside the folder, saying so. An environment variable wins over all.
  Not checked yet: that Keychain takes a secret without showing it in an argument. If it cannot, macOS uses the file.
- **With Git**, each operation that changes something pulls, pushes a commit that takes the lock of the instance, and
  only then acts. A rejected push means that somebody else got there first: nothing is done. The state is pushed at the
  end also when the operation fails.

## Creating an instance

1. Record the instance: name, account, address.
2. Server: with OpenTofu in DigitalOcean, or one that exists, reached over SSH.
3. Address: a subdomain of the base domain, or a domain of the client. It waits until it resolves.
4. Install: the files of the release travel with `tejente-fleet` and are copied (`install.sh --unattended --from`).
   The secrets go in the standard input of SSH.
5. Recovery: shows the administrator's password and the recovery key once, to store them outside.
6. Backups: sets them up and makes the first one.

Each step is recorded when it ends and may be repeated. Nothing is removed by itself; what costs money is said.

The record is written once the server has been looked at and nothing stops it, so that a mistyped address does not
use up a name. A finished instance is left alone, with no connection.

**The files of the release.** `create` takes `install.sh`, `tejente`, `docker-compose.yml`, `Caddyfile`,
`env.example` and `SHA256SUMS`, as `deploy/release_assets.sh` writes them, from `release/` beside the command, or
from the folder that `TEJENTE_FLEET_RELEASE` names (a development checkout). Each is checked against `SHA256SUMS`
before a server is touched. The installer says which version they are; a `tejente-fleet` of a release installs
only its own.

**SSH.** The configuration of the user and of the system is not read (`-F /dev/null`); their keys and agent are
used, or only the key that `TEJENTE_FLEET_SSH_IDENTITY` names. A server is known by the name of its instance in
`known_hosts`, whatever its address. There is no password login. What runs on a server is a script given on the
input of `sh -s` (`sudo -n sh -s` for a user that is not root), secrets included.

**Whose server it is.** Before installing, `create` writes `/etc/tejente-fleet-instance` with the identifier of the
fleet and the name of the instance. A server with Tejente and no such line, or with another, is not touched.

**Going on.** A run first syncs the folder, so that it starts from what another computer did. Before a later run
sends anything, it shows the address of the server and the fingerprint of its host key, and asks. Until Tejente is
installed, the domain may be changed where `create` waits for it.

**Without destinations.** With no backup destination in the account, `create` ends saying that the instance has no
backups. Once the account has one, `create <name>` again schedules them; backups set up by hand on the server since
then are left as they are.

**What a server says** reaches the terminal without control characters, and what is read of it has a limit of size.

**Shown once.** The password is read back from the `.env` of the server and the recovery key from `recovery.age`:
neither is kept on the computer. Both are shown until the user answers that they are stored.

## The server in DigitalOcean

Two OpenTofu modules in `deploy/fleet/digitalocean/`, which travel with `tejente-fleet`, each with its own state:
`server` (droplet, reserved IP, firewall) with the token of the servers, and `dns` (the record) with the token of the
DNS. Neither token reaches the process of the other. The modules are copied to a temporary directory and run there.

- **The droplet:** Ubuntu 24.04, `s-2vcpu-4gb` unless the account says another, never under 2 GB, monitoring, weekly
  backups unless the account turns them off, tags `tejente-fleet` and the name. `user_data`, SSH keys and image are
  ignored once it exists. `user_data` only refuses passwords over SSH.
- **The SSH keys** are registered through the API, not by OpenTofu, so that `destroy` never removes one that other
  servers may use.
- **Price:** read from the API for the size and region, shown per month with the backups (20 % of the droplet, the
  published rate) and confirmed before anything is made. If it cannot be read, nothing is made.
- **The guard:** the plan is saved, read as JSON in memory (in that form it is not encrypted, so it is never written)
  and exactly the saved plan is applied. Outside `destroy` a plan that deletes or replaces anything is refused; in
  `destroy` only the resources of that instance may go. A plan it cannot understand is refused.
- **Never a second droplet:** before creating one, the API is asked by name and by tag for a droplet that the state
  does not know. If there is one, `create` stops, names it and says how to remove it.
- **The passphrase of the states and plans** is the SHA-256, in hex, of `tejente-fleet state 1`, a new line, the fleet
  key and a new line. Any computer with the fleet key opens the state; nothing else is kept. It is given to OpenTofu
  only in `TF_ENCRYPTION` (PBKDF2 and AES-GCM), and the modules set `enforced`, so without it nothing runs.
- **`destroy`** makes a backup, asks every store (with the credential that reads) for that file and its size, shows
  what goes and what stays, asks for the name, removes the DNS record and then the server, and moves the record to
  `archived/`. It stays at the step `destroying` if cut, and running it again goes on. `--without-backup` skips the
  backup after a second confirmation, for a server that is lost. On a server of one's own it stops Tejente and removes
  no data.
- The address of the API can only be changed, for the tests, to a port of `127.0.0.1`
  (`TEJENTE_FLEET_DIGITALOCEAN_API`).

Tests: `deploy/fleet/fleet_test.sh` with stand-ins of the API, of OpenTofu and of the store; `deploy/fleet/tofu_test.sh`
with `tofu test` and with the real OpenTofu and provider against `fake_digitalocean.py` on `127.0.0.1`.

## Backups

They belong to the `tejente` command, so that every installation has them, with or without a fleet (SPRINT-169). They
are encrypted on the server with a public key: the server cannot read them back. The destination is any S3-compatible
store, better of another provider than the server; the fleet warns when it is the same.

The copy holds the database, the files and `.env`, so an instance is rebuilt anywhere from its backup and its recovery
key. That is why the first version keeps the documents on the disk of the server, not in S3.

The nightly ones have a directory of their own on the server, so that removing the old ones never reaches a backup
made by hand or by `update`.

## Rules that hold in every sprint

- No secret in an argument of a program, in a message (but the one that shows them once, step 5), in a log, in the state or in the metadata of a server. The
  only secrets that OpenTofu receives are the token of the provider, from the environment, and its passphrase.
- Outside `destroy`, a plan that deletes or replaces a server is refused, whatever the reason.
- POSIX sh, as the rest of `deploy/`. It needs `git`, `ssh`, `curl` and `jq`; OpenTofu, `age` and `rclone` are
  downloaded at a fixed version and checked against a checksum written in the release.
- What runs on the computer uses only what GNU and macOS share: no `sed -i`, `date -d`, `stat`, `readlink -f` nor
  `flock`. What depends on the system (secrets, checksums, which binary to download) is in a few functions, together.
- Tests: with stand-ins on each change; on a real server in a container (`deploy/e2e_server.sh`) at the end of each
  sprint; on a real droplet, by hand and with a yes each time, before a release that touches it. In CI,
  `shellcheck` and the tests with stand-ins run on every pull request, so that no sprint is merged without them; the
  heavy ones (`tofu test`, the server in a container) and those on macOS, only on pull requests to `main`.

## What was checked, and what was not

- OpenTofu encrypts state and plan files, also on disk, and takes the configuration from `TF_ENCRYPTION`
  ([docs](https://opentofu.org/docs/language/state/encryption/)). Its tests run with a simulated provider
  ([docs](https://opentofu.org/docs/cli/commands/test/)).
- In DigitalOcean, changing `user_data` or `ssh_keys` recreates the droplet
  ([docs](https://docs.digitalocean.com/reference/terraform/reference/resources/droplet/)), and the ports 25, 465 and
  587 are blocked by default ([docs](https://docs.digitalocean.com/support/why-is-smtp-blocked/)): mail goes by Resend
  or by port 2525.
- `age` encrypts with the public key alone ([README](https://github.com/FiloSottile/age)).
- With OpenTofu 1.13.14 an encrypted state is `serial`, `lineage`, `meta`, `encrypted_data` and `encryption_version`,
  with no resource in the clear, and a plan file is encrypted too.
- DigitalOcean keeps the backups of a droplet after it is destroyed, until their retention ends
  ([docs](https://docs.digitalocean.com/products/droplets/how-to/destroy/)); weekly backups are 20 % of its price
  ([docs](https://docs.digitalocean.com/products/backups/details/pricing/)).
- **Not checked:** the real API of DigitalOcean, a real droplet, `cloud-init` on it and a real certificate (by hand,
  with a yes); any S3 store other than SeaweedFS; what each one allows to a credential that only writes.

## Known limits

- The first SSH connection to a new droplet trusts the host key it is shown.
- A new fleet key would not open the states made with the old one: changing it needs the states encrypted again, which
  no command does yet.
- A droplet made by hand with another name and no tag of the instance is not seen. A reserved IP or firewall made by
  a run that was cut before OpenTofu wrote them in the state is not looked for: it is in the panel.
- OpenTofu also looks for providers in `~/.terraform.d/plugins`; what it finds must match the lock file, or it stops.
- Whoever can write the fleet folder can redirect an instance that is not finished, or `list` and `ssh` of any, by
  changing its address, its `known_hosts` or its `recovery.age`, or the destinations of its account. A later `create`
  shows the address and the host key and asks before it sends a secret; `list` and `ssh` do not ask. Give write
  access to the folder only to who administers the instances.
- Whoever has root on a server can read its data, encrypted or not. A provider normally processes personal data for its
  clients, which their contract has to cover.
- `LICENSE` asks for a paid license per instance in some cases, and says how a provider may use the name.

# tejente-fleet: create and run instances of Tejente from one computer

Agreed with Ricardo in the chat of 2026-12-29, corrected in that of 2026-12-30 (case `case_b8506647-c7de-431a-b8c2-207286184f04`). Sprints: SPRINT-169 to SPRINT-174. Implemented
so far: the backups of `tejente` (169), the fleet folder and `init` (170), `create`, `ssh` and `list` on a server
of your own (171), the server in DigitalOcean with `destroy` (172), tried once with a real droplet
(SPRINT-178), `backup`, `verify` and `create --from-backup` (173), and the package in each release, `install-fleet.sh`, the guide
(`tejente/docs/FLEET.md`) and `droplet_test.sh`, never run for real (174). macOS was not tried: it is
published for Linux and WSL. Code first read at `dev` fb57627.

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
| `prepare [--undo] [user@]host[:port]` | Gets a server of your own ready from its user and password; `--undo` takes the access back |
| `open <name>` | Opens its web: the domain, or a tunnel when it is `localhost` |
| `config <name> openrouter` | Changes its OpenRouter key, checked first, and restarts |
| `config <name> resend [--clear]` | Sets, changes or takes away its mail by Resend, and restarts |
| `create <name> [--from-backup latest\|<file>]` | Server, address, Tejente, nightly backups. Run again, it goes on from the step it reached |
| `store start\|stop\|remove` | A store on this computer to try backups, never for real use; see [The test store](#the-test-store) |
| `list` | Each instance with its address, version, health and last backup; after a failed one, the last good one too |
| `ssh <name>` | Opens a session on its server |
| `backup <name> [--download <directory> [--decrypt]]` | Makes a backup now, and may download it |
| `verify <name>` | Downloads the last backup of each destination, opens it and checks it; an archived instance too |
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
5. Recovery: shows the administrator's password and the recovery key once, to store them outside. Any answer but
   `yes` asks again; only the end of the input or Ctrl-C leaves it not recorded.
6. Backups: sets them up and makes the first one.

Each step is recorded when it ends and may be repeated. Nothing is removed by itself; what costs money is said.

The record is written once the server has been looked at and nothing stops it, so that a mistyped address does not
use up a name. A finished instance is left alone, with no connection.

**Mail.** After the OpenRouter key, `create` asks for an optional Resend API key and, with one, for the sender (the
rule of the application: `address@domain` or `Name <address@domain>`). They travel as the OpenRouter key does,
quoted in the script, and `tejente install` writes them in the first `.env` (v0.6.1 already takes them). It is asked
only while the `.env` is not written; a restore keeps the mail of the backup.

- **The check** is `GET /domains?limit=100` of Resend, which sends nothing, with the key in the input of `curl`
  ([errors](https://resend.com/docs/api-reference/errors)). Refused: 403 `restricted_api_key` (not active),
  `suspended_api_key` or `invalid_api_key`, and 400 or 401 `validation_error` with "API key is invalid". 401 `restricted_api_key` is a
  key that may only send: good, and its domain cannot be asked. Anything else, a 403 or 429 of another kind
  included, says what Resend answered and asks whether to go on. A listed domain that is not `verified` or `partially_verified`, or that is not in
  a whole list, is told, and one may go on. The address changes only for the tests (`TEJENTE_FLEET_RESEND_API`, a
  port of `127.0.0.1`).
- **`config <name> resend`** looks first at `tejente config show`: with any `TEJENTE_SMTP_*` set it changes
  nothing. Every write is `tejente config set` (which v0.6.1 has), under the lock of `tejente`: `.env` is never
  copied nor put back, so what a backup, a restore or an update wrote meanwhile stays. When setting, the previous
  sender is read first, and if it cannot be read exactly nothing changes; the sender goes first, then the key, and a
  key that is not taken puts the previous sender back. `--clear` takes the key first, then the sender. So there is
  no moment with a key and no sender, the signals are ignored in between, and there is one restart. What can be
  left: when the undo fails too, the new sender stays (with the old key if there was one, else with none); when the
  second step of `--clear` fails, the key is gone and the sender stays; a `SIGKILL` between the two leaves the same
  as either. A sender with no key lets the running application go on and makes `tejente restart` refuse, until the
  command is run again.

**The files of the release.** `create` takes `install.sh`, `tejente`, `docker-compose.yml`, `Caddyfile`,
`env.example` and `SHA256SUMS`, as `deploy/release_assets.sh` writes them, from `release/` beside the command, or
from the folder that `TEJENTE_FLEET_RELEASE` names (a development checkout). Each is checked against `SHA256SUMS`
before a server is touched. The installer says which version they are; a `tejente-fleet` of a release installs
only its own.

**SSH.** The configuration of the user and of the system is not read (`-F /dev/null`); their keys and agent are
used, or only the key that `TEJENTE_FLEET_SSH_IDENTITY` names, or the one that `prepare` remembered for that user
and server. A server is known by the name of its instance in `known_hosts`, whatever its address. Only the one
session of `prepare` (and of its `--undo`) may log in with a password, which `ssh` asks itself. What runs on a server is a script given on the
input of `sh -s` (`sudo -n sh -s` for a user that is not root), secrets included.

**Getting a server ready.** The host key is confirmed before anything is sent. One session with a terminal adds
the key and, for a user that needs a password for `sudo`, the file of `sudoers` (checked with `visudo`, and taken
back if the user cannot use `sudo` with it); `ssh` and `sudo` ask the passwords. The rest goes by the key: the
checks of `install.sh`, the growth of `/` and the new host keys of a cloned server, each change after a yes. A
clone that carries an installed Tejente is refused, and nothing is removed from it. The key
and which one a server takes belong to the computer (`~/.config/tejente-fleet/ssh`), not to the folder, which is
shared. `create` offers the same when it cannot enter or has no `sudo`.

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

## Checking a backup, and rebuilding from it

- **What is checked**, the same for `verify`, `backup --download`, `destroy` and `create --from-backup`: the recovery
  key of the folder opens the file, it holds exactly the five members of a backup, all regular files, every checksum
  matches, the manifest has a known format, version and date, the copy of the database is one, and the copy of the
  files has no link nor a path that leaves the vault. What is decrypted goes by pipes and is never written on the
  computer, but by `--decrypt`, which says that the file holds the keys, gives it mode 600, never overwrites and
  writes neither into the fleet folder nor into a Git work tree.
- **A backup of another instance** is one that the recovery key does not open. The names that a store gives are only
  taken when they have the form of a backup.
- **`verify`** says each destination on its own and exits 1 if any fails: it cannot be listed or downloaded, it has no
  backup, its last one does not pass the check, or it is more than 48 hours old, or dated in the future (more than 5
  minutes), by its manifest or by its name.
- **`create <name> --from-backup latest|<file>`** needs the record of the instance, in `instances/` or `archived/`
  (also the one that `destroy` or `forget` left there): its
  recovery key is what opens the backup, also for a file given by hand, and it is never replaced. `latest` is the
  newest name in the destinations that answer, taken from any that has it whole; a destination that cannot be listed
  is said. An older backup is never taken by itself. A backup of a newer release than the one `tejente-fleet`
  installs is refused, saying which one is needed. All of this, and the old server, is looked at before anything is
  made or written.
- **The old server.** If its address still shows the host key that was kept, it stops. For a droplet the API is asked
  too: with a droplet of the instance there, or its address on one, it stops, and with an API that does not answer it
  stops as well. A droplet that DigitalOcean shows to be gone needs nothing more. In every other case its absence
  cannot be proved (no answer, another host key, a server of one's own), so `the old server is gone` has to be typed
  after reading what two instances at once do. It is looked at again just before restoring.
- **Order.** The record says `restore: pending` from the moment the new server is recorded until the backup is on it,
  and `restored` until the address and the backups are set. `list` and `create` say that the instance is not usable;
  `create <name> --from-backup latest` goes on from where it stopped, and once restored `create <name>` is enough. The
  installation before the restore has the domain and administrator e-mail of the record, a random password and
  `provisional-until-restore` as OpenRouter key, none of them shown.
- **A restore that did not end and was archived** (`destroy --without-backup`, `forget`) keeps where it came from: the
  next restore and `verify` look in that account, and both the server the backup came from and the one that restore
  was going to are looked at.
- **One backup per restore.** The record keeps which backup was sent. Once the server holds one, `--from-backup` with
  another is not taken and it is said; with the record at `restored`, `--from-backup` is refused: `create <name>` ends
  it. `destroy` of one in that state points to `create` first.
- **What it restores over:** only an installation with that fixed key, or a restore that was cut
  (`restore.unfinished`). With the `.env` of the backup it is restored already; with any other it stops. After the
  restore the `.env` of the server has to be, byte for byte, that of the backup.
- **On the server** the file arrives by the input of SSH, in a directory of mode 700 of `/opt/tejente` that goes at
  the end, on failure and on a signal. Once the whole file is there, a lost connection does not stop the restore.
- **After restoring:** another domain is set with `tejente config set TEJENTE_PUBLIC_URL` and `tejente restart`; the
  old DNS record, the links already sent, the redirect address of sign-in with Google, the address in the MCP clients
  and the domain of the mail are not changed, which is said. The nightly backups are set again for the same recovery
  key. An archived record leaves `archived/` at the end.
- **A lost droplet** is made again from its state: the reserved IP stays and moves to the new one. A restore on another
  account takes no state with it; what is left in the old account of DigitalOcean is said, and its states are kept as
  `archived/<name>/server.<account>.tfstate` and `dns.<account>.tfstate`, which no command reads or removes.
- **`destroy`** downloads the last backup from every destination and checks it before anything is removed.

## The server in DigitalOcean

Two OpenTofu modules in `deploy/fleet/digitalocean/`, which travel with `tejente-fleet`, each with its own state:
`server` (droplet, reserved IP, firewall) with the token of the servers, and `dns` (the record) with the token of the
DNS. Neither token reaches the process of the other. The modules are copied to a temporary directory and run there.

- **The droplet:** Ubuntu 24.04, `s-2vcpu-4gb` unless the account says another, never under 2 GB, monitoring, weekly
  backups unless the account turns them off, tags `tejente-fleet` and the name. `user_data`, SSH keys and image are
  ignored once it exists. `user_data` only refuses passwords over SSH.
- **The SSH keys** are registered through the API, not by OpenTofu, so that `destroy` never removes one that other
  servers may use. When the account has the public half of the key that `prepare` made for this computer, it is
  remembered for the new droplet and used with it, unless `TEJENTE_FLEET_SSH_IDENTITY` names one. A droplet that an
  earlier run made is remembered only when that key enters it.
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
- **`destroy`** first checks that the recovery key in the folder opens with the fleet key and is the one the server
  encrypts for, shows what goes and what stays, and asks for the name. Only then it stops Tejente, so that nothing is
  written after the backup, makes the backup, asks every store (with the credential that reads) for that file and its
  size, downloads and checks it, removes the DNS record and the server, and moves the record to `archived/`. If it fails or is cut while the
  droplet stays, it starts Tejente again, or says that it is stopped and how to start it: which is decided from what
  each OpenTofu did and from the droplets that DigitalOcean shows. When no answer comes, the droplet is taken as
  there. If all was removed when a signal arrives, it says so, and running `destroy` again archives the record.
  When the record says that the installation did not finish and the server answers with no `.env` and no volume of
  Tejente, there is nothing to back up.
  `--without-backup` skips the backup after a second confirmation, for a server that is lost, and says so when the old
  backups cannot be opened. On a server of one's own it leaves Tejente stopped and removes no data.
- **Nothing is called destroyed while it may be billed.** If the API shows a droplet that the state does not know, a
  reserved IP on a droplet of the instance that the plan does not remove (or does not list the addresses), the
  record says there was a server and the plan does not remove both its droplet and its reserved IP, or the record
  does not say its account, `destroy` lists it and asks for `archive anyway`. A plan of destroy of OpenTofu does not
  say what its refresh did not find, so what it removes is compared with the record. The reserved IP of a droplet
  that is gone still names it in the state: it is removed only when the API says that it is on no droplet. A DNS
  token that does not hold the zone, or that does not show the record, is said: the record may still point to an
  address that is released.
- **The account of the token** (its team or user uuid, from `GET /v2/account`, so the token needs `account:read`) is
  kept in the record when the server is made and compared before `create` and `destroy`: a token of another account
  would answer that nothing exists. It is not a secret.
- **A `destroy` cut halfway** stays at the step `destroying`. Run again, it backs up once more a server that is still
  there. If nothing of the server was removed, or its server was never reached, `create <name>` gives the destroy up
  and keeps the instance.
- **A cut of OpenTofu.** Ctrl-\ is treated as Ctrl-C. `apply` runs in a session of its own (`setsid`, or `perl` on macOS), with the signals of the
  terminal ignored by what relays its output: Ctrl-C or a closed terminal let it finish, and then the state is kept
  and pushed. An empty or unreadable state is never committed; the next run says so and offers the last committed
  one, or moves it aside.
- **What may cost money is always said**: once something may exist in DigitalOcean, every failing exit, signals
  included, says what and how to remove it. That of a `create` says first that running it again goes on.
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

## The test store

To try backups, `verify` and a rebuild with no store hired (SPRINT-177). It is a SeaweedFS container of a fixed version
on the computer of the administrator: lost with it, and not reachable at night by itself. Every command of an account
that has one says `TEST STORE`.

- **What it made.** The account holds the destination with `test_store` (an identifier) and `test_computer`; the
  record of an instance holds `test_store`, the address its server sends to. The computer keeps the port, chosen when
  the store is made, and the file of credentials under its configuration, outside the folder. The container and volume
  are named after the identifier and carry it in the label `org.tejente.fleet.store`: nothing without both is stopped
  or removed, and the identifier read from the folder has to be 16 hexadecimal digits.
- **Credentials.** The server's may only `PutObject` in the bucket (an action `Write` of SeaweedFS can also delete, so
  it is given by a policy). They reach the container by a file of mode 600 mounted read only.
- **Network.** Every port of SeaweedFS listens on the loopback of its container, since the gRPC port of its S3 takes
  orders with no credential; a forward publishes the S3 port alone, on `127.0.0.1`.
- **The tunnel.** `ssh -R 127.0.0.1:PORT:127.0.0.1:PORT`, the same address on the server and on the computer, on the
  connection that makes the backup: nothing is left to close. The nightly backup needs `store start --keep-open`,
  which holds one to each server until it is stopped. No service is installed.

- **Never a copy that is not there.** `store remove` asks each other destination, with the credential that reads,
  what it holds of each instance that sends to the store; what none is known to hold is said to be lost. `create` of
  such an instance schedules it again while a destination lacks its newest backup, as one added after, so that it is
  held there before the store is removed. `backup` and `destroy` say `TEST STORE` too.
- **Where the server listens** is read from it once the tunnel is open: an sshd with `GatewayPorts yes` takes every
  address, and such a tunnel is closed.

The check of `init` (a listing with the credential that reads) is for every destination, not only for this one.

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
- **Checked by hand on 2026-12-31** with one real droplet (s-2vcpu-4gb, fra1, Ubuntu 24.04): `cloud-init`, the reserved
  IP, the firewall, a public certificate with the DNS at another provider, the first backup through the tunnel to the
  test store, `verify`, and `destroy` after a last backup, which removed the three resources.
- **Not checked:** a DNS record made in DigitalOcean; the real answers of Resend; any S3 store other than SeaweedFS; what each one allows to a credential that only writes.

## Known limits

- The first SSH connection to a new droplet trusts the host key it is shown.
- A server that `prepare` got ready lets the user run anything as root with no password, and the key has no
  passphrase: whoever has the computer's key has the server, until `prepare --undo`.
- `open` does not ask before it connects, like `list` and `ssh`.
- A new fleet key would not open the states made with the old one: changing it needs the states encrypted again, which
  no command does yet.
- A droplet made by hand with another name and no tag of the instance is not seen. A firewall is looked for by its
  name. A reserved IP has no name nor tag: the ones on no droplet in the region are listed, without saying whose.
- Whoever can write the fleet folder can add an SSH key that a new server gives to root: `create` shows every key,
  with its comment, before the yes, and that is the only guard. They can also change the step or delete
  `recovery.age` so that `destroy` takes an instance for one never installed and makes no last backup; the name has
  still to be typed.
- An installation that failed after it wrote `.env` may have data: `destroy` asks for its last backup, and only
  `--without-backup` goes past.
- A change of the account (addresses of SSH, size, SSH keys) does not reach an instance that is already made: change
  it in the panel of DigitalOcean.
- A second `SIGKILL` or a computer that goes off during an `apply` can still leave the state empty, and what was made
  is then only in DigitalOcean. Without `setsid` and `perl`, a second Ctrl-C can too.
- OpenTofu also looks for providers in `~/.terraform.d/plugins`; what it finds must match the lock file, or it stops.
- Whoever can write the fleet folder can redirect an instance that is not finished, or `list` and `ssh` of any, by
  changing its address, its `known_hosts` or its `recovery.age`, or the destinations of its account. A later `create`
  shows the address and the host key and asks before it sends a secret; `list` and `ssh` do not ask. Give write
  access to the folder only to who administers the instances.
- Whoever has root on a server can read its data, encrypted or not. A provider normally processes personal data for its
  clients, which their contract has to cover.
- A backup is proved to be encrypted for the key of the instance, not to have been made by its honest server: the
  public key is on the server, so a compromised one can put a newer backup in the store with any content, including
  the image that its `.env` names, and `latest` takes it.
- The check decrypts the whole file about 17 times, so that nothing decrypted touches the disk: 13 s for 500 MB with
  the files on tmpfs, so about 2 minutes of CPU for 5 GB, for each destination. During `destroy` Tejente is stopped
  meanwhile.
- That an old server is gone cannot be proved for a server of one's own: it rests on what the user types. One that
  is off and comes back later works beside the new one.
- What was written after the last backup is lost with the server.
- A restore with `--from-backup` is not tried with a real droplet nor on macOS.
- `LICENSE` asks for a paid license per instance in some cases, and says how a provider may use the name.

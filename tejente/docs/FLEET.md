# tejente-fleet: run several instances of Tejente

`tejente-fleet` is a command for whoever runs more than one Tejente: a provider for its clients, or a company for
itself. From your computer it creates a server, or gets one of yours ready, installs Tejente on it with nightly
encrypted backups, lists your instances, and destroys or rebuilds one.

With a server of your own just installed, after [installing the command](#install), this is all there is to type on
your computer:

```bash
tejente-fleet init my-instances
cd my-instances
tejente-fleet prepare ubuntu@203.0.113.10
tejente-fleet create acme
tejente-fleet open acme
```

On the server you type one command at most, at its console: the one that shows the host key to compare.
[The first instance](#the-first-instance) says what each one does.

To see it work from end to end without hiring a store for the backups, follow [Try it first](#try-it-first).

To run a single instance you do not need it: see the [installation guide](../../docs/INSTALL.md). It is not a
service that watches your instances, it has no web panel, it does not update Tejente for you and it does not
monitor anything. Each instance has its own server.

**What was tried, and what was not.** It was developed and tested on Linux, against stand-ins and against Tejente
on a server in a container, with [SeaweedFS](https://github.com/seaweedfs/seaweedfs) as the S3 store, then by hand on
virtual machines and once on DigitalOcean: `create` of a droplet with a domain whose DNS is elsewhere and a public
certificate, its first backup, `verify` and `destroy`. **It was not tried** with a DNS record made in DigitalOcean, a
restore on a new droplet, the weekly backups of DigitalOcean, the real answers of Resend, any other S3 store,
**on macOS**, or on Windows with WSL. It is published for
Linux and WSL; on macOS it warns that it was not tried there. Try each step on something you can lose first.

## Install

You need Linux (or WSL) on amd64 or arm64, with `git`, `ssh`, `curl`, `jq`, `tar` and `unzip`. No root.

```bash
curl -fsSLO https://github.com/tejente/tejente/releases/latest/download/install-fleet.sh
less install-fleet.sh
sh install-fleet.sh
tejente-fleet version
```

It downloads the package of its release and checks it against the `SHA256SUMS` of the release. That shows that the
files arrived whole and are those of the release, **not who made them**: both come from the same place. It installs
in `~/.local/share/tejente-fleet` with the command in `~/.local/bin`, which has to be in your `PATH`. A command of
that name that the installer did not write is left alone.

To update it, download `install-fleet.sh` again and run it. `sh install-fleet.sh --version vX.Y.Z` installs a
given release, and `--from <directory>` takes `SHA256SUMS` and the package from a directory. Older versions stay in
`~/.local/share/tejente-fleet/versions`: remove them by hand when you like.

A `tejente-fleet` of a release installs that release of Tejente on the servers it creates. It does not change the
instances that already run.

## Try it first

A whole round, from an empty server to the same instance rebuilt from its backup, with the backups kept on your own
computer. **It is only for trying**: everything that is kept there is lost with your computer.

**You need:**

- your computer, with `tejente-fleet` [installed](#install) and Docker running (`docker ps` prints a table and no
  error);
- a server with Ubuntu Server or Debian, installed from zero with SSH, with 2 GB of memory and 10 GB free. It can be
  a virtual machine. You need its address (four numbers, such as `192.168.1.50`), a user and its password;
- a second server like it for the last step, or the same one installed again from zero;
- an [OpenRouter](https://openrouter.ai/keys) key.

In what follows, replace `user@192.168.1.50` with your user and address. When a command asks something, type the
answer and press Enter.

**1. Make the folder and an account.**

```bash
tejente-fleet init my-trial
cd my-trial
```

Answer `trial` for the name and `server` for the type. Press Enter alone for the base domain, for the SSH key and
for the bucket. You see `The account trial is in .../my-trial`, a warning that there are no backups yet, and a
command that shows the fleet key: keep a copy of the key.

**2. Start the test store.**

```bash
tejente-fleet store start trial
```

The first time it downloads SeaweedFS. You see `The test store of the account trial runs on this computer` and
`TEST STORE: it is on this computer`.

**3. Get the server ready.**

```bash
tejente-fleet prepare user@192.168.1.50
```

It shows the host key of the server: compare it with what `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` shows
on the server's own screen, and answer `y` when they are the same. Type the password of the server when `ssh` or
`sudo` asks. It ends without an error.

**4. Create the instance.**

```bash
tejente-fleet create acme
```

Give the address of the server and its user, `localhost` as the domain, your e-mail and the OpenRouter key, press
Enter alone for the Resend key (no mail), and answer `y` to start (and to the host key, when it asks). It takes some minutes. Then it shows **once** the
administrator's password and the recovery key: copy both and type `yes`. It ends with the first backup made, and says
`TEST STORE` again.

**5. Sign in.**

```bash
tejente-fleet open acme
```

Your browser opens the sign-in page: use the address of the administrator and the password of step 4. Make something
that you can recognise later, such as a network. Ctrl-C in the terminal closes the connection.

**6. Make a backup and check it.**

```bash
tejente-fleet backup acme
tejente-fleet verify acme
tejente-fleet list
```

`verify` ends with a line that has `: ok: tejente-backup-` and says that it opens and its parts match. `list` shows
the instance, healthy, with the time of its last backup.

**7. Keep the nightly backup working (only if you leave the instance running).**

```bash
tejente-fleet store start --keep-open trial
```

The server has no other way to your computer: while this command runs, you see `The tunnel is open to acme` and the
nightly backup arrives. Ctrl-C ends it. **A night without it, that backup fails.** It cannot ask for the passphrase of
an SSH key: the key that `prepare` makes has none.

**8. Destroy it, and rebuild it from its backup.** If step 7 is still running, press Ctrl-C first. The test store has to
be running: `tejente-fleet store start trial` if it is not.

```bash
tejente-fleet destroy acme
```

It says `TEST STORE`, asks you to type `acme` (answer `y` first if it asks whether that is your server), then makes a
last backup and says that it `is in the store, opens and its checksums match`. Now **turn the first server off** (two
copies of one instance must never run at once). Install the second one, or the first one again from zero, then:

```bash
tejente-fleet prepare user@192.168.1.51
tejente-fleet create acme --from-backup latest
```

Type `the old server is gone` when it asks, then the address and user of the new server, and answer `y` to start.
When it ends, `tejente-fleet open acme` shows what you made in step 5, with the same password.

**9. Destroy the instance of the trial and remove the store.** When you do not want it any more (to keep it, see
[From the test store to a real one](#from-the-test-store-to-a-real-one) instead):

```bash
tejente-fleet destroy acme
```

It asks you to type `acme`. Then, and only then:

```bash
tejente-fleet store remove trial
```

It says how many backups the store holds and which instances have no other copy, asks, and deletes the store: **the
backups in it are gone for good**. It touches nothing else of your Docker.

To put the store aside without deleting anything, `tejente-fleet store stop trial` stops it and keeps what it holds,
and `tejente-fleet store start trial` takes it up again.

### From the test store to a real one

To keep an instance that you made while trying, give it a real [S3 destination](#s3-destinations) and **see a backup
of it there before you remove the test store**. In this order:

1. `tejente-fleet init`, with the name of the account: answer `y` to add a destination, and give the real one. Your
   server does not send to it yet.
2. `tejente-fleet create acme`, with the test store running: it schedules the nightly backups again, to both, and
   makes a first one.
3. `tejente-fleet verify acme`: the line of the real destination has to end with `every checksum matches`. **Do not go
   on until it does.**
4. `tejente-fleet store remove trial`: it says, for each instance, that the other destination holds its newest backup.
   If it says that no other destination holds one, answer `n` and go back to step 2.
5. `tejente-fleet create acme`: the server stops sending to the store that is gone.

The older backups of the test store are not copied to the real one.

If something stops you: `the test store of the account trial is not running` means that step 2 has to be run again
(after a restart of your computer, for example). `does not let the tunnel listen` means that the SSH of the server
has `AllowTcpForwarding` off.

## The fleet folder and the fleet key

Everything about your instances is kept in one folder: accounts, instances, the recovery key of each one
(encrypted) and the OpenTofu states (encrypted). No token, password, S3 credential or backup is ever in it.

```bash
tejente-fleet init my-instances
```

Without a name it uses the current directory, or `TEJENTE_FLEET_DIR`. The first `init` makes the **fleet key**,
which opens the recovery keys and the states, and keeps it outside the folder: in the keyring (`secret-tool`) when
there is one, otherwise in a file of mode 600 under `~/.config/tejente-fleet`. It shows how to read it.
**Store a copy in a password manager now.** Nothing can make it again.

To share the folder, or to keep a copy of it, make it a clone of a **private** Git repository before the first
`init`. Each command that changes something then takes a lock by a push, so two people do not act on one instance
at once. Give write access only to who administers the instances: whoever can write the folder can add an SSH key
that a new server gives to root, or change the address that `list` and `ssh` use.

Secrets can also come from the environment, which wins over everything: `TEJENTE_FLEET_KEY`, and for an account
called `acme`, `TEJENTE_FLEET_ACME_TOKEN`, `TEJENTE_FLEET_ACME_TOKEN_DNS`,
`TEJENTE_FLEET_ACME_DEST1_WRITE_KEY_ID`, `TEJENTE_FLEET_ACME_DEST1_WRITE_SECRET`,
`TEJENTE_FLEET_ACME_DEST1_READ_KEY_ID` and `TEJENTE_FLEET_ACME_DEST1_READ_SECRET`.

## Accounts

`init` adds or changes an account: where its servers are and where its backups go. It is of kind `digitalocean`,
where `tejente-fleet` makes the server, or `server`, where you give it one that exists.

It asks for the SSH public keys that may reach the servers, and for the backup destinations. For a `server`
account, an empty answer to the first question takes the key of your computer, the one `prepare` uses (it is made
if there is none). For DigitalOcean also: region, token, base domain, size (2 GB of memory at least; `s-2vcpu-4gb` by
default), the addresses that may use SSH, and the weekly backups of the droplet (20 % of its price).

### The token of DigitalOcean

Use a team or project only for this, and a token of its own. `tejente-fleet` reads the account, the sizes and
prices, and reads and writes droplets, reserved IPs, firewalls, SSH keys, tags and DNS records. With a token of
custom scopes it needs at least `account:read`, which tells one account from another, and those of these
resources; **the exact list of scopes was not tried with a real token**. A token with read and write access works.

When the DNS of your base domain is in another account of DigitalOcean, `init` asks for a second token, which only
needs the DNS. The token of one account never reaches the OpenTofu of the other.

### S3 destinations

A destination is a bucket in any S3-compatible store, better of another provider than the server. You give two
credentials:

- one that **writes**, which goes to the server. Give it the least your store allows: it should not list, read or
  delete;
- one that **reads and lists**, which stays on your computer and is used by `verify`, `destroy` and `create
  --from-backup`.

Set up in the bucket what your store offers against removal (versioning, object lock) and how long it keeps old
backups: nothing removes them from the store. **The only store tried is SeaweedFS.** With any other, run
`tejente-fleet verify acme` after the first backup, and try to restore one, before you rely on it.

`init` asks each destination as you add it, by listing it with the credential that reads: it tells wrong credentials,
a bucket that is not there and a store that does not answer apart, and saves such a destination only if you say yes.
It asks nothing with the credential that writes: the first backup proves that one.

For trying only, `tejente-fleet store start` makes a store on your computer instead: see [Try it
first](#try-it-first).

## The first instance

With an account of DigitalOcean, `create` makes the server: skip to it. With a server of your own, get it ready
first.

### prepare: a server of your own

You need a Debian or Ubuntu server on amd64 or arm64, its address, and a user with its password that may use
`sudo`, or root. When you install Ubuntu Server, tick **Install OpenSSH server**, and use the user you make there:
root normally cannot enter by password. In the fleet folder:

```bash
tejente-fleet prepare ubuntu@203.0.113.10
```

Without a user it is `root`; an SSH port other than 22 goes as `ubuntu@203.0.113.10:2222`. It:

- shows the host key of the server and asks: compare it with the one the server shows at its console with
  `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`. Nothing is sent before;
- takes the key that `TEJENTE_FLEET_SSH_IDENTITY` names, or the one already used for this server, or makes a key of
  SSH for your computer, once, in `~/.config/tejente-fleet/ssh` with mode 600, and adds its public half to `~/.ssh/authorized_keys` of that user;
- for a user that is not root and needs a password for `sudo`, writes `/etc/sudoers.d/tejente-fleet`, checked with
  `visudo` first, so that the user runs any command as root **with no password**. It says so and asks before.
  **Whoever has the key of your computer then has the server.** The key has no passphrase, as each command opens
  several connections; if you want one, name a key of your own and load it in an SSH agent first;
- checks what Tejente needs: the system, the architecture, 2 GB of memory, 10 GB of free disk, ports 80 and 443,
  and systemd, and that no other Tejente is there;
- with less than 10 GB free and space unassigned in the volume group of `/` (the installer of Ubuntu leaves half
  of it), says how much and asks before growing `/`. Without LVM, or without free space, it only says so;
- when the server has the host key of an instance of the folder, as a cloned virtual machine does, says so and
  offers to make new host keys, which `create --from-backup` needs. A copy that already has Tejente installed is
  not made ready: it holds the data of that instance, and running both would run it twice. It says how to remove
  it; `prepare` removes nothing. A server that an archived instance used, at the same address, is only said.

The passwords of the server are typed to `ssh` and `sudo` themselves: `tejente-fleet` does not see them. Run it
again after anything that stops it: it changes only what is missing. The choice of key is remembered by your
computer, not by the folder: on another computer, run `prepare` there too.

```bash
tejente-fleet prepare --undo ubuntu@203.0.113.10
```

takes the key and the permission of `sudo` away from the server, and nothing else. It refuses while an instance of
the folder uses that server.

### create

In the fleet folder:

```bash
tejente-fleet create acme
```

It asks for the domain (by default `acme.` under the base domain of the account), the e-mail of the administrator,
an [OpenRouter](https://openrouter.ai/keys) API key (its shape is checked, and OpenRouter is asked whether it
works: it asks for the data of the key and calls no model. A key that it refuses is not taken, and when it does
not answer that, you say whether to go on), optionally the [mail](#mail-of-an-instance), and who runs each store (it warns when a store is of the same
provider as the server). For DigitalOcean it shows the price a month, read from the API, and what it will make, and
asks before making it. Then it shows the host key of the server: compare it with the one in the console of the
droplet (the first connection to a new droplet trusts what it is shown).

When it ends, it shows **once** the administrator's password and the **recovery key** of the instance. Store both
outside your computer and the server. The recovery key opens the backups of this instance. Until you answer `yes`
it asks again; Ctrl-C leaves it for the next run, which shows them again. Then sign in at
`https://acme.your-domain/log-in` and set up the first network.

Run the same command again after anything that stops it: it goes on from the step it reached. What may cost money
is always said.

For a new droplet, when the account has the public key that `prepare` made for your computer, that key is the one
used with the droplet, and remembered for it (`TEJENTE_FLEET_SSH_IDENTITY` still wins). With no such key in the
account, your own SSH keys and agent are used.

### open: the web

```bash
tejente-fleet open acme
```

With a domain it says the address and opens it in your browser. With `localhost` as the domain (to try Tejente, or
for a server with no public address) it opens a tunnel from a free port of `127.0.0.1` to the server, opens the
browser there, says the address, and closes the tunnel at Ctrl-C. It needs no `sudo`. An instance installed by a
release before this one only takes port 80: `open` says so and gives the command with `sudo`.

A browser keeps one session cookie for `localhost`, whatever the port: with two such instances open in the same
browser, signing in to one signs you out of the other. Use another browser, another profile or a private window.

### A custom domain

A domain under the base domain of the account gets its DNS record made. For any other, `create` shows the record to
create where the DNS of the domain is, and waits until it resolves. The certificate is asked for by the server once
the domain points to it. Certificate authorities limit how many certificates they give a domain in a week.

### A server of your own

With an account of kind `server`, `create` asks for its address and user (the ones given to `prepare`). When it
cannot enter, or the user has no `sudo`, it offers to do what `prepare` does. A server that already has a Tejente
that this folder did not install is not touched. It needs what
[the installer needs](../README.md#install-on-a-server), and systemd for the nightly backups.

## Looking after instances

```bash
tejente-fleet list
tejente-fleet open acme
tejente-fleet config acme openrouter
tejente-fleet config acme resend
tejente-fleet config acme resend --clear
tejente-fleet ssh acme
tejente-fleet backup acme
tejente-fleet backup acme --download ~/copies
tejente-fleet backup acme --download ~/copies --decrypt
tejente-fleet verify acme
```

- `list` shows address, version, health and last backup of each instance; after a failed one, the last good one.
- `ssh` opens a session on its server.
- `config acme openrouter` changes the OpenRouter key: it asks for it hidden, checks it as `create` does, saves it
  on the server with `tejente config set`, restarts Tejente (its web stops for some seconds) and says whether it is
  healthy. A key that is not one, or that OpenRouter refuses, is not saved.
- `config acme resend` sets or changes [its mail](#mail-of-an-instance), and `--clear` takes it away.
- `backup` makes one now. `--download` brings it, still encrypted; with `--decrypt` the file holds the keys of the
  instance, gets mode 600 and is never written into the fleet folder or a Git work tree.
- `verify` downloads the last backup of each destination, opens it and checks every part of it. It fails when a
  destination does not answer, has none, or its last one is more than 48 hours old. It works for an archived
  instance too. **Run it regularly**: nothing else tells you that your backups can be restored.

With no destination in the account, the instance has no backups, and `create` says so. Add one with `init` and run
`tejente-fleet create acme` again.

### Updating an instance

There is no command for it yet. One instance at a time:

```bash
tejente-fleet ssh acme
sudo tejente update
```

`tejente update` makes a backup first; how to go back is in [the README](../README.md#update-and-roll-back).

### Mail of an instance

An instance sends its mail (invitations, recovery of passwords, the PIN of Claude and ChatGPT, notices) by
[Resend](https://resend.com) or by your own SMTP server; without either, invitations show a link to copy, a lost
password cannot be recovered by e-mail and no PIN is sent to connect Claude or ChatGPT (a network with
[its own mail](../README.md#mail) still sends them to the people who belong to it and to no other).

Setting the mail also lets Claude and ChatGPT connect to every network (`TEJENTE_OAUTH_NETWORKS=*`), unless you have
set that variable yourself. `--clear` leaves that line as it is.

**By Resend.** `create` asks for a Resend API key after the OpenRouter key, and leaving it empty means no mail. With
a key it asks for the sender (`red@your-domain` or `Tejente <red@your-domain>`), of a domain that you verified in
Resend: `tejente-fleet` does not create or verify domains, and sends no test message. Both are written with the
first configuration of the server, before Tejente starts. Later:

```bash
tejente-fleet config acme resend
tejente-fleet config acme resend --clear
```

The first sets or changes both, and the second takes both away after a yes. Each restarts Tejente, so its web stops
for some seconds. A change takes both values or neither: when the key is not saved, the sender of before is put
back. If that cannot be done, or `--clear` takes the key and not the sender, it says what is left and which command
to run again.

The key is checked before it is saved, with a question that sends nothing (the list of the domains of the key):

- a key that Resend refuses is not taken. One that may **only send** (`Sending access`) is good, but with it Resend
  does not tell whether the domain of the sender is verified;
- with a key of full access, a domain of the sender that is not verified is told, and you may go on;
- when Resend does not answer that question, or answers something that does not settle it, you say whether to go on.

A restore keeps the mail of the backup and asks nothing.

**By SMTP**, set it by hand: open `tejente-fleet ssh acme`, set each variable with `sudo tejente config set NAME`,
then `sudo tejente restart`; the variables are in [Mail](../README.md#mail). With an SMTP server set, `config acme
resend` says so and changes nothing. DigitalOcean blocks outgoing ports 25, 465 and 587: use Resend, or an SMTP
server on port 2525.

## Recovering

An instance is rebuilt from its backup and the fleet folder, on a new server:

```bash
tejente-fleet create acme --from-backup latest
tejente-fleet create acme --from-backup ~/copies/tejente-backup-20261230T030000Z.tar.age
```

- The record of the instance has to be in the folder, in `instances/` or `archived/`: its recovery key opens the
  backup.
- `latest` is the newest backup of the destinations that answer. An older one is never taken by itself: give the
  file.
- If the old server may still exist, you are asked to type `the old server is gone`. Two instances of one at once
  both send mail and both write backups.
- If it stops half way, run the same command again. Until it ends, the instance is not usable.
- A restore that did not end and was archived, as with `forget`, looks when it is run again only at the backups of
  the first account, the one the instance came from.
- **What was written after the last backup is lost.**
- If you change the domain, the links already sent, the redirect address of sign-in with Google, the address in the
  MCP clients and the domain of the mail are not changed for you.

Without `tejente-fleet`, a backup is an [age](https://github.com/FiloSottile/age) file: decrypt it with the
recovery key and use `sudo tejente restore` on any server ([Restore](../README.md#restore)).

## Destroying and forgetting

```bash
tejente-fleet destroy acme
tejente-fleet destroy acme --without-backup
tejente-fleet forget acme
tejente-fleet unlock acme
```

- `destroy` stops Tejente, makes a last backup, checks it in every destination, and only then removes the server,
  its address and its DNS record. On a server of your own it leaves Tejente stopped and removes no data.
  `--without-backup` is for a server that is lost, and asks twice. It does not say "destroyed" while something may
  still be billed. DigitalOcean keeps the weekly backups of a destroyed droplet until their retention ends.
- `forget` stops managing an instance and touches nothing on the server.
- `unlock` removes the lock that a run that died left.

The record of a destroyed or forgotten instance stays in `archived/`, with its recovery key: its backups can still
be opened. The name is not used again. SSH keys that were registered in DigitalOcean stay: remove them in the panel.

`tejente-fleet help` lists every command, and `tejente-fleet version` the release.

## Handing an instance to a client

It is simplest when the client owns the account where the server is from the start, and you use a token it gave you.

1. Give the client the **recovery key** of the instance and the last backup, or access to its store. The recovery
   key was shown when the instance was created. It is also in `recovery.age`, in the folder of the instance, which
   your fleet key opens with the `age` that `tejente-fleet` downloaded to `~/.cache/tejente-fleet/bin` (a file named
   like `age-v1.4.0-linux-amd64`). In the fleet folder, with the command that `init` showed to read the fleet key in
   place of `<read-the-fleet-key>`:

   ```bash
   <read-the-fleet-key> | ~/.cache/tejente-fleet/bin/age-v1.4.0-linux-amd64 -d -i - instances/acme/recovery.age
   ```

   It prints the key on your screen. Or have the client make a key of its own and set the nightly backups with it:
   `sudo tejente backup-schedule set` on the server.
2. Have it change the administrator's password, the OpenRouter key and the mail credentials.
3. Put the client's SSH key on the server and remove yours, and revoke your token in its account.
4. **The server keeps its own copy of the S3 credentials** that write, and goes on writing to your store with them.
   Deleting them from your computer changes nothing there: revoke them at the provider of the store, and have the
   client set its own with `sudo tejente backup-schedule set`.
5. `tejente-fleet forget acme`.

**An instance under your base domain**, such as `acme.example.org` where `example.org` is yours, keeps that name, and
its DNS record stays in your DNS: `forget` does not touch it. Either keep the record for the client, or have it move
to a domain of its own (`sudo tejente config set TEJENTE_PUBLIC_URL`, then `sudo tejente restart`) and remove your
record afterwards. While the record is yours, you decide where the name points.

**Never give the fleet key or the fleet folder**: they open every instance. The state of the server does not move
with the instance: the client removes it in the panel of DigitalOcean.

## What is lost with each lost key

| Lost | What happens |
|---|---|
| Fleet key | The servers keep running. You cannot open their states (remove them in the panel) nor the recovery keys in the folder: **without your copies of the recovery keys, the backups are lost**. |
| Recovery key of an instance | Nothing while you have the fleet key and the folder, which hold it. With neither, **its backups cannot be opened**. |
| The fleet folder | The servers keep running and you manage them by hand. The recovery keys in it are lost: your own copies are what is left. |
| SSH private key | `list` and `ssh` cannot reach the servers. Add a new one through the console of the provider. |
| Token of DigitalOcean | Make another in the panel and give it to `init`. |
| S3 credentials | Make new ones in the store and give them to `init`; a server keeps writing with the old one until you set it again. |
| Administrator's password | See [a lost password](../README.md#a-lost-password). |
| `TEJENTE_VAULT_KEY` of an instance | It is in its `.env`, which is in every backup. Without the server and without a backup, the documents cannot be read. |

## Personal data and license

Whoever has root on a server can read its data, and so can whoever holds the recovery key and a backup. A
provider normally processes personal data on behalf of its clients: that has to be in your contract with them,
with where the servers and the backups are, who has access, how long backups are kept and what happens at the end.
A backup made before data was removed still holds it until the store deletes it.

Tejente is under the [Business Source License](../../LICENSE). In some cases it asks for a **paid license for each
instance**, according to the revenue of the organization that runs it, and it says how you may use the name when you
offer Tejente to others. Read it before you run instances for clients.

## Known limits

- The first SSH connection to a new droplet trusts the host key it is shown.
- `prepare` leaves the user able to use `sudo` with no password while the instance is managed: `backup`, `destroy`
  and a restore need it.
- Two instances at `localhost` share the session cookie in one browser.
- Like `list` and `ssh`, `open` does not ask before it connects: whoever can write the fleet folder can send it,
  and the password you type there, somewhere else. Give write access only to who administers the instances.
- `prepare`, `create`, the nightly backup and the restore on another server were tried on virtual machines with
  Ubuntu Server 26.04, on a local network and at `localhost`. With a domain, only a droplet was tried, and no restore.
- A change of an account (SSH addresses, size, SSH keys) does not reach instances already made: change it in the
  panel of DigitalOcean.
- A new fleet key would not open the states made with the old one, and no command changes it.
- A droplet made by hand with another name and no tag of the instance is not seen. Reserved IPs have no name: the
  ones on no droplet are listed without saying whose they are.
- Whoever can write the fleet folder can add an SSH key to new servers, redirect an unfinished instance, or make
  `destroy` take an instance for one never installed. `create` shows the keys and the server before it sends a
  secret; `list` and `ssh` do not ask.
- An installation that failed after it wrote `.env` may hold data: `destroy` asks for its last backup, and only
  `--without-backup` goes past.
- A `SIGKILL` or a computer that goes off while OpenTofu changes something can leave the state empty, and what was
  made is then only in DigitalOcean: look in the panel.
- A backup is shown to be encrypted for the key of the instance, not to come from an honest server: a compromised
  server can put a newer backup in the store with any content, and `latest` takes it.
- Checking a backup decrypts the whole file about 17 times: about 2 minutes of CPU for 5 GB, for each destination,
  while `destroy` keeps Tejente stopped.
- That an old server of your own is gone cannot be proved: it rests on what you type.

## Testing with a real droplet

For who develops `tejente-fleet`, before a release that changes `deploy/fleet/`. From a checkout, with an account of
DigitalOcean **only for tests** and a store:

```bash
export DROPLET_TEST_TOKEN=... DROPLET_TEST_DOMAIN=example.org
export DROPLET_TEST_BUCKET=... DROPLET_TEST_ENDPOINT=https://... DROPLET_TEST_PREFIX=droplet-test
export DROPLET_TEST_WRITE_KEY_ID=... DROPLET_TEST_WRITE_SECRET=...
export DROPLET_TEST_READ_KEY_ID=... DROPLET_TEST_READ_SECRET=...
tejente/deploy/fleet/droplet_test.sh
tejente/deploy/fleet/droplet_test.sh --clean
```

`DROPLET_TEST_DOMAIN` has to be a DNS zone of that DigitalOcean account, as it is listed under Networking > Domains,
and not a subdomain of one; when the zone is in another account, give its token as `DROPLET_TEST_TOKEN_DNS`.

It costs money, and asks first. It creates an instance with a subdomain of its own, checks its certificate, asks
you to sign in, backs it up, verifies, destroys it and looks that nothing is left, and writes a report with the
commit, the version and the result of each step, with no secret, for the pull request of the release. When it
cannot remove something it says so: then run `--clean`, which lists what tests left and removes it after asking,
and look in the panel. A reserved IP on no droplet that no run is known to have made is named and not removed, and
then neither the test nor `--clean` ends well: see to it in the panel. Keep the tokens out of your shell history.

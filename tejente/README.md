# Tejente: application

Elixir umbrella with the whole product. `apps/tejente_web` is the web and MCP interface; the bounded contexts are
`tejente_knowledge`, `tejente_networks` and `tejente_accounts`. Architecture and conventions: [`CLAUDE.md`](CLAUDE.md),
[`docs/CONTEXT_MAP.md`](docs/CONTEXT_MAP.md) and [`docs/DECISIONS.md`](docs/DECISIONS.md).

## Develop

With PostgreSQL up (`docker compose up -d db`), from this directory:

```bash
mix setup
```

```bash
mix phx.server
```

Then visit [`localhost:4000`](http://localhost:4000). `scripts/verify.sh` runs every check.

The tests of the S3 vault need SeaweedFS too (`docker compose up -d s3`). Without it they fail; to run the rest,
`TEJENTE_TEST_S3=off mix test` leaves them out and says so (`scripts/verify.sh` does not accept it).

## Run it (release) and create the first network

`mix phx.server` is not the way to run the whole product: the periodic jobs, the real adapters (OpenRouter, the
vault, mail) and the MCP endpoint are configured for a **release** (`config/runtime.exs`, production block).
Nothing is read from a `.env` file by itself: you load it into the shell.

1. **Database** (PostgreSQL 17 with pgvector, port 5436):
   ```bash
   docker compose up -d db
   docker compose exec db createdb -U postgres tejente
   ```
2. **Environment**: `cp .env.example .env`, fill the REQUIRED values (`DATABASE_URL`, `SECRET_KEY_BASE`,
   `OPENROUTER_API_KEY`, `TEJENTE_VAULT_DIR`, `TEJENTE_VAULT_KEY`; the file says how to generate each) and, if invitations are
   to be e-mailed, `TEJENTE_MAIL_FROM`, `TEJENTE_PUBLIC_URL` and [one of the two providers](#mail). Then load it in the shell you will use:
   ```bash
   set -a; source .env; set +a
   ```
3. **Build, migrate, start**:
   ```bash
   MIX_ENV=prod mix assets.deploy && MIX_ENV=prod mix release
   _build/prod/rel/tejente/bin/migrate
   _build/prod/rel/tejente/bin/tejente start
   ```
   The web is at `http://localhost:$PORT`.
4. **The instance admin**: set `TEJENTE_ADMIN_EMAIL` and `TEJENTE_ADMIN_PASSWORD` in `.env` (12 characters or more) before
   starting. At every start the account is created if it does not exist and given the instance admin role; an
   existing account keeps its own password, so after the first start you can remove **both** lines (the release refuses
   to start with only one). Sign in at `/log-in` with it. **This account is never a member of a network** (nor is any
   account with a platform role): to use a network too, you need a second account with another e-mail. If the address
   belongs to a member, the application starts without giving the role and the log says so. (To promote an account that
   already registered and is in no network, without those variables, run against the running release:
   `bin/tejente rpc 'IO.inspect(TejenteWeb.Release.make_instance_admin("you@example.com"))'`.)
5. **The first network, from the web**: signing in with that account opens `/setup`, which checks the installation
   (with mail configured it sends a test mail to that account), creates the network and names its administrator. With
   mail configured, naming yourself asks for a code sent to that e-mail before the account is created. More networks are created in `/admin/networks`. From then on
   `/networks` lists a network to its members, and its admin manages areas and members in **Administer the network**.
   Each member creates their API keys inside the network (**Connect** → **With an API key**); a key only
   works in that network. Keys created before network scoping have no network: revoke and recreate them.

## How a network gets its people

**The instance account creates networks and invites only the first administrator of each one.** It does not add
members, create accounts for them or reset their passwords.

- **First administrator.** In `/admin/networks`, a network without one offers «Name its administrator» (name and
  e-mail; not the instance account, nor any account with a platform role). They get an invitation, also when the
  e-mail already has an account. With mail configured it is e-mailed and the instance never sees the link; if
  sending fails, withdraw the invitation and make another. Without mail the link is shown once, to be passed on.
  While the network has no administrator, the invitation can be withdrawn and another made.
- **Everybody else** is invited by the network's admin (**Administer the network** → **Members**), who may make them
  administrators too, or create an account with a temporary password.

### A lost password

- **With mail of the instance:** «Forgot it?» on the sign-in page sends a link to choose a new one. It works for
  everybody.
- **Without it, with the mail of a network:** «Forgot it?» and sign-in with a code work for the people who belong
  to that network and to no other. Whoever belongs to several networks, or is the account of the instance, gets
  nothing until the instance has mail.
- **With no mail anywhere:** a network's admin resets, from the members screen, a member who belongs to no other network.
  Nobody else can: for an administrator, or a person in several networks, configure the instance's mail first.
- **To configure the mail** of an installation that has none, see [Mail](#mail).

### Mail

The instance sends its mail (invitations, recovery of passwords, the PIN of Claude and ChatGPT, notices) through
**Resend** or through **your own SMTP server**, never both; without either, invitations show a link to copy. Both need
`TEJENTE_MAIL_FROM` (`red@example.com` or `Tejente <red@example.com>`) and `TEJENTE_PUBLIC_URL`. A start with a
missing or invalid variable stops and names it.

- **Resend:** `RESEND_API_KEY`, and a sender of a domain verified in Resend.
- **SMTP:** `TEJENTE_SMTP_HOST`, `TEJENTE_SMTP_PORT` (587 by default), and `TEJENTE_SMTP_USERNAME` with
  `TEJENTE_SMTP_PASSWORD` (both, or neither for a relay that authorizes by address). The connection is always
  encrypted: TLS from the start on port 465 and STARTTLS on the others (`TEJENTE_SMTP_TLS`, `tls` or `starttls`,
  overrides it). The certificate must be valid for the name in `TEJENTE_SMTP_HOST` (certificates signed by oneself
  are not taken, and an IP address rarely matches one). A server without STARTTLS gets nothing sent, not even the
  password. A delivery has 15 seconds; there is no queue nor retry, and accepted by the server does not mean
  received.
- **Microsoft 365** turns SMTP with user and password off by default since the end of December 2026. An
  administrator of the tenant can turn it on again for the mailbox that sends; Microsoft will announce when it is
  removed for good in the second half of 2027
  ([its timeline](https://techcommunity.microsoft.com/blog/exchange/updated-exchange-online-smtp-auth-basic-authentication-deprecation-timeline/4489835)).
  Sending with OAuth is not supported.
- **Gmail and Google Workspace** usually need an [app password](https://support.google.com/a/answer/176600):
  `TEJENTE_SMTP_HOST=smtp.gmail.com`, port 587, the address as user.

On a server installed with `install.sh`, set each variable with `sudo tejente config set NAME` (a password is asked
without showing it) and apply with `sudo tejente restart`. **To change from one provider to the other**, clear every
variable of the one you leave first (`config set` refuses the two at once), then set the new one:

```bash
sudo tejente config set RESEND_API_KEY --clear      # from Resend
sudo tejente config set TEJENTE_SMTP_HOST
sudo tejente config set TEJENTE_SMTP_USERNAME
sudo tejente config set TEJENTE_SMTP_PASSWORD
sudo tejente restart
```

From SMTP to Resend, clear `TEJENTE_SMTP_HOST`, `TEJENTE_SMTP_USERNAME`, `TEJENTE_SMTP_PASSWORD` and, if set,
`TEJENTE_SMTP_PORT` and `TEJENTE_SMTP_TLS`, then set `RESEND_API_KEY`. `TEJENTE_MAIL_FROM` stays.

**Seeing whether it works.** The instance account signs in to the menu of the instance (`/admin`). Under
**Settings > E-mail** it sees the provider, the sender and, over SMTP, the server and port (of the key, the user
and the password only that they are set), sends a test to its own address (at most 5 an hour) and copies the
commands above. Nothing is changed from that screen.

**The mail of a network.** The administrator of a network may configure its own Resend or SMTP under **Settings >
E-mail** of the network; its invitations, notices and PINs of secrets then go out through it, and through the one of
the instance if it fails. What lets a person into their account (recovery link, sign-in code, PIN of Claude and
ChatGPT, password notice) goes through it only for those who belong to that network and to no other; for anybody
else only through the mail of the instance. Claude and ChatGPT also need the network in `TEJENTE_OAUTH_NETWORKS`.
Only public servers on the ports 465, 587 or 2525 are taken, unless the server sets
`TEJENTE_MAIL_ALLOW_PRIVATE=true`. Passwords and keys are stored encrypted with a key derived from
`SECRET_KEY_BASE`: **changing it makes them unreadable** and each network has to write its own again. Whoever runs a
mail server can read what goes through it, the links of the invitations included.

**The AI key of a network.** The administrator of a network may write its own OpenRouter key under **Settings > AI**
of the network: it is tested before it is saved, and from then on that network pays its AI with it. Set a spending
limit on the key in OpenRouter. If the key stops working the one of the instance is **not** used: searching stops in
that network until its administrator fixes or removes it. The instance account may demand it, network by network, in
**Networks > Require its own AI key**; until the network has one, its AI does not work and its administrators see
what is missing. **AI costs** shows what each network pays apart, and the budgets count only what the instance pays.
The key is encrypted like the passwords above, and is also lost when `SECRET_KEY_BASE` changes.

**The AI credit on the screens.** For a network with a credit (see «Open registration»), **Settings > AI** tells its
administrators what it had, what is used and what is left, in USD, and whether it is in use, not used because the
network pays with its own key, spent, or stopped by the monthly limit of the instance, whose amount they are not told.
Spent or stopped, they see a notice on every screen until the network has a key that works; the one of the monthly
limit also goes with a higher limit or a new month. **Networks** shows the
instance account the same amounts and state of each network with credit. The other members see no amounts.

**Terms of use and privacy policy.** `/legal/terms` and `/legal/privacy`, linked from the sign-in page, show a
default text of Tejente, saying so, until you publish yours. In **Settings > Legal texts** write the name and the
contact of whoever runs the server and the two texts, in English and, if you want, in Spanish (without it the
English one is shown), preview them and publish. They take headings, lists, bold and links, and `{{operator}}` and
`{{contact}}`. Every publication is kept and the last one is in force. They are in the database, so `tejente backup`
copies them. The default text is not legal advice: read it, it promises things in your name. A person may ask you to
delete their account and Tejente has no button for it: you do it by hand.
Each person accepts them when they create their account, and after you publish again (or if they never did) they
see a notice with «Accept» that does not block them. The page says how many accounts have accepted the
publication in force, not who.

**Open registration.** The instance account may let anybody create an account and a network of their own, in
**Settings > Registration**. It is closed until you open it, and it needs two things:

- Mail of the instance, to check the address of whoever registers.
- Your own terms of use and privacy policy, published once (see above).

Each person gets one network, which they administer. You set how many networks there may be, how many invitations
each one sends a day and how many MB of files it keeps. **Networks** marks them, and you may
suspend or delete them. For Claude and ChatGPT to connect to them, `TEJENTE_OAUTH_NETWORKS` has to be `*`. Offering
Tejente to third parties may need a paid license: see [License](../README.md#license).

Under **AI payment** you choose who pays the AI of the networks created from then on:

- **Whoever registers** (the default): they write their own OpenRouter key, which is tested before the network is
  created.
- **This instance**: each new network gets a credit in USD (1.00 unless you change it, at most 1,000) that pays with
  the key of the instance, and nobody is asked for an OpenRouter account or key. The credit is fixed when the network
  is created: changing the setting does not touch the networks that exist, and it is not renewed. Once it is spent the
  AI of that network stops, and it goes on if its administrators add a key of their own in **Settings > AI**.

All the credits together share a **monthly cap** (100.00 USD unless you change it) that counts by the UTC month.
Reached, the calls paid with credit stop until the next month or a higher cap and, while new networks are born with
credit, registration closes as when there is no room. The limits are checked before each call, so calls made at once
may go a little over a credit or the cap: put a spending limit on the OpenRouter key of the instance too. The page
says what was spent this month and what is left.

Going back to the version before this one, registration asks for a key again, and the networks born with credit stop
their AI until they have a key of their own.

When you change who pays, review your published terms of use and privacy policy: they are yours and the server never
changes them.

You may also say how many days those networks last (0, the default: they do not end). The date is fixed when each
one is created; **Networks** shows it, and you may change it or remove it there. Its administrators get an e-mail 7
days and 1 day before, and nothing is deleted until a day has passed since the last one went out: if the mail of the
instance fails, the network waits. Then it is deleted with its knowledge and its files, and with the account that
created it unless that account is in another network. It cannot be undone, and the people of the network have no way
to export its knowledge. The backups made before keep that data until they are replaced.

### Four limits

- Without mail, whoever sees the link of the first administrator could join with it.
- Whoever runs the mail server of a network can enter the accounts that belong only to that network.
- Whoever controls the server or the database can always do more than the app.
- A network whose only administrator also loses their mailbox is not recovered from the app: **have two
  administrators**.

## Languages

The UI is translated with Gettext (English in the code, `es` complete). Adding a language is a folder of
`apps/tejente_web/priv/gettext/` plus its code in `config :tejente_web, :locales`, with no
change in `lib/`. See [`docs/I18N.md`](docs/I18N.md): add a language in three steps, contribute a translation and
what to do when `mix gettext.check` fails.

## Install on a server

This is the install script. To compare it with Docker Compose, Coolify and Easypanel, see the
[installation guide](../docs/INSTALL.md). Every variable is in
[Environment variables](../docs/ENVIRONMENT.md). To create and look after several instances from your computer, see
[`tejente-fleet`](docs/FLEET.md).

On a clean Linux server (amd64 or arm64, 2 GB of memory, 10 GB of free disk, ports 80 and 443 free and open), with
a domain whose DNS points to it and an [OpenRouter](https://openrouter.ai/keys) API key:

```bash
curl -fsSL https://github.com/tejente/tejente/releases/latest/download/install.sh | sudo sh
```

The installer checks the machine and asks before each change: it installs Docker if it is missing (showing first the
commands of [Docker's guide](https://docs.docker.com/engine/install/), for Debian, Ubuntu, Fedora, CentOS and RHEL;
on another distribution install Docker Engine 25 and Compose 2.24.0 or later yourself), downloads the files of one
release, verifies them against its `SHA256SUMS`, and installs them in `/opt/tejente` with the `tejente` command in
`/usr/local/bin`.

Then it asks:

- **Domain.** `tejente.example.com`, or `localhost` to try it on that machine over plain http.
- **Administrator e-mail and password** (12 to 72 characters). This is the account of the instance: it creates and
  manages networks and never enters them. So **do not use your everyday e-mail**, which you will use inside your
  network.
- **OpenRouter API key.**
- **Mail** (optional): `resend`, `smtp` or `none`. For Resend, a key and a sender of a domain verified there; for
  SMTP, the server, its port, the user and password if it asks for them, and the sender ([Mail](#mail)). With mail, the
  installer also sets `TEJENTE_OAUTH_NETWORKS=*`, which lets Claude and ChatGPT connect to every network (they need
  a PIN sent by e-mail). Setting both later with `tejente config set` does the same, unless you have set
  `TEJENTE_OAUTH_NETWORKS` yourself: its line in `.env`, even empty, is kept.

It generates the database password and the secrets, writes `/opt/tejente/.env` (readable only by root), starts
everything, waits until it is healthy and prints the address. **Copy `TEJENTE_VAULT_KEY` out of the server**
(`sudo grep '^TEJENTE_VAULT_KEY=' /opt/tejente/.env`): without it the stored documents cannot be read.

Sign in at `https://your-domain/log-in` with the administrator account. That opens the onboarding, which checks
the installation, creates the first network and names its administrator with **their everyday e-mail**. With mail
configured, the check sends a test mail to the administrator account (look at its inbox), and "Me, with another
account" first confirms your e-mail with a code. Without it the e-mail is not confirmed: check it, since it is what
recovers the password.

Running the installer or `tejente install` again never overwrites `.env`, and asks for no memory, disk or ports
of a server that is already installed. The installer does not update an installation:
[`tejente update`](#update-and-roll-back) does.

### The manual way: download, read, run

Take every file from the same release (replace `vX.Y.Z`), check them, read the scripts and run the installer on the
files you have:

```bash
mkdir tejente-install && cd tejente-install
for file in install.sh tejente docker-compose.yml Caddyfile env.example SHA256SUMS; do
  curl -fsSLO "https://github.com/tejente/tejente/releases/download/vX.Y.Z/$file"
done
sha256sum --check --ignore-missing SHA256SUMS
less install.sh tejente
sudo sh install.sh --from .
```

The checksums prove that the files arrived as the release has them, not who published them.

### The `tejente` command

Run it with `sudo`:

| Command | What it does |
|---|---|
| `tejente config` | Shows `.env`, with every secret (and every variable it does not know) hidden |
| `tejente config set NAME [VALUE]` | Changes one value. A secret is asked without echo, or read with `--stdin`; it is not accepted as an argument |
| `tejente config set NAME --clear` | Empties one value that is not required. An empty answer never clears a secret |
| `tejente config validate` | Checks `.env` and that compose reads it |
| `tejente config restart`, `tejente restart` | Validates and recreates the services, which reads `.env` again |
| `tejente start`, `stop`, `status` | The services |
| `tejente logs [-f] [app\|db\|caddy]` | The last lines of a log (`app` by default). Read them before sharing them: they may hold personal data |
| `tejente admin <e-mail>` | Makes an account that already exists an administrator of the instance. Use one that belongs to no network |
| `tejente backup [directory]` | [Backs up](#back-up) the database, the stored files and `.env` in one file |
| `tejente restore [--yes] <file>` | [Restores](#restore) a backup, replacing the data of the installation |
| `tejente update [vX.Y.Z]` | [Updates](#update-and-roll-back), with a backup first |
| `tejente rollback` | [Undoes](#update-and-roll-back) the last update, unless it skipped releases |
| `tejente backup-schedule [show \| set \| off]` | [Nightly backups](#nightly-backups-in-another-place), encrypted and sent to S3 |
| `tejente backup-run` | One of them now |

`config set` refuses to change `TEJENTE_VAULT_KEY`, `TEJENTE_EMBEDDING_MODEL`, `TEJENTE_EMBEDDING_DIMENSIONS`,
`SECRET_KEY_BASE`, `EVENT_SECRET_KEY` and `POSTGRES_PASSWORD`: the stored data depends on the values of the first
start. It also refuses `COMPOSE_*` variables, which would point Compose at other volumes. To turn mail off, clear
`TEJENTE_MAIL_FROM` and every variable of the provider (`RESEND_API_KEY`, or the `TEJENTE_SMTP_*` that are set).

Changing `TEJENTE_VAULT_BACKEND`, `TEJENTE_S3_BUCKET` or `TEJENTE_S3_PREFIX` **does not move the stored files**.
On a server that holds documents, follow [Moving a disk vault to S3](docs/FILE_UPLOADS.md#moving-a-disk-vault-to-s3)
before restarting: add the `TEJENTE_S3_*` variables, copy the files with the server still on disk, and only then
switch. A server already on S3 looks for its files in the bucket and prefix of `.env`: nothing moves them to another
one.

If you edit `.env` by hand, put a value with `$` or ` #` in single quotes, then run
`tejente config validate`. The commands refuse to read a line with text after a closing quote, and `config set`
does not replace an `.env` that is a symbolic link. The administrator variables only create the account; to remove them after the first start,
delete **both** lines (the application refuses to start with only one).

### Unattended

`--unattended` asks nothing and answers yes to every change, including installing Docker. It reads
`TEJENTE_PUBLIC_URL`, `TEJENTE_ADMIN_EMAIL`, `TEJENTE_ADMIN_PASSWORD` and `OPENROUTER_API_KEY` (required), and
`TEJENTE_MAIL_FROM` with `RESEND_API_KEY` or the `TEJENTE_SMTP_*` variables (not both providers),
`TEJENTE_OAUTH_NETWORKS`, `TEJENTE_EMBEDDING_MODEL`,
`TEJENTE_EMBEDDING_DIMENSIONS`, `TEJENTE_IMAGE` and `TEJENTE_TAG` (optional). Export them in a root shell, without
writing secrets on a command line, and run `sh install.sh --unattended`.

### Data, updates and the compose by hand

- **Data:** the volumes `pgdata` (database), `vault` (encrypted originals) and `caddy_data` (certificates) of the
  project `tejente-prod`. `docker compose down` keeps them; `docker compose down -v` deletes them.
- **Stopping:** the application is given 45 seconds (`stop_grace_period`) so that a recovery link, code or PIN
  being sent when it stops or updates still goes out. Keep at least that in a deployment of your own.
- **Without the installer:** `deploy/` has `docker-compose.yml` (application, PostgreSQL with pgvector and Caddy),
  `Caddyfile` and `.env.example`. Copy `.env.example` to `.env`, `chmod 600 .env`, fill it in (the file says how to
  generate each value) and run `docker compose up -d --wait`. In a checkout set `TEJENTE_TAG`, or build the image:
  `docker build -t tejente:local ..`, with `TEJENTE_IMAGE=tejente` and `TEJENTE_TAG=local`.
- **Tests of these files:** `deploy/tejente_test.sh` and `deploy/install_test.sh` (with stand-ins, nothing is
  installed), `deploy/smoke.sh` (starts the compose from scratch; with ports 80 and 443 taken, set
  `SMOKE_HTTP_PORT` and `SMOKE_HTTPS_PORT`), `deploy/install_e2e.sh` (the unattended installation on a clean
  server, a privileged container with its own Docker) and `deploy/recovery_e2e.sh` (on another one: backup, update,
  rollback, destroy and restore, with data, and the nightly backups). CI runs them all. The systemd timer is tested
  only in GitHub Actions: a container with systemd is not isolated from the computer it runs on, so anywhere else
  `recovery_e2e.sh` runs the backup itself and says that the timer was not tested.

### Back up

```bash
sudo tejente backup                 # into /opt/tejente/backups
sudo tejente backup /mnt/backups    # or wherever you want
```

It writes one file, `tejente-backup-<date in UTC>.tar` (with `-2`, `-3`… before `.tar` when there is already one of
that second), readable only by root, with the database, the stored files, `.env` and the version they were made with. **The application is stopped while it is copied** and started again at
the end, also when the backup fails: the database and the files would not match otherwise.

- **The file contains the keys** (`TEJENTE_VAULT_KEY`, the database password, the API keys): whoever has it can read
  everything stored. Treat it as you would the server.
- **A copy on the same server dies with it.** Copy each backup to another machine, for example
  `scp root@your-server:/opt/tejente/backups/tejente-backup-….tar .`, or schedule
  [nightly backups](#nightly-backups-in-another-place), which send them encrypted. This command alone schedules,
  rotates and sends nothing.
- It needs free room for about twice the size of the database and the files. Without it the command fails and leaves
  no file.
- Caddy's certificates are not in it: they are asked for again.
- **With `TEJENTE_VAULT_BACKEND=s3` the bucket is not in it.** The files are in the bucket and their keys in the
  database: back up the bucket too. A document retired after the backup may be gone from the bucket by the time you
  restore.

### Nightly backups in another place

Every night the server makes a backup, encrypts it and sends it to one or more S3-compatible stores. It can write
those files and cannot open them.

1. **On your computer, not on the server,** make a key pair with [age](https://github.com/FiloSottile/age):
   `age-keygen -o tejente-backups.key`. It prints the public key, one line that starts with `age1`: with age 1.3 or
   later it is a post-quantum one of about 2000 characters (copy it whole; `-pq=false` makes a short one). Whoever
   decrypts needs that version of age or a later one. Keep the file and a copy of it in a safe place: **without it
   no backup of the store can be opened**, and nobody can make another.
2. **In the store,** create a bucket, of another provider than the server if you can, and a credential for the
   server. Give it one that can only write, or turn on versions in the bucket: with a credential that can delete,
   whoever enters the server can delete the copies. Set how long copies are kept as a **lifecycle rule of the
   bucket**: Tejente removes nothing from a store.
3. **On the server:**

```bash
sudo apt-get install unzip          # to unpack rclone, if it is not there
sudo tejente backup-schedule set    # asks the hour, the public key, the destinations and an address to notify
sudo tejente backup-run             # one now, to see that it works
sudo tejente status                 # when they run and how the last one ended
```

It downloads `rclone` and `age` at a fixed version into `/opt/tejente/bin`, checks them against checksums written
in `tejente`, and writes the settings in `/opt/tejente/backup.conf` (readable only by root; the application never
sees it) and a systemd timer. A server without systemd is refused: schedule `tejente backup` yourself there.

- **The application stops for a moment each night** while the database and the files are copied, and runs again
  before the file is encrypted and sent. The default is 03 UTC and some random minutes. To change it:
  `sudo tejente backup-schedule set --at 01:30` (UTC).
- Each file is `<prefix>/tejente-backup-<date in UTC>.tar.age`. The server keeps the last 3, not encrypted, in
  `/opt/tejente/backups/nightly`, and removes nothing outside that folder.
- **Without a terminal,** give the settings on standard input with `backup-schedule set --stdin`, one `NAME=value`
  per line; put a value with `$` or ` #` in single quotes. Keep the file readable only by you and remove it after:

```bash
BACKUP_AT=03:00
BACKUP_AGE_RECIPIENT=age1…
BACKUP_NOTIFY_URL=https://…           # optional
BACKUP_1_ENDPOINT=https://…           # empty for Amazon S3
BACKUP_1_REGION=
BACKUP_1_BUCKET=my-bucket
BACKUP_1_PREFIX=tejente               # optional
BACKUP_1_ACCESS_KEY_ID=…
BACKUP_1_SECRET_ACCESS_KEY=…
# BACKUP_2_… a second destination, up to 9
```

- **The notice:** after a good run the address is requested, and after a failed one the same address with `/fail`,
  which is what services that watch scheduled jobs take. Without one, look at `tejente status` or
  `journalctl -u tejente-backup`. An address that stops being requested means that the server did not run it.
- A run after which the application does not start again is a failed one, even if the file was sent.
- **While a restore has not ended** (it failed or was killed half way), there is no nightly backup, `update` refuses
  and `backup` warns, because the data may be incomplete. Run the same restore again. Only if you know the data is
  good, remove `/opt/tejente/restore.unfinished`.
- A run cut short by a power cut or `kill -9` sends no notice and may leave the application stopped. The next night
  starts it again, unless you stopped it with `sudo tejente stop`.
- A file in `backups/nightly` dated in the future, from a wrong clock, keeps one of the 3 places: remove it by hand.
- With a credential that cannot read, the run cannot ask the store what it received, and says `ok-unchecked`.
- A backup under way when an update starts makes the update say that another `tejente` is running: run it again. A
  run that finds an update or a restore under way waits up to an hour for it.
- **It has been tried with SeaweedFS.** Nobody has checked it with another store: run `backup-run` and restore one
  file before you rely on it. `tejente backup-schedule off` removes the timer and the settings, not the files.

To recover, download the file from the store, on your computer run
`age -d -i tejente-backups.key -o tejente-backup.tar tejente-backup-….tar.age`, and [restore](#restore) that file.
It holds the keys: remove it when you are done.

### Restore

On a clean server, [install](#install-on-a-server) the version of the backup or a later one (any answers will do:
the backup brings its `.env`), copy the file to it and run:

```bash
sudo tejente restore tejente-backup-….tar
```

The file is checked whole before anything is touched. Then it says that the database, the stored files and `.env`
of this installation will be replaced, and asks you to type `yes`. Without a terminal it refuses; `--yes` answers for
you (`sudo tejente restore --yes <file>`), so use it only when you are sure of the server you are on.

- The restored `.env` is that of the backup, with its domain, secrets and database password. If this server has
  another domain: `sudo tejente config set TEJENTE_PUBLIC_URL https://new.example.com` and `sudo tejente restart`.
  The one the installation had is kept in `/opt/tejente/.env.before-restore`.
- It refuses to run a version older than the one of the backup, which could not read its database.
- If it stops half way, it says what was replaced. The application stays stopped: correct what failed and run the
  same command again, which starts over from the file. If only the services fail to start, the data is already
  restored: see `tejente logs` and run `sudo tejente start`.
- An earlier `.env.before-restore` is never overwritten: the next copy is `.env.before-restore.2`.
- With S3, restoring points to the same bucket as the old installation. Do not run both at once: each removes from
  the bucket what it has retired.

### Update and roll back

```bash
sudo tejente update            # the latest release
sudo tejente update v1.4.0     # or a given one
```

It downloads the release and verifies its checksums, fetches the new image, **makes a backup** and only then puts
the new files and command in place and starts them (the start migrates the database). If anything before the new
version starts fails or is interrupted, the backup included, the previous version keeps running with its files. It
refuses an older version, and a version that is not a release (`latest`, a local build). A `TEJENTE_TAG` set in
`.env` is moved to the new version. `--from <directory>` takes the files of a release from disk.

**Update one release at a time to be able to roll back.** When the new version is not the next patch, minor or
major of yours (from `v1.2.3`: `v1.2.4`, `v1.3.0` or `v2.0.0`), `update` warns that it skips releases, and going
back needs a restore. It only looks at the numbers: from `v1.0.0` to `v1.1.0` it cannot know that `v1.0.1` was also
published.

```bash
sudo tejente rollback          # the version before the last update
```

It puts back the previous files and version and **keeps the data**, what was written since the update included: the
database only grows within a release, so the previous version still runs on it. It goes back one update, once, also
when the new version never started. If you update again before a new version gets healthy, it still goes back to the
last one that worked. It changes nothing, and tells you how to restore, when the update skipped releases or the
version was changed since.

To go back then, or further, restore a backup on a clean server. Copy to it the backup (`update` writes one in
`/opt/tejente/backups` before each update) and `/usr/local/bin/tejente`, install the old version there and restore
with the copied command, which the old release may not have:

```bash
curl -fsSL https://github.com/tejente/tejente/releases/download/vX.Y.Z/install.sh | sudo sh -s -- --version vX.Y.Z
sudo sh ./tejente restore tejente-backup-….tar
```

What was written after that backup is lost. If `update` says the new version did not get healthy, first see
`sudo tejente logs`: a cause such as a port in use or the network can be corrected and followed by
`sudo tejente start`, with nothing lost.

**With only one server,** it has to be made clean before installing the old version, which deletes its database,
stored files and certificates. First copy the backup, `/opt/tejente/.env` and `/usr/local/bin/tejente` to another
machine and check that they arrived. Then delete the volumes, as in
[Data, updates and the compose by hand](#data-updates-and-the-compose-by-hand), and set the `.env` aside, since the
installer leaves an installation that has one as it is:

```bash
cd /opt/tejente
sudo docker compose down -v
sudo mv .env .env.old
```

Then install the old version and restore as above.

An installation made before these commands existed gets them from the new command itself: download `tejente` and
`SHA256SUMS` of the release, check them (`sha256sum --check --ignore-missing SHA256SUMS`) and run
`sudo sh tejente update`.

## Deploy on Coolify

The image is built from the `Dockerfile` of this directory; `bin/start` migrates and then serves.

- **Application**: build pack `dockerfile`, base directory `/tejente`, port 4000, **one replica**
  (PubSub and the periodic jobs are local to the node). Health check `GET /health-check`.
- **Database**: Coolify PostgreSQL with image `pgvector/pgvector:pg17`, no public port. Its user creates the
  `vector` and `unaccent` extensions and the `tejente_app` role on the first migration.
- **Storage**: a persistent volume on `/data/vault` (the encrypted originals).
- **Variables**: `scripts/coolify_env.sh <app-uuid> <db-uuid>` copies `.env`, with the database URL of Coolify,
  `TEJENTE_VAULT_DIR=/data/vault` and `TEJENTE_PUBLIC_URL` (set `PUBLIC_URL=…`). `TEJENTE_EMBEDDING_DIMENSIONS`
  is fixed by the first migration. After the first start, remove both `TEJENTE_ADMIN_EMAIL` and
  `TEJENTE_ADMIN_PASSWORD`, or neither.
- **Behind Cloudflare**: SSL mode *Full*. With *Flexible* the HTTPS redirect loops.

### Build metadata

`BUILD_NUMBER` and `GIT_COMMIT` are optional Docker build args. When given, the account panel (`/settings`) and the
MCP `whoami` response show them next to the version.

### Backups

An installation with `install.sh` has [`tejente backup`](#back-up). Elsewhere, do it by hand.

With `TEJENTE_VAULT_BACKEND=s3` the originals are in the bucket and their keys in the database: back up both
(the bucket by the means of its provider or yours) together with `TEJENTE_VAULT_KEY`. A server with its files
on disk moves to S3 with two commands of the release: [`docs/FILE_UPLOADS.md`](docs/FILE_UPLOADS.md),
"Moving a disk vault to S3".

Back up the database and the `vault` volume, and keep `TEJENTE_VAULT_KEY` outside the server: without it the
originals cannot be read. Before restoring into a new server, create the role (roles are not in `pg_dump`):
`CREATE ROLE tejente_app NOLOGIN NOSUPERUSER NOBYPASSRLS; GRANT tejente_app TO CURRENT_USER;`

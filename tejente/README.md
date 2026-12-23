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
   to be e-mailed, `RESEND_API_KEY`, `TEJENTE_MAIL_FROM` and `TEJENTE_PUBLIC_URL`. Then load it in the shell you will use:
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
5. **The first network, from the web**: signing in with that account opens `/setup`, which checks the installation,
   creates the network and names its administrator, who then invites people and connects an agent. More networks are
   created in `/admin/networks`: under "Add a member" add the first administrator (their everyday e-mail, a name in the
   network, roles) with "Administers the network" ticked, not the account of step 4. There is no open registration: an
   e-mail without an account gets an invitation. Later the network's admin invites people from "Administrar" →
   "Miembros".
   From then on `/networks` lists it and its admin manages areas and members from the "Administrar" menu.
   Each member creates their API keys inside the network (network menu → "Claves de API"); a key only
   works in that network. Keys created before network scoping have no network: revoke and recreate them.

## Languages

The UI is translated with Gettext (English in the code, `es` complete). Adding a language is a folder of
`apps/tejente_web/priv/gettext/` plus its code in `config :tejente_web, :locales`, with no
change in `lib/`. See [`docs/I18N.md`](docs/I18N.md): add a language in three steps, contribute a translation and
what to do when `mix gettext.check` fails.

## Install on a server

On a clean Linux server (amd64 or arm64, 2 GB of memory, 10 GB of free disk, ports 80 and 443 free and open), with
a domain whose DNS points to it and an [OpenRouter](https://openrouter.ai/keys) API key:

```bash
curl -fsSL https://github.com/tejente/tejente/releases/latest/download/install.sh | sudo sh
```

> [!NOTE]
> This line works once the repository and the image are public. Until then, use the manual way with the files of a
> release downloaded while signed in, and sign Docker in to the registry (`sudo docker login ghcr.io`).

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
- **Resend** (optional): a key and a sender of a domain verified there, to e-mail invitations. With mail, the
  installer also sets `TEJENTE_OAUTH_NETWORKS=*`, which lets Claude and ChatGPT connect to every network (they need
  a PIN sent by e-mail). Setting both later with `tejente config set` does the same, unless you have set
  `TEJENTE_OAUTH_NETWORKS` yourself: its line in `.env`, even empty, is kept.

It generates the database password and the secrets, writes `/opt/tejente/.env` (readable only by root), starts
everything, waits until it is healthy and prints the address. **Copy `TEJENTE_VAULT_KEY` out of the server**
(`sudo grep '^TEJENTE_VAULT_KEY=' /opt/tejente/.env`): without it the stored documents cannot be read.

Sign in at `https://your-domain/log-in` with the administrator account, create the first network in
`/admin/networks` and, under "Add a member", invite its first administrator with **their everyday e-mail** and
"Administers the network" ticked.

Running the installer or `tejente install` again never overwrites `.env`, and asks for no memory, disk or ports
of a server that is already installed. The installer does not update an installation.

### The manual way: download, read, run

Take every file from the same release (replace `vX.Y.Z`), check them, read the scripts and run the installer on the
files you have:

```bash
mkdir tejente-install && cd tejente-install
for file in install.sh tejente docker-compose.yml Caddyfile env.example SHA256SUMS; do
  curl -fsSLO "https://github.com/tejente/tejente/releases/download/vX.Y.Z/$file"
done
sha256sum --check SHA256SUMS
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

`config set` refuses to change `TEJENTE_VAULT_KEY`, `TEJENTE_EMBEDDING_MODEL`, `TEJENTE_EMBEDDING_DIMENSIONS`,
`SECRET_KEY_BASE`, `EVENT_SECRET_KEY` and `POSTGRES_PASSWORD`: the stored data depends on the values of the first
start. It also refuses `COMPOSE_*` variables, which would point Compose at other volumes. To turn mail off, clear
both `RESEND_API_KEY` and `TEJENTE_MAIL_FROM`.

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
`RESEND_API_KEY`, `TEJENTE_MAIL_FROM`, `TEJENTE_OAUTH_NETWORKS`, `TEJENTE_EMBEDDING_MODEL`,
`TEJENTE_EMBEDDING_DIMENSIONS`, `TEJENTE_IMAGE` and `TEJENTE_TAG` (optional). Export them in a root shell, without
writing secrets on a command line, and run `sh install.sh --unattended`.

### Data, updates and the compose by hand

- **Data:** the volumes `pgdata` (database), `vault` (encrypted originals) and `caddy_data` (certificates) of the
  project `tejente-prod`. `docker compose down` keeps them; `docker compose down -v` deletes them. See
  [Backups](#backups).
- **Update and roll back:** back up, then `sudo tejente config set TEJENTE_TAG vX.Y.Z` and `sudo tejente restart`.
  The start migrates.
- **Without the installer:** `deploy/` has `docker-compose.yml` (application, PostgreSQL with pgvector and Caddy),
  `Caddyfile` and `.env.example`. Copy `.env.example` to `.env`, `chmod 600 .env`, fill it in (the file says how to
  generate each value) and run `docker compose up -d --wait`. In a checkout set `TEJENTE_TAG`, or build the image:
  `docker build -t tejente:local ..`, with `TEJENTE_IMAGE=tejente` and `TEJENTE_TAG=local`.
- **Tests of these files:** `deploy/tejente_test.sh` and `deploy/install_test.sh` (with stand-ins, nothing is
  installed), `deploy/smoke.sh` (starts the compose from scratch; with ports 80 and 443 taken, set
  `SMOKE_HTTP_PORT` and `SMOKE_HTTPS_PORT`) and `deploy/install_e2e.sh` (the unattended installation on a clean
  server, a privileged container with its own Docker). CI runs them all.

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

With `TEJENTE_VAULT_BACKEND=s3` the originals are in the bucket and their keys in the database: back up both
(the bucket by the means of its provider or yours) together with `TEJENTE_VAULT_KEY`. A server with its files
on disk moves to S3 with two commands of the release: [`docs/FILE_UPLOADS.md`](docs/FILE_UPLOADS.md),
"Moving a disk vault to S3".

Back up the database and the `vault` volume, and keep `TEJENTE_VAULT_KEY` outside the server: without it the
originals cannot be read. Before restoring into a new server, create the role (roles are not in `pg_dump`):
`CREATE ROLE tejente_app NOLOGIN NOSUPERUSER NOBYPASSRLS; GRANT tejente_app TO CURRENT_USER;`

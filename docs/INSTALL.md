# Install Tejente on your server

There are several ways to run Tejente on a VPS. They all run the same thing: one container of the application and one
PostgreSQL 17 with pgvector. What changes is who looks after HTTPS, updates and backups. Choose one here, then
follow only its section.

> [!IMPORTANT]
> **Availability.** The repository and the image are still private, and `v0.5.0`, the latest release when this was
> written, does not carry the install files. Until a release with them is published, ways 1 and 2 only work
> [from the source code](#before-the-first-release-with-install-files). While the image is private, the server also
> has to [sign in to the registry](#sign-in-to-the-registry).

Only want to try it on your computer? Go to the [quick start](#quick-start-on-your-computer).

## Which one is for you

| | Choose it if | HTTPS | Updates | Backups |
|---|---|---|---|---|
| [1. Install script](#1-install-script) | The server is **only for Tejente**. The default choice | Automatic (Caddy) | `tejente update`, `tejente rollback` | `tejente backup`: everything in one file, when you run it |
| [2. Docker Compose](#2-docker-compose) | You want to see and control each file, or your Linux is not one the script knows | Automatic (Caddy) | Change the tag by hand | By hand |
| [3. Compose behind your proxy](#3-docker-compose-behind-your-own-proxy) | The server **already runs nginx, Caddy or Traefik** on ports 80 and 443 | Your proxy | Change the tag by hand | By hand |
| [4. Coolify](#4-coolify) | You already use Coolify, or want **several applications** managed from a web panel | Automatic (panel) | Change the tag in the panel | Scheduled in the panel, database and files apart |
| [5. Easypanel](#5-easypanel) | The same, and Easypanel is your panel | Automatic (panel) | Change the tag in the panel | In the panel; scheduled database backups need a paid license |

In short:

1. Is something already using ports 80 and 443? If it is a panel, use **4** or **5**; if it is your own proxy, **3**.
2. Is the server empty and only for Tejente? Use **1**.
3. Do you want to do by hand what the script does? Use **2**.

Do not install a panel only for Tejente: it takes memory and is one more thing to update. And do not run the install
script on a server with a panel: it stops, because the panel holds ports 80 and 443.

Another platform that runs Compose files (Dokploy, Portainer...) can use the file of way 3, without its `ports`. We have not
tried them.

## What you need in every case

- **A Linux server**, amd64 or arm64, with 2 GB of memory and 10 GB of free disk for Tejente. With a panel, add what
  the panel uses: 4 GB in total is a sensible start.
- **A domain** whose DNS already points to the server, for example `tejente.example.com`.
- **Ports 80 and 443** open in the firewall of the server and in that of your provider.
- **An [OpenRouter](https://openrouter.ai/keys) API key.**
- **An e-mail for the administrator of the instance**, which is *not* the one you use every day: that account creates
  networks and never enters them.
- Optional: **Resend or an SMTP server**, to send invitations and to connect Claude and ChatGPT
  ([Mail](../tejente/README.md#mail)).

### The variables

The install script asks for these or generates them. In every other way you set them yourself:

| Variable | Value | Can it change later? |
|---|---|---|
| `TEJENTE_PUBLIC_URL` | `https://tejente.example.com`, with no path and no final slash | Yes |
| `POSTGRES_PASSWORD` | `openssl rand -hex 32` (only ways 2 and 3) | **No** |
| `DATABASE_URL` | `ecto://USER:PASSWORD@HOST:5432/DATABASE` (only the panels; the compose files build it) | Only with the database |
| `SECRET_KEY_BASE` | `openssl rand -hex 48` | **No** |
| `TEJENTE_VAULT_KEY` | `openssl rand -base64 32` | **No** |
| `OPENROUTER_API_KEY` | Yours | Yes |
| `TEJENTE_ADMIN_EMAIL`, `TEJENTE_ADMIN_PASSWORD` | The first administrator; the password has 12 to 72 characters | They only create the account. Afterwards remove both or neither |
| `TEJENTE_MAIL_FROM` and `RESEND_API_KEY`, or the `TEJENTE_SMTP_*` | Optional: [mail](ENVIRONMENT.md#mail) | Yes |
| `TEJENTE_OAUTH_NETWORKS` | Optional: `*` lets Claude and ChatGPT connect to every network. It needs mail, and mail alone is not enough | Yes |

> [!CAUTION]
> Keep a copy of `TEJENTE_VAULT_KEY` and `SECRET_KEY_BASE` **outside the server**. Without the first, the stored
> documents cannot be read again, even with a backup.

If you want another embedding model, choose it **before the first start**: its size is fixed when the database is
created. Do not add `TEJENTE_LLM_MODEL` or `TEJENTE_JUDGE_MODEL` with an empty value: empty turns that model off.

**All the variables**, with their defaults and what each one does, are in [Environment variables](ENVIRONMENT.md).

### Sign in to the registry

Only while the image is private. Create a GitHub token (classic) with the `read:packages` scope, from an account with
access to the package, and on the server:

```bash
sudo docker login ghcr.io
```

The user is your GitHub user and the password is the token. If Docker is not installed yet, install it first.

## Quick start on your computer

To try Tejente on your own machine with Docker Compose, with no domain, proxy nor HTTPS. You only need Docker with
Compose and an [OpenRouter](https://openrouter.ai/keys) API key. Claude and ChatGPT on the web cannot connect to it:
they need a public address and mail. On Linux, put `sudo` before `docker` if it asks for permission.

1. In a new folder, save this as `docker-compose.yml`:

   ```yaml
   name: tejente-quickstart

   services:
     tejente:
       image: ghcr.io/tejente/tejente:${TEJENTE_TAG:?set it in .env}
       environment:
         TEJENTE_PUBLIC_URL: http://localhost:4000
         DATABASE_URL: ecto://postgres:${POSTGRES_PASSWORD:?set it in .env}@tejente-db:5432/tejente
         SECRET_KEY_BASE: ${SECRET_KEY_BASE:?set it in .env}
         TEJENTE_VAULT_KEY: ${TEJENTE_VAULT_KEY:?set it in .env}
         OPENROUTER_API_KEY: ${OPENROUTER_API_KEY:?set it in .env}
         TEJENTE_ADMIN_EMAIL: ${TEJENTE_ADMIN_EMAIL:?set it in .env}
         TEJENTE_ADMIN_PASSWORD: ${TEJENTE_ADMIN_PASSWORD:?set it in .env}
       # only this machine can open it
       ports:
         - "127.0.0.1:4000:4000"
       volumes:
         - vault:/data/vault
       depends_on:
         tejente-db:
           condition: service_healthy
       healthcheck:
         test: ["CMD", "curl", "-fsS", "-o", "/dev/null", "http://localhost:4000/health-check"]
         interval: 5s
         retries: 6
         start_period: 120s

     tejente-db:
       image: pgvector/pgvector:pg17
       environment:
         POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:?set it in .env}
         POSTGRES_DB: tejente
       volumes:
         - pgdata:/var/lib/postgresql/data
       healthcheck:
         test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U postgres -d tejente"]
         interval: 2s
         retries: 30

   volumes:
     pgdata:
     vault:
   ```

2. In the same folder, create `.env` with the secrets already generated. If there is one, it is left as it is:

   ```bash
   test -e .env || cat > .env <<EOF
   TEJENTE_TAG=vX.Y.Z
   OPENROUTER_API_KEY=
   TEJENTE_ADMIN_EMAIL=admin@example.com
   TEJENTE_ADMIN_PASSWORD=$(openssl rand -hex 12)
   POSTGRES_PASSWORD=$(openssl rand -hex 32)
   SECRET_KEY_BASE=$(openssl rand -hex 48)
   TEJENTE_VAULT_KEY=$(openssl rand -base64 32)
   EOF
   chmod 600 .env
   ```

   Open it and fill in the first three: the release, your key and an e-mail for the administrator, which is not the
   one you will use inside your network.

   **While there is no release with these changes**, build the image from the source code (it takes a few minutes and
   needs access to the repository) and put `TEJENTE_TAG=local`:

   ```bash
   git clone --branch dev https://github.com/tejente/tejente.git source
   docker build -t ghcr.io/tejente/tejente:local source/tejente
   ```

3. Start it and wait until it is ready:

   ```bash
   docker compose up -d --wait
   ```

4. Open <http://localhost:4000/log-in> and sign in with the e-mail and the password of the administrator, which are in
   `.env`. The onboarding does the rest.

| To | Run, in that folder |
|---|---|
| See what fails | `docker compose logs tejente` |
| Stop it, keeping the data | `docker compose down` |
| Apply a change in `.env` | `docker compose up -d --wait` |
| **Delete it with all its data** | `docker compose down -v` |

If port 4000 is taken, change the first `4000` of `ports` and the one of `TEJENTE_PUBLIC_URL` to the same number.

**To move it to a server**, [back up](#backups-by-hand) and [restore](#restore-by-hand) with the file of
[way 3](#3-docker-compose-behind-your-own-proxy), whose services have the same names. Keep the `.env` and add
`TEJENTE_PUBLIC_URL` with the new address.

## 1. Install script

On a clean server:

```bash
curl -fsSL https://github.com/tejente/tejente/releases/latest/download/install.sh | sudo sh
```

It checks the machine, installs Docker if it is missing (Debian, Ubuntu, Fedora, CentOS and RHEL), verifies the files
of the release, asks for the domain, the administrator, the OpenRouter key and the mail, generates the secrets,
and starts everything. It asks before each change. To read it before running it, follow
[the manual way](../tejente/README.md#the-manual-way-download-read-run); to install without questions,
[Unattended](../tejente/README.md#unattended).

Everything is in `/opt/tejente`. From then on:

| To | Run |
|---|---|
| See how it is | `sudo tejente status`, `sudo tejente logs` |
| Change a variable | `sudo tejente config set NAME`, then `sudo tejente restart` |
| Back up | `sudo tejente backup` |
| Update, after an automatic backup | `sudo tejente update` |
| Undo the last update | `sudo tejente rollback` |

Next: [After installing](#after-installing). Details:
[Install on a server](../tejente/README.md#install-on-a-server).

## 2. Docker Compose

The same three services as the script (application, PostgreSQL and Caddy), without the `tejente` command. You need
[Docker Engine 25 and Compose 2.24.0](https://docs.docker.com/engine/install/) or later, and ports 80 and 443 free.

1. Download the files of one release (replace `vX.Y.Z`) and check them:

   ```bash
   mkdir tejente && cd tejente
   for file in docker-compose.yml Caddyfile env.example SHA256SUMS; do
     curl -fsSLO "https://github.com/tejente/tejente/releases/download/vX.Y.Z/$file"
   done
   sha256sum --check --ignore-missing SHA256SUMS
   ```

2. Create the configuration and fill in its REQUIRED values and the administrator. Each one says how to generate it:

   ```bash
   cp env.example .env && chmod 600 .env
   nano .env
   ```

   `TEJENTE_TAG` may stay empty: the file of a release already names its version.

3. Start, and wait until everything is healthy:

   ```bash
   sudo docker compose up -d --wait
   ```

If it does not start, `sudo docker compose logs app` names the variable that is missing or wrong.

**Change a variable:** edit `.env` and run the same `up` command. `docker compose restart` does not read `.env` again.

**Update:** [back up](#backups-by-hand), download the `docker-compose.yml` and `Caddyfile` of the new release, and
run the same `up` command. If you set `TEJENTE_TAG`, change it too: it wins over the version of the file.

> [!WARNING]
> `docker compose down` keeps the data. `docker compose down -v` **deletes it**.

## 3. Docker Compose behind your own proxy

Without Caddy: the application listens only on `127.0.0.1:4000`, and your proxy gives it HTTPS.

1. In a new folder, save this as `docker-compose.yml`:

   ```yaml
   name: tejente-server

   services:
     tejente:
       image: ghcr.io/tejente/tejente:${TEJENTE_TAG:?set it, such as v1.2.3}
       restart: unless-stopped
       # a mail being sent when it stops still goes out
       stop_grace_period: 45s
       environment:
         TEJENTE_PUBLIC_URL: ${TEJENTE_PUBLIC_URL:?set it}
         DATABASE_URL: ecto://postgres:${POSTGRES_PASSWORD:?set it}@tejente-db:5432/tejente
         SECRET_KEY_BASE: ${SECRET_KEY_BASE:?set it}
         TEJENTE_VAULT_KEY: ${TEJENTE_VAULT_KEY:?set it}
         OPENROUTER_API_KEY: ${OPENROUTER_API_KEY:?set it}
         TEJENTE_ADMIN_EMAIL: ${TEJENTE_ADMIN_EMAIL:-}
         TEJENTE_ADMIN_PASSWORD: ${TEJENTE_ADMIN_PASSWORD:-}
         # mail: Resend or SMTP, not both
         TEJENTE_MAIL_FROM: ${TEJENTE_MAIL_FROM:-}
         RESEND_API_KEY: ${RESEND_API_KEY:-}
         TEJENTE_SMTP_HOST: ${TEJENTE_SMTP_HOST:-}
         TEJENTE_SMTP_PORT: ${TEJENTE_SMTP_PORT:-}
         TEJENTE_SMTP_USERNAME: ${TEJENTE_SMTP_USERNAME:-}
         TEJENTE_SMTP_PASSWORD: ${TEJENTE_SMTP_PASSWORD:-}
         # `*` lets Claude and ChatGPT connect to every network; it needs mail
         TEJENTE_OAUTH_NETWORKS: ${TEJENTE_OAUTH_NETWORKS:-}
       # with a panel, remove `ports`: the domain is set in the panel
       ports:
         - "127.0.0.1:4000:4000"
       volumes:
         - vault:/data/vault
       depends_on:
         tejente-db:
           condition: service_healthy
       healthcheck:
         test: ["CMD", "curl", "-fsS", "-o", "/dev/null", "http://localhost:4000/health-check"]
         interval: 10s
         timeout: 5s
         retries: 6
         # the start migrates the database before serving
         start_period: 120s

     tejente-db:
       image: pgvector/pgvector:pg17
       restart: unless-stopped
       environment:
         POSTGRES_USER: postgres
         POSTGRES_PASSWORD: ${POSTGRES_PASSWORD:?set it}
         POSTGRES_DB: tejente
       volumes:
         - pgdata:/var/lib/postgresql/data
       healthcheck:
         test: ["CMD-SHELL", "pg_isready -h 127.0.0.1 -U postgres -d tejente"]
         interval: 5s
         timeout: 5s
         retries: 20
         start_period: 30s

   volumes:
     pgdata:
     vault:
   ```

2. Next to it, create `.env` with `TEJENTE_TAG` (the release, such as `v1.2.3`) and
   [the variables](#the-variables), except `DATABASE_URL`. Put a value with `$` or ` #` in single quotes. Then:

   ```bash
   chmod 600 .env
   sudo docker compose up -d --wait
   ```

   A variable that is not in the file above does not reach the application: to use [another one](ENVIRONMENT.md), add
   its line under `environment:`. After changing `.env` or the file, run the same `up` command: `docker compose restart`
   does not read them again.

   If you installed with an earlier version of this guide, keep `name: tejente` in your file: with another name Compose
   starts with an empty database.

3. Point your proxy to it. With **Caddy**, this is enough:

   ```
   tejente.example.com {
   	reverse_proxy 127.0.0.1:4000
   }
   ```

   With **nginx**, inside the `server` block that has your certificate:

   ```nginx
   client_max_body_size 100m;

   location / {
     proxy_pass http://127.0.0.1:4000;
     proxy_http_version 1.1;
     proxy_set_header Host $host;
     proxy_set_header Upgrade $http_upgrade;
     proxy_set_header Connection "upgrade";
     proxy_set_header X-Forwarded-Proto $scheme;
     proxy_set_header X-Forwarded-For $remote_addr;
     proxy_read_timeout 300s;
     proxy_buffering off;
   }
   ```

Whatever the proxy, three things matter:

- **`X-Forwarded-Proto: https`.** Without it, Tejente redirects to HTTPS forever.
- **WebSockets.** Without them the pages load and then do not respond.
- **`X-Forwarded-For` replaced, not appended.** Tejente limits attempts by the first address in it; if the proxy keeps
  what the visitor sends, that limit can be dodged.

**Update:** [back up](#backups-by-hand), change `TEJENTE_TAG` and run the `up` command again.

## 4. Coolify

[Coolify](https://coolify.io) is a free, open source panel that you install on your server. If you do not have it yet, follow
[its guide](https://coolify.io/docs/get-started/installation) and **create the administrator account at once**:
until you do, whoever opens the panel first can take the server.

We recommend the database and the application as two resources of the same project, so that Coolify can back up the
database.

1. **Private image only:** in **Registries**, sign in to `ghcr.io` with your GitHub user and the
   [token](#sign-in-to-the-registry).
2. **Database.** Create a PostgreSQL and, **before starting it**, set its image to `pgvector/pgvector:pg17`: the default one lacks pgvector. Do not make it
   public. Start it and copy its internal URL.
3. **Application.** **+ New > Docker Image**, with the image `ghcr.io/tejente/tejente` and the tag of the release,
   `vX.Y.Z`. In **Ports Exposes** put `4000` and add your domain with `https://`.
4. **Storage.** In **Persistent Storage**, add a **Volume Mount** on `/data/vault`. **Without it, the stored
   documents are lost at the next deployment.** (With a directory of the server instead, give it to the user of the
   container: `chown 10001:10001`.)
5. **Variables.** Add [those of the table](#the-variables). `DATABASE_URL` is the internal URL of step 2. If a value
   has a `$`, mark it as literal.
6. **Health check.** HTTP, `GET`, port `4000`, path `/health-check`, with a start period of 120 seconds.
7. **Stopping.** In **Advanced > Operations**, set **Stop Grace Period** to `45`: the default, 30, may cut a mail being sent.
8. Leave **one replica** and deploy.

**Backups:** schedule those of the database in its **Backups**, and those of the `/data/vault` volume in the storage
of the application. You need both, and a destination outside the server.

**Update:** back up, change the tag in the application and deploy.

**Everything in one Compose:** you can also use **+ New > Docker Compose Empty** with the file of
[way 3](#3-docker-compose-behind-your-own-proxy), without `ports`, and the domain
`https://tejente.example.com:4000` on the service `tejente` (that port is only the internal one: people still
use 443). It is quicker, but Coolify's documentation does not say that it backs up the database of a Compose.

**Behind Cloudflare**, use the SSL mode *Full*: with *Flexible* the redirect to HTTPS never ends.

To build from the source code or to send the variables with a script, see
[Deploy on Coolify](../tejente/README.md#deploy-on-coolify).

## 5. Easypanel

[Easypanel](https://easypanel.io) is a panel with a free plan (up to 3 projects) and paid ones. If you do not have it
yet, follow [its guide](https://easypanel.io/docs) and create the administrator account at once.

1. **Database.** In a project, create a **Postgres** service with the database name `tejente` and the Docker image
   `pgvector/pgvector:pg17`: the default one lacks pgvector. Do not expose it. In **Credentials**, copy the internal
   connection URL.
2. **Application.** Create an **App** service with the source **Docker Image**: `ghcr.io/tejente/tejente:vX.Y.Z`. While
   the image is private, add your GitHub user and the [token](#sign-in-to-the-registry).
3. **Environment.** Add [the variables of the table](#the-variables). `DATABASE_URL` is the URL of step 1 **without
   `?sslmode=disable`** at the end: Tejente does not use that parameter.
4. **Storage.** Add a **Volume** mounted on `/data/vault`. **Without it, the stored documents are lost at the next
   deployment.**
5. **Domain.** Add yours with HTTPS, protocol `HTTP` and target port `4000`.
6. Leave **one replica** and deploy.

**Backups:** Easypanel backs up the database (scheduled, with a paid license) and the volume of the application, each
on its own. You need both, and a destination outside the server. It has no button to restore a volume: that is done by hand.

**Update:** back up, change the tag of the image and deploy.

**Everything in one Compose:** you can also create a **Compose** service with the file of
[way 3](#3-docker-compose-behind-your-own-proxy), without `ports` nor `name`, the variables in its environment with
**Create .env file** on, and a domain to the service `tejente`, port `4000`.

## After installing

1. Open `https://your-domain/health-check`: it must answer without an error.
2. Sign in at `https://your-domain/log-in` with the administrator account. The onboarding checks the installation,
   creates the first network and names its administrator, **with their everyday e-mail**. It does not go on until
   OpenRouter accepts your key. The `sudo tejente ...` commands it shows only exist with the install script: in the
   other ways, as it says there, [change the variable](ENVIRONMENT.md#how-to-set-and-change-one) yourself.
3. Copy `TEJENTE_VAULT_KEY` and `SECRET_KEY_BASE` out of the server, if you have not yet.
4. Make a first backup and copy it to another machine.
5. [Connect your agent](guide/17-connect-your-agent.md).

## Backups by hand

For ways 2 and 3; the script has `tejente backup`. A backup is three things: **the database, the stored files and
the `.env`**. The application stops meanwhile, so that the first two match. In the folder of the compose, with the
names of way 3 (in way 2 the services are `app` and `db`):

```bash
umask 077
sudo docker compose stop tejente
sudo docker compose exec -T tejente-db pg_dump -U postgres -d tejente -Fc > database.dump
sudo docker compose cp tejente:/data/vault ./vault-copy
sudo docker compose start tejente
```

Check that no command failed, and take `database.dump`, `vault-copy` and `.env` to another machine. Whoever has them
can read everything: keep them as you would the server. With the files in S3, back up the bucket too.

### Restore by hand

On a **new server, with no data of Tejente**, put in one folder the same `docker-compose.yml` (and `Caddyfile` in way
2), the `.env` of the backup, `database.dump` and `vault-copy`. Run the same version as the backup or a later one. With
the names of way 3 (in way 2, `app` and `db`), one by one, and stop if one fails:

```bash
sudo docker compose up -d --wait tejente-db
sudo docker compose exec -T tejente-db psql -U postgres -d tejente -c "CREATE ROLE tejente_app NOLOGIN NOSUPERUSER NOBYPASSRLS" -c "GRANT tejente_app TO CURRENT_USER"
sudo docker compose exec -T tejente-db pg_restore -U postgres -d tejente --exit-on-error < database.dump
sudo docker compose run --rm --no-deps --user root -v "$PWD/vault-copy:/copy:ro" tejente sh -c "cp -R /copy/. /data/vault/ && chown -R app:app /data/vault"
sudo docker compose up -d --wait
```

The role goes first because the backup does not carry it, and the application last because it would create the tables.
If the domain is another, change `TEJENTE_PUBLIC_URL` in `.env` before the last command.

## Updating, whatever the way

- **Back up first.** The start migrates the database.
- **One release at a time**, so that you can go back: the previous version still runs on the database of the next one.
- **Use a version (`vX.Y.Z`), not `latest`**, so that you know what is running and can go back to it.

## If something fails

| What you see | Usual cause |
|---|---|
| The application restarts again and again | A variable is missing or wrong: its log names it |
| A change in `.env` does nothing | `docker compose restart` does not read it: run `sudo docker compose up -d --wait` |
| The log warns that `TEJENTE_DB_MAX_CONNECTIONS` is not set | Harmless: [what it is](ENVIRONMENT.md#database-connections) |
| Claude or ChatGPT cannot connect | `TEJENTE_OAUTH_NETWORKS` is empty, or there is no mail |
| The log says that the extension `vector` is not available | The database is not `pgvector/pgvector:pg17` |
| The browser says there are too many redirects | The proxy does not send `X-Forwarded-Proto: https`, or Cloudflare is in *Flexible* |
| The pages load but the buttons do nothing | `TEJENTE_PUBLIC_URL` is not the exact address you type, or the proxy blocks WebSockets |
| Bad gateway in a panel | The port of the domain is not `4000`, or the first start is still migrating |
| No certificate | The DNS does not point to the server yet, or port 80 or 443 is closed |
| The image cannot be downloaded (`denied`, `unauthorized`) | It is private: [sign in to the registry](#sign-in-to-the-registry) |

## Before the first release with install files

With access to the repository, you can build the image on the server and use the Compose of way 2. The files are on the
`dev` branch, **not on the one that `git clone` gives you**:

```bash
git clone --branch dev https://github.com/tejente/tejente.git
cd tejente/tejente/deploy
sudo docker build -t tejente:local ..
cp .env.example .env && chmod 600 .env
```

In `.env`, set `TEJENTE_IMAGE=tejente` and `TEJENTE_TAG=local`, fill in the rest as in way 2 and run
`sudo docker compose up -d --wait`. To try it on your own machine without a domain, `TEJENTE_PUBLIC_URL` is
`http://localhost`.

Tejente also runs without Docker, as an Elixir release with your own PostgreSQL. It is meant for development:
[`tejente/README.md`](../tejente/README.md) explains it.

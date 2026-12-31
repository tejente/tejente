---
id: SPRINT-171
title: tejente-fleet creates an instance on a server of your own
slug: fleet-own-server
status: done
priority: 44
created_at: 2026-12-29
depends_on: [SPRINT-169, SPRINT-170]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [fleet, shell, deploy]
---

# SPRINT-171 — tejente-fleet creates an instance on a server of your own

## Objetivo

With the address of a clean server and SSH, one command leaves Tejente working with its nightly backups, whatever the provider.

## Contexto

Read first `docs/fleet-design.md`: the whole design, the folder and the rules that hold in every sprint. Agreed with Ricardo in the chat of 2026-12-29; case `case_b8506647-c7de-431a-b8c2-207286184f04`, planning work `work_7b1c0a14-475c-4b6a-9f79-7cf32f6af628`. Code read at `dev` fb57627, not run.

- `install.sh --unattended --from <directory>` takes its answers from the environment (INS8, INS9) and leaves an existing installation as it is.
- `deploy/e2e_server.sh` gives a clean server in a container with its own Docker: here it needs SSH too.

## Alcance

### Dentro

- `create <name>` in an account of type `server`: asks the address and user of SSH, the domain, the e-mail of the administrator (the one of the account by default, saying that it is not the everyday one) and the OpenRouter key; shows everything and asks before starting.
- The host key is shown and confirmed the first time, and kept in `known_hosts`; a different one later stops everything.
- User `root`, or one with `sudo` that asks no password; otherwise it says what is missing before changing anything.
- Domain: it waits until the server itself resolves it to its address, says which record to create, and lets the user go on when there is a proxy in front.
- The files of the release are copied to the server and installed with `--from`: the version of the fleet is the one it installs. The secrets go in the standard input of SSH.
- A different administrator password for each instance, generated.
- A pair of recovery keys for each instance: the private one encrypted in the folder, the public one on the server.
- What is shown once: address, administrator, password and recovery key, asking to store them outside.
- `backup-schedule` set with the destinations of the account, with `<name>/` as prefix, and the first backup. A warning when destination and server are of the same provider, or when the user does not say which they are.
- The steps of the plan, recorded: run again, it goes on from where it was, and a finished instance changes nothing.
- `ssh <name>`. `list` asks each server for its version, health and last backup, with a time limit; one that does not answer is shown as such and does not stop the rest.

### Fuera

- Creating the server or its firewall. Hardening a server that is not ours: it says which ports have to be open.
- Mail: the guide says how to set it up with `tejente config`.

## Plan de implementación

Tests first in each step.

1. SSH: host key, user, copy and secrets by standard input.
2. `create`, step by step, with stand-ins that fail in each one.
3. Backups and recovery key.
4. `ssh` and `list`.
5. `deploy/fleet/fleet_e2e.sh`: the server in a container, SeaweedFS and a bare Git repository.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (chat): a server of the user's own is in the first version, for any provider; subdomain or domain of the client; an administrator account for each instance, with the same or another e-mail; a failed `create` goes on from its step and removes nothing; one recovery key for each instance; one OpenRouter key for each client.
- Settled while planning, not asked: it always installs the version of the fleet itself, which was tested with it.
- Settled while planning, not asked: the password is generated and not asked: a common one would open every instance.

- Decidido al implementar (2026-12-30), ante dudas, la opción más estrecha:
  - Ficheros de la release: `release/` junto a `tejente-fleet`, o `TEJENTE_FLEET_RELEASE`. Los seis de `release_assets.sh`, comprobados contra `SHA256SUMS` antes de tocar un servidor; un `tejente-fleet` con versión solo instala la suya (SPRINT-174 los empaqueta).
  - La ficha se escribe después de mirar el servidor: una dirección mal escrita, un host key no confirmado o un usuario sin permisos no gastan el nombre. Orden de pasos: `host`, `domain`, `install`, `recovery`, `shown`, `done`. La ficha gana `admin_email`.
  - Contraseña y clave de recuperación: nada se guarda en el equipo. La contraseña se lee del `.env` del servidor y la clave se abre de `recovery.age`; se muestran hasta que el usuario contesta `yes` a que están guardadas, así que un corte antes de contestar las repite. La clave de OpenRouter no se guarda: se vuelve a pedir si el corte fue antes de instalar.
  - Propiedad del servidor: `/etc/tejente-fleet-instance` (identificador de la flota y nombre), escrito antes de instalar. Un nombre nuevo nunca acepta un servidor con Tejente; con la marca propia pero `.env` de otra dirección o administrador, tampoco.
  - SSH: `-F /dev/null`, `StrictHostKeyChecking=yes`, `HostKeyAlias` por instancia, sin contraseña. Valen las claves y el agente del usuario, no su configuración (un `ProxyJump` o un `IdentityFile` de `~/.ssh/config` no se usan). `TEJENTE_FLEET_SSH_IDENTITY` nombra otra clave.
  - Sin systemd, `create` se detiene en las copias con el mensaje de `tejente` y se reanuda. Sin destinos en la cuenta, avisa de que la instancia NO tiene copias y la ficha anota `backups: none`; con destinos después, `create <name>` las programa, salvo que el servidor ya tenga `backup.conf` propio, que se deja.
  - Corrección de la revisión (2026-12-30): antes de `install` se puede cambiar el dominio donde `create` lo espera; cada ejecución sincroniza la carpeta antes de decidir; una reanudación muestra dirección y huella del host key y pregunta antes de enviar nada; quien escribe la carpeta puede desviar una instancia (en `Known limits`; `list` y `ssh` no preguntan). `bash` 3.2 (el `sh` de macOS) no se ha ejecutado: solo se comprueba que ningún `case` dentro de `$( )` quede sin paréntesis.
  - El servidor necesita `unzip` o `python3` cuando hay destinos (lo pide `tejente`): se comprueba antes de cambiar nada.
  - Dominio: lo resuelve el servidor (`getent`); todas las direcciones deben ser suyas; `localhost` no se busca. Con proxy delante se sigue con `c`.
  - Proveedor del servidor y de cada almacén: se preguntan al crear y no se guardan.
  - `list` lee la clave de la flota como antes (SPRINT-170); de los servidores no lee ningún secreto.
  - Sin ids `FL`, ADR ni guía aquí: son de SPRINT-174. El contrato queda en `docs/fleet-design.md`. `fleet_e2e.sh` no se añade a CI (SPRINT-174); `fleet_test.sh`, que ya está en `install-smoke`, incluye las pruebas nuevas (106 s en este equipo, antes unos 70).

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] From a clean server to a sign-in as the administrator, with a first backup in the store, in one command — `deploy/fleet/fleet_e2e.sh`.
  - Probado: `deploy/fleet/fleet_e2e.sh` en local, con el servidor sin systemd, en TRES ejecuciones de `create`, dos de ellas detenidas a propósito (la primera al no confirmar los secretos, la segunda en las copias por no haber systemd) y la tercera con un `systemctl` sustituto dentro del servidor de la prueba: `ok   signed in with the password shown`, `ok   a backup of the database, the files and .env, under <prefix>/acme/, that another key does not open`.
  - pending: CI — una sola ejecución de `create` con el temporizador real de systemd (SPRINT-174).
- [x] Stopped after each step and run again, it ends well and installs once: same `.env`, byte for byte — tests, and one of the cuts in the e2e.
  - `deploy/fleet/fleet_test.sh` (exit 0; 494 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   cut while the files travel: nothing of them ran`, `ok     installed once, with the same .env byte for byte`.
  - `deploy/fleet/fleet_e2e.sh` (local, sin systemd): `ok   created, installed once: the same .env byte for byte`.
- [x] No secret in arguments of the computer or of the server, in the folder, in its history or in the output, apart from the final showing — tests.
  - `deploy/fleet/fleet_test.sh` (exit 0; 494 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   none` (argumentos del equipo y de los servidores sustitutos, carpeta e historia), `ok   nor the key of OpenRouter or of the stores in any output`.
  - `deploy/fleet/fleet_e2e.sh` (local, sin systemd): `ok   neither` (carpeta, historia y salida; los argumentos solo se miran con sustitutos).
- [x] A changed host key stops `create`, `ssh` and `list` for that instance — test.
  - `deploy/fleet/fleet_test.sh` (exit 0; 494 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   create stops`, `ok   ssh stops`, `ok   list shows it`.
  - `deploy/fleet/fleet_e2e.sh` (local, sin systemd): `ok   list and ssh stop` (`create` de una instancia terminada no conecta).
- [x] On a server with Tejente already installed and not in the folder, it stops and touches nothing — test.
  - `deploy/fleet/fleet_test.sh` (exit 0; 494 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   Tejente installed and not in the folder: it stops`, `ok     touching nothing`.
  - `deploy/fleet/fleet_e2e.sh` (local, sin systemd): `ok   it stops and touches nothing`.
- [x] `list` with one server down shows the others and ends in a limited time — test.
  - `deploy/fleet/fleet_test.sh` (exit 0; 494 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   with one server that never answers, it ends in a limited time`, `ok     it is shown as such`.
  - `deploy/fleet/fleet_e2e.sh` (local, sin systemd): `ok   with one server down, list shows the others`.
- [x] The backup of an instance opens with its recovery key and not with that of another — test.
  - `deploy/fleet/fleet_test.sh` (exit 0; 494 ok, 0 FAIL con `dash` y con `bash --posix`): `ok     which its recovery key opens`, `ok   the backup of one instance does not open with the key of another` (`age` real, `tejente` sustituto).
  - `deploy/fleet/fleet_e2e.sh` (local, sin systemd): la copia real de SeaweedFS abre con la clave mostrada y no con otra.

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
deploy/fleet/fleet_e2e.sh
```

- One heavy command at a time on this machine, containers with limits of CPU and memory, and removed at the end.

## Riesgos y límites

- What runs on the computer follows the rules of portability of `docs/fleet-design.md`; it is tested on Linux only, and on macOS in SPRINT-174.
- What must not be touched: the questions and refusals of `install.sh`; what is missing there is added without changing them.
- The container of the test is privileged: it never gets the Docker socket of this machine.
- Certificates are not tested here (`http://localhost`): they are in SPRINT-174.
- Migrations, schema or public API changes: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR: one for the whole chain, from `feat/tejente-fleet` to `dev`, opened on 2026-12-31
- CI: not run; pending: one run of `create` with the real timer (criterion 1). `fleet_e2e.sh` enters CI in SPRINT-174
- Review: no blockers; a short round fixed its important points; the orchestrator read the diff and ran `fleet_test.sh` again (494 ok, 0 FAIL with each shell)
- Merge (commit): none
- End:
- Notes / blockers: not tried: a real domain and certificate, root login on a real server, macOS
- Start: 2026-12-30T14:33:51+01:00
- Branch: feat/tejente-fleet
- Executor: verificaciones locales en verde: `fleet_test.sh`, `fleet_e2e.sh`, `tejente_test.sh` (1005 ok, 0 FAIL), `install_test.sh` (107 ok, 0 FAIL), `release_assets_test.sh` (exit 0), `shellcheck` (exit 0). `install_e2e.sh` y `recovery_e2e.sh` no se ejecutan: `deploy/tejente`, `install.sh` y `e2e_server.sh` no cambian. `loginctl`, `kernel.sysrq` (438) y `core_pattern` (`core`) iguales antes y después de la e2e.
- Executor, corrección 1 de 2: `tejente_test.sh`, `install_test.sh` y `release_assets_test.sh` no se repiten: la corrección solo toca `deploy/fleet/` y documentos.
- Executor, corrección 1 de 2, sobre `d2ddfce`: `fleet_test.sh` exit 0 (494 ok, 0 FAIL con `dash` y con `bash --posix`), `shellcheck` y `release_assets_test.sh` exit 0, `fleet_e2e.sh` en local sin systemd exit 0 (All checks passed; temporizador sin probar). `loginctl`, `kernel.sysrq` (438) y `core_pattern` (`core`) iguales antes y después; las imágenes que trajo la ejecución, borradas.
- End: 2026-12-30T15:51:39+01:00

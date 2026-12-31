---
id: SPRINT-170
title: A fleet folder keeps accounts and instances, shared by Git and with no secret
slug: fleet-folder
status: done
priority: 45
created_at: 2026-12-29
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [fleet, shell, security]
---

# SPRINT-170 — A fleet folder keeps accounts and instances, shared by Git and with no secret

## Objetivo

An administrator prepares a folder with their accounts, opens it on another computer or shares it, and two people cannot change the same instance at once.

## Contexto

Read first `docs/fleet-design.md`: the whole design, the folder and the rules that hold in every sprint. Agreed with Ricardo in the chat of 2026-12-29; case `case_b8506647-c7de-431a-b8c2-207286184f04`, planning work `work_7b1c0a14-475c-4b6a-9f79-7cf32f6af628`. Code read at `dev` fb57627, not run.

- First piece of `tejente-fleet`: it creates no server yet.
- `deploy/tejente` and its tests are the pattern: secrets only with builtins of the shell, stand-ins that record arguments (`deploy/test_helpers.sh`).

## Alcance

### Dentro

- `deploy/fleet/tejente-fleet`, POSIX sh, with `help` and `version`. It says what is missing of `git`, `ssh`, `curl` and `jq`.
- The tools it downloads (OpenTofu, `age`, `rclone`): fixed version, macOS and Linux, amd64 and arm64, checksum written in the code, in the cache of the user. A mismatch runs nothing.
- `init`: a new folder, or one that exists, also cloned; the fleet key; an account of type `digitalocean` or `server`; its base domain, SSH public keys and backup destinations, each with a credential that writes and one that reads. Run again, it adds or changes an account.
- Secrets of the computer: Keychain, `secret-tool` or a file of mode 600, and an environment variable over all of them. Here Keychain is only tried with a stand-in.
- What depends on the system (secrets, checksums, which binary to download) in a few functions, together; the rest uses only what GNU and macOS share, as `docs/fleet-design.md` says.
- CI: `shellcheck` of `deploy/fleet/` and `deploy/fleet/fleet_test.sh` in the job `install-smoke` of `elixir-ci.yml`, next to the tests of the installer. The next sprints add their tests to that file.
- Reading and writing the records of the folder, with the version of the format: a newer one is refused, naming the version it needs.
- Names of instances and accounts: small letters, digits and hyphens, from 2 to 30, starting with a letter. The name of an instance never changes and is not used again while it is in `archived/`.
- The lock and the push of each operation, and `unlock`, which shows who took it and when and asks first. Without Git, a local lock.
- `list` with what the folder knows, and `forget`, which moves the record to `archived/`.
- A `.gitignore` and a check before each commit: only the files of the format may enter it.

### Fuera

- Creating servers, installing, backups. Asking the servers in `list` (SPRINT-171).
- Creating the repository on GitHub: the user gives one.
- Trying it on a real macOS (SPRINT-174).

## Plan de implementación

Tests first in each step.

1. Command, tools and their checksums.
2. Secrets of the computer.
3. Folder, format and names.
4. `init`.
5. Lock, commit and push, with two clones of a bare repository.
6. `list`, `forget`, `unlock`.
7. The two lines of CI.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (chat): the state may live in a private GitHub repository, encrypted; optional, a local folder by default; several accounts, of the user or of its clients; the name `tejente-fleet`; the code in this repository.
- Settled while planning, not asked: one fleet key (an `age` identity) opens the recovery keys and the passphrase of the states, instead of a passphrase typed each time: `age` only takes a typed one from a terminal.
- Settled while planning, not asked: the administrators of a folder share that key in this version.
- Ricardo, 2026-12-30 (chat): all is designed and tested on Linux, and tried on macOS afterwards, in SPRINT-174; the light tests of the fleet run also in the pull requests to `dev`.
- Decidido al implementar (2026-12-30), ante dudas, la opción más estrecha:
  - La carpeta es `TEJENTE_FLEET_DIR` o la actual, y `init [carpeta]`. `init` no hace `git init` ni clona.
  - Formato 1 en `fleet.json`. El rechazo nombra el número de formato que hace falta: aún no hay versión publicada de `tejente-fleet` (`version` dice `dev`).
  - La clave de la flota es poscuántica (`age-keygen -pq`, lo que `age` 1.4.0 hace por defecto): el repositorio guarda en su historial lo que se cifra con ella. La parte pública ocupa unos 1960 caracteres.
  - La clave nunca se imprime: `init` dice dónde está y con qué orden leerla para guardar una copia.
  - Las órdenes de Git del comando no ejecutan hooks ni firma del usuario; en su lugar se revisa cada commit antes de subirlo. Se rechazan el repositorio con `.gitattributes` (árbol, índice, remoto o `.git/info/attributes`) y el que tenga en `.git/config` una clave que ejecuta un programa o redirige Git. La carpeta no admite enlaces ni ficheros especiales.
  - Con Git, una operación exige llegar al remoto y no tener sin confirmar los registros que va a tocar. Un push que otro adelanta se repite tras rebase, con una pausa corta, hasta 40 veces. Dos ejecuciones en un mismo clon se turnan (`.git/tejente-fleet.busy`).
  - `forget` pregunta antes. `list` no hace pull: enseña lo que tiene el clon.
  - Los identificadores de clave S3 se guardan como secretos, igual que las claves. Variables de entorno: `TEJENTE_FLEET_KEY`, `TEJENTE_FLEET_<CUENTA>_TOKEN` y `TEJENTE_FLEET_<CUENTA>_DEST<n>_{WRITE_KEY_ID,WRITE_SECRET,READ_KEY_ID,READ_SECRET}`.
  - El formato 1 ya tiene `admin_email` (opcional, `init` no lo pregunta) en la cuenta, y `address`, `domain`, `ssh_user`, `size`, `version` y `step` en la instancia.
  - Un estado solo se confirma si es JSON con `encrypted_data` y sin `resources` ni `outputs`; comprobarlo con un estado real de OpenTofu queda para SPRINT-172.
  - Keychain: `security -i` lee la orden por la entrada y el valor va en base64; si no devuelve lo mismo, fichero de modo 600. Sin probar con el `security` real (SPRINT-174).
  - Una clave que esta versión no conoce, dentro del mismo formato, se lee y se conserva al reescribir; se rechaza si su nombre habla de un secreto o si un valor lo parece.
  - SPRINT-171 guarda cada paso con `record_step <nombre> <paso> [campo valor]...`, que exige el candado, confirma y sube.
  - `unlock` confirma los registros que dejó una ejecución muerta y sube lo que quedó sin subir. Un registro que no tiene la forma de su fichero se aparta como `*.kept-<fecha>` sin confirmar, y vuelve el último confirmado.
  - Si quitan el candado de una ejecución viva y otra cambia lo mismo, lo no subido queda en una rama `saved/<fecha>-<pid>` de ese clon, que nunca se sube, y la carpeta toma lo del remoto.
  - Un fichero de secreto gana al llavero: solo existe cuando es más nuevo.
  - Límites de tiempo: `ConnectTimeout` y `ServerAliveInterval` en ssh y `http.lowSpeed*`, sin pisar los del usuario. No cubren una orden ssh propia, una conexión HTTPS que gotea datos ni un disco colgado.
  - La prueba de CI descarga una vez el archivo de `age` de Linux (unos 19 MB) de su release.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] With no secret typed in `init` in any file of the folder, in its Git history, in an argument or in the output — `deploy/fleet/fleet_test.sh`, which searches for the values.
  - Evidencia: `deploy/fleet/fleet_test.sh` (364 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   no secret in a folder, its history, an argument or the output (12 values)`.
- [x] A folder cloned on another computer opens with the fleet key; without it, it says what is missing and changes nothing — test.
  - Evidencia: `deploy/fleet/fleet_test.sh` (364 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   without the fleet key it stops`, `ok     and changes nothing`, `ok   typing the key opens it and keeps it`.
- [x] Two clones that take the lock of the same instance: one goes on and the other stops without doing anything; of two different instances, both go on — test.
  - Evidencia: `deploy/fleet/fleet_test.sh` (364 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   a second clone that takes the same instance stops`, `ok   of another instance, it goes on`; con seis clones a la vez, tres rondas: `ok   round 3: six clones at once, on six instances, all go on`.
- [x] A run killed while it holds the lock leaves an instance that says who has it, and `unlock` frees it — test.
  - Evidencia: `deploy/fleet/fleet_test.sh` (364 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   a killed run leaves it`, `ok     and list says who has it`, `ok   yes frees it`; muerta a mitad de sus registros o de `forget`, con y sin Git: `ok     with nothing lost`, `ok     and the state it wrote is in the remote`.
- [x] A file outside the format, such as a `.env` left in the folder, is never committed — test.
  - Evidencia: `deploy/fleet/fleet_test.sh` (364 ok, 0 FAIL con `dash` y con `bash --posix`): `ok     only the files of the format are committed and pushed, never the .env`, `ok   a .env committed by hand is not pushed with ours`.
- [x] A tool whose checksum does not match is not run — test.
  - Evidencia: `deploy/fleet/fleet_test.sh` (364 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   an archive whose checksum does not match is not used`, `ok   a program whose checksum does not match is not run`.
- [x] It works with `dash` and with `bash --posix`, on Linux — the tests run with both.
  - Evidencia: `deploy/fleet/fleet_test.sh` (364 ok, 0 FAIL con `dash` y con `bash --posix`): `== with dash: 364 ok, 0 FAIL`, `== with bash: 364 ok, 0 FAIL`; `shellcheck` 0.11.0 sin avisos.
- [x] With `uname` saying macOS, it chooses the binaries of macOS and Keychain, and no secret is in an argument — test with stand-ins.
  - Evidencia: `deploy/fleet/fleet_test.sh` (364 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   Darwin arm64: the programs of darwin arm64`, `ok     the secrets are in Keychain, none in a file`, `ok     and none reached an argument`. Solo con sustitutos: el `security` real no se ha probado (SPRINT-174).
- [ ] The pull request of this sprint runs `fleet_test.sh` and `shellcheck` of `deploy/fleet/` — its CI.
  - pending: CI. Los pasos están en `install-smoke` (`.github/workflows/elixir-ci.yml`), sin ejecutar.
- [x] A folder with a newer format is refused without writing — test.
  - Evidencia: `deploy/fleet/fleet_test.sh` (364 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   a folder with a newer format is refused`, `ok   a newer format in the remote is refused before anything is written`.

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
```

- Nothing by hand on macOS here: it is in SPRINT-174.

## Riesgos y límites

- What must not be touched: `deploy/tejente` and `install.sh`.
- A stand-in does not prove that Keychain takes a secret without an argument: until SPRINT-174 it is not known, and the file of mode 600 is the way out.
- A lost fleet key cannot be recovered: `init` says so and asks to store a copy outside.
- The format of the folder is a contract from the first release.
- Migrations, schema or public API changes: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR: one for the whole chain, from `feat/tejente-fleet` to `dev`, opened on 2026-12-31
- CI: not run; pending there: `fleet_test.sh` and `shellcheck` in `install-smoke`
- Review: 2 blockers (`unlock` after a run killed while writing; a link that made `init` overwrite a file), fixed in round 1 of 2 with the other points; the orchestrator read the diff and ran the tests again (364 ok, 0 FAIL with each shell)
- Merge (commit): none
- End:
- Notes / blockers: the real Keychain and macOS are for SPRINT-174
- Start: 2026-12-30T13:22:55+01:00
- Branch: feat/tejente-fleet
- End: 2026-12-30T14:33:50+01:00

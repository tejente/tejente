---
id: SPRINT-172
title: tejente-fleet creates and removes the server in DigitalOcean
slug: fleet-digitalocean
status: done
priority: 43
created_at: 2026-12-29
depends_on: [SPRINT-171]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: false
max_fix_rounds: 2
estimated_size: M
tags: [fleet, opentofu, digitalocean]
---

# SPRINT-172 — tejente-fleet creates and removes the server in DigitalOcean

## Objetivo

With a token of DigitalOcean, `create` also makes the server, its firewall and its address, and `destroy` removes them without losing the data by mistake.

## Contexto

Read first `docs/fleet-design.md`: the whole design, the folder and the rules that hold in every sprint. Agreed with Ricardo in the chat of 2026-12-29; case `case_b8506647-c7de-431a-b8c2-207286184f04`, planning work `work_7b1c0a14-475c-4b6a-9f79-7cf32f6af628`. Code read at `dev` fb57627, not run.

- In DigitalOcean, changing `user_data` or `ssh_keys` recreates the droplet, with its data.
- The state is encrypted by OpenTofu, with its passphrase in `TF_ENCRYPTION`; the token goes in the environment.
- The server and the DNS may be in different accounts.

## Alcance

### Dentro

- Two modules in `deploy/fleet/digitalocean/`, each with its state and the token of its account. `server`: droplet, reserved IP, firewall and weekly backups of the droplet. `dns`: the record of the instance.
- Droplet: Ubuntu LTS, 4 GB and 2 vCPU by default, never less than 2 GB, monitoring, tags `tejente-fleet` and the name.
- Firewall: 80/tcp, 443/tcp and 443/udp open, and 22 open or only for the addresses that the account lists. SSH only with a key, set by `user_data`, which carries no secret.
- The SSH public keys of the account are registered in DigitalOcean when they are not there; `user_data`, `ssh_keys` and `image` are ignored after creation.
- State and plan encrypted, with `enforced`, in the folder; the lock file of the providers goes with the module.
- Before applying: what will be created, its price per month taken from the API, and a yes. If something fails later, it says that the server already costs money and how to remove it.
- The guard: every plan is read in JSON, and one that deletes or replaces a droplet or its IP is refused outside `destroy`.
- Domain: the record is created when the base domain is in the account of the DNS; otherwise it is said, as in SPRINT-171.
- `destroy`: last backup, downloaded and opened (SPRINT-173 brings the reading: here, checked in the store); shows what is removed; asks to type the name; removes DNS and server; moves the record to `archived/`, recovery key included. If the backup cannot be made, it stops, and `--without-backup` needs another confirmation.
- `destroy` of a server of the user's own: last backup, stops Tejente and archives. It removes no data, and says how to do it.

### Fuera

- Other providers, Spaces for the documents, load balancers, changing the size from the fleet.
- Removing backups of the store in `destroy`: it says where they are.

## Plan de implementación

Tests first in each step.

1. Modules, with `tofu test` and a simulated provider.
2. States, plans and guard.
3. `create` in the account of type `digitalocean`.
4. `destroy`.
5. A stand-in of the DigitalOcean API for keys and prices.

## Decisiones ya tomadas

- Ricardo, 2026-12-29 (chat): OpenTofu; one state for each client; SSH open with a key only, with an optional list of addresses; deleting with a last backup and typing the name; the price shown and confirmed before creating.
- Settled while planning, not asked: two states for each instance, so that a token of one account never reaches the other.
- Settled while planning, not asked: weekly backups of the droplet are on by default, 20 % over its price, and can be turned off in the account: they are a second way out, not the backup.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [x] The plan has exactly the resources of the scope, with their ports, tags and size, for the default account and for one with a list of addresses — `tofu test`, with no token.
  - `deploy/fleet/tofu_test.sh` (exit 0): `tofu test` con `mock_provider`, sin token: `run "default_account"... pass`, `run "account_with_addresses"... pass`, `run "record"... pass`; `Success! 6 passed, 0 failed.` y `Success! 1 passed, 0 failed.`
  - Con el proveedor real contra la API sustituta: `ok     the plan has exactly these`, `ok     the droplet: name, size, image, tags, monitoring and backups`, `ok     the firewall`.
- [x] A change of `user_data`, SSH keys or image in the account plans nothing on an existing droplet — `tofu test`.
  - `deploy/fleet/tofu_test.sh` (exit 0): `run "the_account_changes"... pass`. Sin `ignore_changes` (copia mutada en el scratchpad) falla: `the image, the user data or the SSH keys of the droplet would change`.
  - Con el proveedor real: `ok   other SSH keys plan nothing on the droplet`, `ok     nor another image or user data`.
- [x] A plan that deletes or replaces the droplet is refused in every command but `destroy` — test with the JSON of such a plan.
  - `deploy/fleet/fleet_test.sh` (exit 0; 801 ok, 0 FAIL con `dash` y con `bash --posix`): sección `== a plan that replaces or deletes`, con el JSON de esos planes.
  - `deploy/fleet/tofu_test.sh` (exit 0), plan real con otra región: `ok   another region would replace it, and is refused`, `ok     by the guard`.
- [x] Neither state nor plan can be read without the passphrase, and neither they nor `user_data` have the token, the OpenRouter key or the password — test.
  - `deploy/fleet/tofu_test.sh` (exit 0): `ok   the state cannot be read`, `ok     nor the plan` (`decryption failed`); `ok     none has a token, the OpenRouter key or the password` (estados y plan descifrados); `ok     no token, key nor password in the states or the user data`; `ok     no plain state or plan is left on the computer`.
- [x] With the token of the DNS wrong, the server stays recorded and the next run goes on without making another — test.
  - `deploy/fleet/fleet_test.sh` (exit 0; 801 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   it stops after the server`, `ok     the server is recorded and its state pushed`, `ok   run again, it goes on without making another` (API y `tofu` sustitutos).
- [x] `destroy` with a failed backup, or with another name typed, removes nothing — tests.
  - `deploy/fleet/fleet_test.sh` (exit 0; 801 ok, 0 FAIL con `dash` y con `bash --posix`): `ok   a backup that fails: nothing is removed`, `ok   store_short: nothing is removed`, `ok   store_missing: nothing is removed`, `ok   store_down: nothing is removed`, `ok   another name typed: nothing is removed`.
  - `deploy/fleet/fleet_e2e.sh` (servidor propio, `rclone` real): `ok   a store that cannot be asked stops destroy`.
- [x] After `destroy`, the recovery key is still in `archived/` — test.
  - `deploy/fleet/fleet_test.sh` (exit 0; 801 ok, 0 FAIL con `dash` y con `bash --posix`): `ok     the record is in archived, with the recovery key`.
  - `deploy/fleet/tofu_test.sh` (exit 0): `ok     and the record is archived with its recovery key`. e2e: `ok   checked with rclone, stopped, its data kept, archived with the recovery key`.

## Verificación

From `tejente/`:

```bash
shellcheck -x deploy/*.sh deploy/tejente deploy/fleet/tejente-fleet deploy/fleet/*.sh
deploy/fleet/fleet_test.sh
deploy/fleet/tofu_test.sh
deploy/fleet/fleet_e2e.sh
```

- By hand, before the merge and with Ricardo's yes to the spending: `create` and `destroy` of a droplet in an account only for tests, and in the panel nothing is left.
  - Done on 2026-12-31 with Ricardo, for one droplet: `create` with a domain and a certificate, and `destroy` after a last backup (3 resources destroyed). Its DNS was at another provider, so no record was made in DigitalOcean. The look at the panel is Ricardo's, and not confirmed here.

## Riesgos y límites

- What runs on the computer follows the rules of portability of `docs/fleet-design.md`; it is tested on Linux only, and on macOS in SPRINT-174.
- What could break: nothing of an existing installation; it is all new.
- It creates things that cost money: the executor runs nothing against the real API. That is only done by hand.
- The first connection trusts the host key that the new droplet shows.
- Migrations, schema or public API changes: no.

## Registro de ejecución

> This section is filled by the orchestrator, not by the sprint author.

- Start:
- Branch:
- Worktree:
- Executor agent:
- PR: one for the whole chain, from `feat/tejente-fleet` to `dev`, opened on 2026-12-31
- CI: not run; `fleet_test.sh` takes 213 s on the computer of the work, against the 160 s that were asked; to be measured in the CI of the pull request
- Review: two fix rounds: 5 blockers in the first review and 3 in the second, all fixed; a third check by the second reviewer found none (801 ok, 0 FAIL with each shell; `tofu_test.sh` 46 ok). Left for SPRINT-173: a reserved IP on no droplet is warned of and "destroyed" is still said, and the stand-in gives `region` with another shape
- Merge (commit): none
- End:
- Notes / blockers: pending, by hand with the user: a real droplet created and destroyed. Not tried: the real API, cloud-init, a certificate, the timer, macOS
- Start: 2026-12-30T16:11:39+01:00
- Branch: feat/tejente-fleet

### Decisiones tomadas en la ejecución (la opción más estrecha)

- Contraseña de estados y planes: SHA-256 de `tejente-fleet state 1\n<clave de la flota>\n`. Un clon con la clave los abre; no se guarda nada más. Una clave de flota nueva no abriría los estados antiguos.
- Las claves SSH se registran por la API y no con OpenTofu, para que `destroy` no quite ninguna.
- El 20 % de las copias semanales no sale de la API: es la tarifa publicada, y así se dice al mostrar el precio.
- La dirección de la API solo se puede cambiar a `http://127.0.0.1:<puerto>`, para las pruebas.
- Un registro DNS que ya existe y no está en el estado no se duplica ni se toca.
- Si el DNS no responde en `destroy`, se pregunta antes de quitar el servidor y dejar el registro.
- En un servidor propio `destroy` no desactiva las copias nocturnas: dice cómo hacerlo.
- La imagen es `ubuntu-24-04-x64`.
- `fleet_e2e.sh` gana un paso de `destroy` sobre su servidor, con `rclone` real; `server_stubs.sh` gana `tejente stop` y el nombre y tamaño de la copia en `backup.status`.

- `destroy` compara lo que borra con lo que dice el registro: si el plan no quita a la vez el droplet y la IP reservada, pide `archive anyway`. El plan de destrucción de OpenTofu 1.13.14 no dice lo que su `refresh` no encontró (`resource_drift` es nulo).
- La IP reservada de un droplet borrado a mano sigue nombrándolo en el estado: solo se borra si la API dice que no está en ningún droplet.
- La última copia de `destroy` se hace con Tejente parado, y antes se comprueba que `recovery.age` abre con la clave de la flota y es la clave para la que cifra el servidor. Solo `--without-backup`, con su confirmación, pasa sin eso.
- La cuenta del token (uuid de `GET /v2/account`) queda en el registro y se compara antes de `create` y `destroy`.
- `create` sobre una instancia en `destroying` abandona el borrado si no se quitó nada.

### Límites conocidos (ronda de correcciones 1)

- Quien escribe en la carpeta de la flota puede añadir una clave SSH que `create` registra para root (se muestran con huella y comentario al confirmar), y puede cambiar el registro; `destroying` por sí solo no salta ninguna protección.
- Cambiar la cuenta (`ssh_from`, claves) no llega a los servidores que ya existen.
- Con SIGKILL, o sin `setsid` ni `perl`, un corte durante `apply` puede dejar el estado sin guardar; la siguiente ejecución lo dice.
- Un corte antes de que el estado los tenga puede dejar IP reservada o cortafuegos: se buscan por nombre y se listan, sin borrarlos solos.

### Ronda de correcciones 2

- Lo que se reinicia y lo que se dice tras un `destroy` cortado sale de lo que hizo cada `apply` y de los droplets que muestra DigitalOcean; sin respuesta, el droplet se da por presente. Si todo se quitó al llegar la señal, repetir `destroy` archiva (pide `archive anyway`).
- Una IP reservada asignada a un droplet del cliente que el plan no quita es una duda, igual que no poder preguntarlo. Las listas se recorren por páginas.
- «Nada instalado» es: el registro no llega a `install`, y el servidor responde sin `.env` ni volúmenes `tejente-prod_*`. Una instalación que falló después de escribir `.env` sigue exigiendo `--without-backup` (opción más estrecha: pudo haber datos).
- Con la zona no visible para el token del DNS, o sin el registro en ella, se avisa de que puede apuntar a una dirección que se libera.
- `create` conserva una instancia en `destroying` cuyo servidor nunca se alcanzó, sin planificar: el `create` siguiente enseña lo que haría y pregunta.
- Ctrl-\ se trata como las demás señales.
- Límite: `fleet_test.sh` tarda 213 s en este equipo (4 núcleos; 246 s antes de separar la parte `removal`, unos 250 s al empezar la ronda), y NO cumple los 160 s pedidos. Consume unos 800 s de CPU entre usuario y sistema, o sea unos 200 s como mínimo en 4 núcleos; para bajar más hay que quitar cobertura o que el propio `tejente-fleet` lance menos programas (unas 300 llamadas a `git` y 130 a `jq` en un `create`). Ninguna comprobación se ha quitado ni se ha pasado a un solo shell. No se redujeron los procesos de los sustitutos.

### Notas de ejecución

- `fleet_test.sh` y la parte real de `tofu_test.sh` solo imprimen los fallos y el recuento (`== with dash: 801 ok, 0 FAIL`, `== 46 ok, 0 FAIL`): las líneas `ok ...` citadas arriba son los nombres de esas comprobaciones, incluidas en el recuento.
- Rojo antes del código: `== with dash: 534 ok, 77 FAIL` e igual con `bash`.
- Ronda de correcciones 1: rojo de la parte `billing` antes del código `50 ok, 46 FAIL`; `tofu_test.sh` con el script anterior y el OpenTofu real `39 ok, 7 FAIL` (INT y HUP pierden el estado); en verde `46 ok, 0 FAIL`.
- Ronda de correcciones 2: rojo de la parte `billing` (antes de separar `removal`) con el script de 87e9eca `127 ok, 38 FAIL`; en verde, de 733 a 801 comprobaciones por shell, 0 FAIL; `tofu_test.sh` `46 ok, 0 FAIL`.
- Ronda de correcciones 2: ocho mutaciones sobre copias fallan (las cinco anteriores: 15, 12, 2, 7 y 10 FAIL; sin tratar la API que no responde: 1; sin decidir desde lo que hizo cada `apply`: 19; sin la duda de la IP reservada: 6). `fleet_e2e.sh` una vez, `== All checks passed`, host igual antes y después, imágenes traídas quitadas; `shellcheck -x` limpio.
- Cinco mutaciones sobre una copia (sin la guarda de destrucción del servidor, del DNS, sin la del DNS al crear, sin buscar droplets desconocidos, mirando solo el primer destino): todas fallan en la parte `billing` (14, 11, 2, 5 y 9 FAIL).
- `fleet_e2e.sh` se ejecutó DOS veces, sin systemd y con `--cpus 2 --memory 5g`: la primera falló en el paso nuevo, porque la prueba escribía mal `known_hosts` y `destroy` lo rechazó; la segunda terminó en `== All checks passed`. Después se añadió `grep -v '^#'` a ese paso (quita el comentario de `ssh-keyscan`), comprobado aparte y no con otra ejecución completa.
- En las dos, antes y después: mismas sesiones de `loginctl`, `sysrq` 438, `core_pattern` `core`. El temporizador de systemd NO se ha probado.
- Ronda de correcciones 1: `fleet_e2e.sh` una vez, `== All checks passed` (incluye `ok   a store that cannot be asked stops destroy`), con el host igual antes y después y las imágenes que trajo (`debian:trixie-slim`, `registry:2`) quitadas. `shellcheck -x` de todo `deploy/`: limpio.
- No probado: la API real, un droplet, `cloud-init`, un certificado, macOS; `tofu_test.sh` no está en CI (SPRINT-174).
- End: 2026-12-30T19:42:53+01:00

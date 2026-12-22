#!/usr/bin/env bash
# The real installation, unattended, on a clean server: a Debian container with its own init, where install.sh
# installs Docker from the repository of Docker and the `tejente` command starts and operates Tejente.
#
#   deploy/install_e2e.sh
#
# E2E_IMAGE=<reference already present> installs that image instead of building one; it is not removed.
#
# The "server" is a privileged container with a Docker of its own (the socket of this machine is not given to
# it), and it takes the image under test from a registry that lives only for this run, on a network of its own.
# It publishes no port of this machine, apart from the registry on 127.0.0.1 at a free one, and removes only what
# it created, also when it fails. Needs Docker, curl and access to download.docker.com and Docker Hub.
set -euo pipefail

DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
TEJENTE_DIR="$(dirname "$DEPLOY_DIR")"
RUN="tejente-e2e-$$-$(head -c 3 /dev/urandom | od -An -tx1 | tr -d ' \n')"
SERVER_IMAGE=debian:trixie-slim
REGISTRY_IMAGE=registry:2
# the services of the compose that are not ours: copied to the registry when this machine already has them
OTHER_IMAGES="pgvector/pgvector:pg17 caddy:2.10-alpine"

step() { echo; echo "== $*"; }
ok() { echo "ok   $*"; }
fail() { echo "FAIL $*" >&2; exit 1; }

WORK="$(mktemp -d)"
IMAGE="${E2E_IMAGE:-}"
BUILT=""
TAGS=()

cleanup() {
  local status=$?
  trap - EXIT
  set +e
  if [ "$status" -ne 0 ] && docker container inspect "$RUN-server" >/dev/null 2>&1; then
    step "State and logs of the failed run"
    docker exec "$RUN-server" sh -c 'docker ps -a; tejente logs app; tejente logs caddy; tail -n 30 /var/log/docker.log' 2>&1 |
      tail -n 120
  fi
  # -v: the volumes of the Docker inside the server go with it
  docker rm --force --volumes "$RUN-server" "$RUN-registry" >/dev/null 2>&1
  docker network rm "$RUN" >/dev/null 2>&1
  [ "${#TAGS[@]}" -eq 0 ] || docker image rm "${TAGS[@]}" >/dev/null 2>&1
  [ -z "$BUILT" ] || docker image rm "$IMAGE" >/dev/null 2>&1
  rm -rf "${WORK:?}"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

if [ -z "$IMAGE" ]; then
  step "Build the image"
  IMAGE="tejente-e2e-build:$RUN"
  docker build --quiet --tag "$IMAGE" "$TEJENTE_DIR"
  BUILT=yes
fi
docker image inspect "$IMAGE" >/dev/null 2>&1 || fail "the image is not on this machine: $IMAGE"

step "The files of a release"
"$DEPLOY_DIR/release_assets.sh" v0.0.0 "$WORK/release"

step "A registry for this run"
docker network create "$RUN" >/dev/null
docker run --detach --name "$RUN-registry" --network "$RUN" --network-alias registry \
  --publish 127.0.0.1::5000 "$REGISTRY_IMAGE" >/dev/null
port="$(docker port "$RUN-registry" 5000/tcp | head -n 1 | sed 's/.*://')"
for attempt in $(seq 30); do
  curl -fsS --max-time 2 -o /dev/null "http://127.0.0.1:$port/v2/" && break
  [ "$attempt" -lt 30 ] || fail "the registry did not start"
  sleep 1
done
# publish <local reference> <name in the registry>
publish() {
  local tag="127.0.0.1:$port/$2"
  docker tag "$1" "$tag"
  TAGS+=("$tag")
  docker push --quiet "$tag" >/dev/null
}
publish "$IMAGE" tejente:e2e
for other in $OTHER_IMAGES; do
  docker image inspect "$other" >/dev/null 2>&1 || continue
  case "$other" in */*) publish "$other" "$other" ;; *) publish "$other" "library/$other" ;; esac
done

step "A clean server ($SERVER_IMAGE)"
# what a kernel gives a real server and a container does not: control groups the Docker inside can divide
cat >"$WORK/init.sh" <<'INIT'
#!/bin/sh
if [ -f /sys/fs/cgroup/cgroup.controllers ]; then
  mkdir -p /sys/fs/cgroup/init
  while read -r pid; do echo "$pid" >/sys/fs/cgroup/init/cgroup.procs 2>/dev/null; done </sys/fs/cgroup/cgroup.procs
  sed -e 's/ / +/g' -e 's/^/+/' </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi
mkdir -p /etc/docker
echo '{"insecure-registries": ["registry:5000"], "registry-mirrors": ["http://registry:5000"]}' >/etc/docker/daemon.json
# it ends by itself if the test is killed without cleaning up
exec sleep 3600
INIT
docker run --detach --name "$RUN-server" --hostname server --network "$RUN" --privileged \
  --volume /var/lib/docker --volume /var/lib/containerd \
  --volume "$WORK/release:/release:ro" --volume "$WORK/init.sh:/init.sh:ro" \
  "$SERVER_IMAGE" sh /init.sh >/dev/null
server() { docker exec "$RUN-server" "$@"; }
if server sh -c 'command -v docker || command -v curl || [ -e /opt/tejente ]' >/dev/null; then
  fail "the server is not clean"
fi
ok "no docker, no curl, no installation"

# `$`, a quote and ` #`: compose would alter them unless .env is written right. The sign-in proves they arrived.
PASSWORD="e2e \$pass 'word' #$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
KEY="sk-or-e2e-$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
ADMIN=e2e-admin@example.com
installation() {
  docker exec -e TEJENTE_PUBLIC_URL=http://localhost -e TEJENTE_ADMIN_EMAIL="$ADMIN" \
    -e TEJENTE_ADMIN_PASSWORD="$PASSWORD" -e OPENROUTER_API_KEY="$KEY" \
    -e TEJENTE_IMAGE=registry:5000/tejente -e TEJENTE_TAG=e2e "$RUN-server" \
    sh -c 'cat /release/install.sh | sh -s -- --unattended --from /release'
}

step "Unattended install, as curl | sh runs it"
installation 2>&1 | tee "$WORK/install.log" || fail "the installation failed"

healthy() {
  local state
  # shellcheck disable=SC2016  # expanded inside the server
  state="$(server sh -c 'docker inspect --format "{{.State.Health.Status}}" \
    $(docker ps -q --filter label=com.docker.compose.project=tejente-prod)' | tr '\n' ' ')"
  [ "$state" = "healthy healthy healthy " ] || fail "the services are not healthy: $state"
  [ "$(server curl -fsS --max-time 10 http://localhost/health-check)" != "" ] || fail "no answer through Caddy"
  ok "application, database and Caddy are healthy"
}
healthy
[ "$(server stat -c %a /opt/tejente/.env)" = 600 ] || fail ".env can be read by others"
ok ".env is readable only by its owner"

# the sign-in form with its CSRF token, then a page only the instance administrator sees
sign_in() {
  docker exec -e ADMIN="$ADMIN" -e PASSWORD="$PASSWORD" "$RUN-server" sh -euc '
    jar="$(mktemp)"
    token="$(curl -fsS -c "$jar" -b "$jar" http://localhost/log-in |
      sed -n "s/.*name=\"_csrf_token\"[^>]*value=\"\([^\"]*\)\".*/\1/p" | head -n 1)"
    printf "%s" "$PASSWORD" >"$jar.password"
    curl -sS -o /dev/null -c "$jar" -b "$jar" --data-urlencode "_csrf_token=$token" \
      --data-urlencode "user[email]=$ADMIN" --data-urlencode "user[password]@$jar.password" http://localhost/log-in
    curl -sS -o /dev/null -w "%{http_code}" -b "$jar" http://localhost/admin/networks
    rm -f "$jar" "$jar.password"'
}
[ "$(sign_in)" = 200 ] || fail "cannot sign in as the administrator with the password given"
ok "signed in as the administrator"

step "A second run keeps .env byte for byte"
before="$(server sha256sum /opt/tejente/.env)"
installation >"$WORK/second.log" 2>&1 || { cat "$WORK/second.log"; fail "the second run failed"; }
[ "$(server sha256sum /opt/tejente/.env)" = "$before" ] || fail ".env changed"
healthy

step "tejente admin"
server tejente admin "$ADMIN" | tee "$WORK/admin.log"
grep -q "is now an administrator" "$WORK/admin.log" || fail "the administrator was not granted"
if server tejente admin nobody@example.com >"$WORK/nobody.log" 2>&1; then fail "an unknown address was accepted"; fi
grep -q "No account with that e-mail" "$WORK/nobody.log" || { cat "$WORK/nobody.log"; fail "without the reason"; }
ok "promotes an account that exists, and no other"

step "tejente config"
NEW="sk-or-new-\$x 'y' #$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '%s' "$NEW" | docker exec -i "$RUN-server" tejente config set OPENROUTER_API_KEY --stdin >"$WORK/set.log"
server tejente config validate >>"$WORK/set.log"
server tejente restart >>"$WORK/set.log" 2>&1 || { cat "$WORK/set.log"; fail "restart"; }
healthy
# shellcheck disable=SC2016  # expanded inside the container of the application
inside="$(server sh -c 'docker compose -p tejente-prod exec -T app sh -c "printf %s \"\$OPENROUTER_API_KEY\""')"
[ "$inside" = "$NEW" ] || fail "the application did not get the new key as typed"
ok "the value arrived in the application as typed"
server tejente config show | tee "$WORK/show.log"
if server tejente config set TEJENTE_VAULT_KEY x >"$WORK/refused.log" 2>&1; then fail "the vault key was changed"; fi
ok "a protected variable is refused"
server tejente status | tee "$WORK/status.log"
server tejente logs >"$WORK/app.log" 2>&1
server tejente stop >"$WORK/stop.log" 2>&1
server tejente start >"$WORK/start.log" 2>&1 || { cat "$WORK/start.log"; fail "start"; }
healthy
[ "$(sign_in)" = 200 ] || fail "the data was not kept"

step "No command printed a secret"
# shellcheck disable=SC2016
secrets="$(server sh -c 'for n in POSTGRES_PASSWORD SECRET_KEY_BASE TEJENTE_VAULT_KEY; do
  sed -n "s/^$n='\''\(.*\)'\''\$/\1/p" /opt/tejente/.env; done')"
[ "$(grep -c . <<<"$secrets")" = 3 ] || fail "could not read the generated secrets"
while IFS= read -r secret; do
  if grep -qF -- "$secret" "$WORK"/*.log; then fail "a generated secret is in the output of a command"; fi
done <<<"$secrets"
for secret in "$PASSWORD" "$KEY" "$NEW"; do
  if grep -qF -- "$secret" "$WORK"/*.log; then fail "a typed secret is in the output"; fi
done
ok "neither in the output of the commands nor in the last lines of the application log"

step "All checks passed"

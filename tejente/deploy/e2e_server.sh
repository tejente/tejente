# shellcheck shell=bash
# Shared by the tests that need a real server: a Debian container with its own init, where install.sh installs
# Docker from the repository of Docker. The script that sources this sets DEPLOY_DIR, then calls `e2e_start`
# with the run's name, `publish`es what the server will pull and calls `clean_server`.
#
# The "server" is a privileged container with a Docker of its own (the socket of this machine is not given to
# it), so what runs in it, with the fixed project and volume names of the installation, cannot touch those of
# this machine. It takes the image from a registry that lives only for the run, on a network of its own. It
# publishes no port of this machine, apart from the registry on 127.0.0.1 at a free one, and everything it
# created is removed at the end, also when it fails.

SERVER_IMAGE=debian:trixie-slim
REGISTRY_IMAGE=registry:2
# the services of the compose that are not ours: copied to the registry when this machine already has them
OTHER_IMAGES="pgvector/pgvector:pg17 caddy:2.10-alpine"

step() { echo; echo "== $*"; }
ok() { echo "ok   $*"; }
fail() { echo "FAIL $*" >&2; exit 1; }

WORK=""
IMAGE=""
BUILT=""
RUN=""
TAGS=()

e2e_cleanup() {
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

# e2e_start <prefix of the names of the run>: sets RUN, WORK and IMAGE (E2E_IMAGE, or one built now)
e2e_start() {
  RUN="$1-$$-$(head -c 3 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  WORK="$(mktemp -d)"
  IMAGE="${E2E_IMAGE:-}"
  trap e2e_cleanup EXIT
  trap 'exit 130' INT TERM
  if [ -z "$IMAGE" ]; then
    step "Build the image"
    IMAGE="tejente-e2e-build:$RUN"
    docker build --quiet --tag "$IMAGE" "$(dirname "$DEPLOY_DIR")"
    BUILT=yes
  fi
  docker image inspect "$IMAGE" >/dev/null 2>&1 || fail "the image is not on this machine: $IMAGE"

  step "A registry for this run"
  docker network create "$RUN" >/dev/null
  docker run --detach --name "$RUN-registry" --network "$RUN" --network-alias registry \
    --publish 127.0.0.1::5000 "$REGISTRY_IMAGE" >/dev/null
  REGISTRY_PORT="$(docker port "$RUN-registry" 5000/tcp | head -n 1 | sed 's/.*://')"
  local attempt
  for attempt in $(seq 30); do
    curl -fsS --max-time 2 -o /dev/null "http://127.0.0.1:$REGISTRY_PORT/v2/" && break
    [ "$attempt" -lt 30 ] || fail "the registry did not start"
    sleep 1
  done
}

# publish <local reference> <name in the registry>
publish() {
  local tag="127.0.0.1:$REGISTRY_PORT/$2"
  docker tag "$1" "$tag"
  TAGS+=("$tag")
  docker push --quiet "$tag" >/dev/null
}

# clean_server [docker run option...]: the services that are not ours are published too
clean_server() {
  local other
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
    --volume /var/lib/docker --volume /var/lib/containerd --volume "$WORK/init.sh:/init.sh:ro" \
    "$@" "$SERVER_IMAGE" sh /init.sh >/dev/null
  if server sh -c 'command -v docker || command -v curl || [ -e /opt/tejente ]' >/dev/null; then
    fail "the server is not clean"
  fi
  ok "no docker, no curl, no installation"
}

server() { docker exec "$RUN-server" "$@"; }

healthy() {
  local state
  # shellcheck disable=SC2016  # expanded inside the server
  state="$(server sh -c 'docker inspect --format "{{.State.Health.Status}}" \
    $(docker ps -q --filter label=com.docker.compose.project=tejente-prod)' | tr '\n' ' ')"
  [ "$state" = "healthy healthy healthy " ] || fail "the services are not healthy: $state"
  [ "$(server curl -fsS --max-time 10 http://localhost/health-check)" != "" ] || fail "no answer through Caddy"
  ok "application, database and Caddy are healthy"
}

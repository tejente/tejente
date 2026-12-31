# shellcheck shell=bash
# Shared by the tests that need a real server: a Debian container with its own init, where install.sh installs
# Docker from the repository of Docker. The script that sources this sets DEPLOY_DIR, then calls `e2e_start`
# with the run's name, `publish`es what the server will pull and calls `clean_server`. With SERVER_SYSTEMD set, the
# first process of the server is systemd, so that its timers run: ONLY IN GITHUB ACTIONS. On a person's computer
# such a server takes the consoles of the machine and changes settings of its kernel. A script adds to SIDECARS the containers it
# starts beside the server, which are removed with it, and E2E_SERVER_LIMITS holds options of `docker run` for the
# server, such as `--cpus 3 --memory 6g`.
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

# a privileged container with systemd is not isolated from the machine it runs on: only a disposable one may run it
refuse_systemd_here() {
  [ -z "${SERVER_SYSTEMD:-}" ] || [ "${GITHUB_ACTIONS:-}" = true ] ||
    fail "a server with systemd starts only in GitHub Actions: here it would take the consoles of this machine,
close its desktop session and change settings of its kernel. Run the test without SERVER_SYSTEMD."
}

WORK=""
IMAGE=""
BUILT=""
RUN=""
TAGS=()
SIDECARS=()
SYSTEMD_IMAGE=""

e2e_cleanup() {
  local status=$?
  trap - EXIT
  set +e
  if [ "$status" -ne 0 ] && docker container inspect "$RUN-server" >/dev/null 2>&1; then
    step "State and logs of the failed run"
    docker exec "$RUN-server" sh -c 'docker ps -a; tejente logs app; tejente logs caddy; tail -n 30 /var/log/docker.log
      command -v journalctl >/dev/null && journalctl --no-pager -n 40 -u docker -u tejente-backup' 2>&1 |
      tail -n 160
  fi
  # -v: the volumes of the Docker inside the server go with it
  docker rm --force --volumes "$RUN-server" "$RUN-registry" "${SIDECARS[@]}" >/dev/null 2>&1
  docker network rm "$RUN" >/dev/null 2>&1
  [ "${#TAGS[@]}" -eq 0 ] || docker image rm "${TAGS[@]}" >/dev/null 2>&1
  [ -z "$BUILT" ] || docker image rm "$IMAGE" >/dev/null 2>&1
  [ -z "$SYSTEMD_IMAGE" ] || docker image rm "$SYSTEMD_IMAGE" >/dev/null 2>&1
  rm -rf "${WORK:?}"
  exit "$status"
}

# e2e_start <prefix of the names of the run>: sets RUN, WORK and IMAGE (E2E_IMAGE, or one built now)
e2e_start() {
  refuse_systemd_here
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

  if [ -n "${SERVER_SYSTEMD:-}" ]; then
    systemd_server "$@"
  else
    init_server "$@"
  fi
  if server sh -c 'command -v docker || command -v curl || [ -e /opt/tejente ]' >/dev/null; then
    fail "the server is not clean"
  fi
  ok "no docker, no curl, no installation"
}

# what the Docker inside takes from the registry of the run
DAEMON_JSON='{"insecure-registries": ["registry:5000"], "registry-mirrors": ["http://registry:5000"]}'

# start_server <image> <docker run option...> [-- command...]
start_server() {
  local image="$1" options=()
  shift
  while [ $# -gt 0 ] && [ "$1" != -- ]; do options+=("$1"); shift; done
  [ $# -eq 0 ] || shift
  # shellcheck disable=SC2086  # options of docker run, one word each
  docker run --detach --name "$RUN-server" --hostname server --network "$RUN" --privileged \
    --volume /var/lib/docker --volume /var/lib/containerd ${E2E_SERVER_LIMITS:-} "${options[@]}" "$image" "$@" >/dev/null
}

# systemd as the first process: it divides the control groups itself
systemd_server() {
  refuse_systemd_here
  step "A clean server ($SERVER_IMAGE with systemd)"
  local build="$WORK/systemd-server"
  mkdir -p "$build"
  # it ends by itself if the test is killed without cleaning up
  printf '[Timer]\nOnStartupSec=1h\n[Install]\nWantedBy=timers.target\n' >"$build/e2e-end.timer"
  printf '[Service]\nType=oneshot\nExecStart=/usr/bin/systemctl poweroff\n' >"$build/e2e-end.service"
  printf '%s\n' "$DAEMON_JSON" >"$build/daemon.json"
  # what would reach for the hardware, the consoles or the kernel of the machine under the container never starts
  local masked=(getty@.service serial-getty@.service getty-static.service console-getty.service
    container-getty@.service autovt@.service getty.target systemd-vconsole-setup.service systemd-sysctl.service
    systemd-udevd.service systemd-udevd-control.socket systemd-udevd-kernel.socket systemd-udevd-varlink.socket
    systemd-udev-trigger.service systemd-modules-load.service modprobe@.service systemd-logind.service
    systemd-logind-varlink.socket sys-kernel-debug.mount sys-kernel-tracing.mount sys-kernel-config.mount)
  # unzip is what the nightly backups ask of a server
  cat >"$build/Dockerfile" <<DOCKERFILE
FROM $SERVER_IMAGE
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends systemd unzip \\
  && rm -rf /var/lib/apt/lists/*
RUN for unit in ${masked[*]}; do ln -sfn /dev/null "/etc/systemd/system/\$unit" || exit 1; done
RUN for unit in ${masked[*]}; do [ "\$(readlink "/etc/systemd/system/\$unit")" = /dev/null ] || exit 1; done
COPY daemon.json /etc/docker/daemon.json
COPY e2e-end.timer e2e-end.service /etc/systemd/system/
RUN systemctl enable e2e-end.timer
CMD ["/lib/systemd/systemd"]
DOCKERFILE
  SYSTEMD_IMAGE="tejente-e2e-systemd:$RUN"
  docker build --quiet --tag "$SYSTEMD_IMAGE" "$build" >/dev/null
  start_server "$SYSTEMD_IMAGE" --cgroupns=private --tmpfs /run --tmpfs /run/lock "$@"
  local attempt state
  # degraded: it finished starting and some unit failed, which a container may; the timers are what is needed
  for attempt in $(seq 60); do
    state="$(server systemctl is-system-running 2>/dev/null || true)"
    case "$state" in running | degraded) break ;; esac
    [ "$attempt" -lt 60 ] || fail "systemd did not start in the server: $state"
    sleep 1
  done
  [ "$state" = running ] || server systemctl --no-pager --failed
  server systemctl is-active timers.target >/dev/null || fail "the timers of the server are not active"
  ok "systemd is running in the server"
}

# a script as the first process, with no systemd
init_server() {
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
echo "$1" >/etc/docker/daemon.json
# it ends by itself if the test is killed without cleaning up
exec sleep 3600
INIT
  start_server "$SERVER_IMAGE" --volume "$WORK/init.sh:/init.sh:ro" "$@" -- sh /init.sh "$DAEMON_JSON"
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

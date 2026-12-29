#!/usr/bin/env bash
# The plans of the product's queries with a large network (SPRINT-156, docs/PERFORMANCE.md).
#
#   scripts/bench_queries.sh [--size full|small] [--out DIR] [--database NAME_bench]
#
# Starts a Postgres of its own in a container with limits, fills it, explains what the read operations send,
# writes report.txt and report.json (default: _build/bench/<UTC time>/) and removes the container and its
# data, also when it fails or is interrupted. It uses the Docker engine that is already running: it never
# starts, stops or configures one, and touches no container but the one it creates.
set -euo pipefail

# the limits, all of them here
IMAGE=pgvector/pgvector:pg17
CPUS=2
MEMORY=2g
MEMORY_SWAP=2g
SHARED_BUFFERS=512MB
MAINTENANCE_WORK_MEM=256MB
MAX_CONNECTIONS=10
TIME_LIMIT=900
MIN_FREE_GB=10
ELIXIR_SCHEDULERS=4
NICE=15

SIZE=full
DATABASE=tejente_bench
OUT=

die() { echo "bench: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --size) SIZE="${2:?--size needs full or small}"; shift 2 ;;
    --out) OUT="${2:?--out needs a folder}"; shift 2 ;;
    --database) DATABASE="${2:?--database needs a name}"; shift 2 ;;
    *) die "unknown argument $1 (--size full|small, --out DIR, --database NAME)" ;;
  esac
done
case "$SIZE" in full | small) ;; *) die "unknown size $SIZE (full or small)" ;; esac
[[ "$DATABASE" =~ ^[a-z0-9_]+_bench$ ]] ||
  die "refused: the database \"$DATABASE\" is not a benchmark database (its name ends in _bench); nothing was started"

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"

# --- before anything is created: an engine that answers, and room --------------
command -v docker >/dev/null || die "docker is not installed; nothing was started"
docker version --format '{{.Server.Version}}' >/dev/null 2>&1 &
probe=$!
for _ in $(seq 40); do kill -0 "$probe" 2>/dev/null || break; sleep 0.5; done
kill "$probe" 2>/dev/null || true
wait "$probe" 2>/dev/null ||
  die "no Docker engine answers (${DOCKER_HOST:-the current docker context}); nothing was started. Start Docker Desktop or OrbStack and run it again."

free_gb() { df -Pk "$PROJECT" | awk 'NR == 2 { printf "%d", $4 / 1048576 }'; }
FREE_BEFORE="$(free_gb)"
[ "$FREE_BEFORE" -ge "$MIN_FREE_GB" ] ||
  die "only ${FREE_BEFORE} GB of free disk, $MIN_FREE_GB are needed; nothing was started"

OUT="${OUT:-$PROJECT/_build/bench/$(date -u +%Y%m%dT%H%M%SZ)}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
LOG="$OUT/run.log"
: >"$LOG"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tejente-bench.XXXXXX")"
NAME="tejente-bench-$$-$RANDOM"

say() { echo "bench: $*" | tee -a "$LOG"; }

# --- cleaning: whatever ends the script ----------------------------------------
# Every command that may take time runs in a process group of its own and is waited for, so that a signal (Ctrl-C
# or the time limit) is handled at once, also when the command hangs. Job control is on only to start them:
# left on, bash 3.2 gives the terminal to each foreground command and Ctrl-C never reaches the script.
CHILD=
SAMPLER=
WATCHDOG=
# set once `docker create` was sent, and while it runs: the engine may have the container without us its id
CREATE_SENT=
CREATING=

# ends the process group $1 and waits until none of it is left
end_group() {
  [ -n "$1" ] || return 0
  kill -TERM -- "-$1" 2>/dev/null || return 0
  for _ in $(seq 100); do kill -0 -- "-$1" 2>/dev/null || return 0; sleep 0.1; done
  kill -KILL -- "-$1" 2>/dev/null || true
}

# within SECONDS COMMAND...: for the cleanup, where signals are ignored; one that hangs is killed
within() {
  local limit="$1" pid guard status=0
  shift
  "$@" &
  pid=$!
  set -m
  (sleep "$limit" && kill -KILL "$pid") >/dev/null 2>&1 &
  guard=$!
  set +m
  wait "$pid" || status=$?
  kill -KILL -- "-$guard" 2>/dev/null
  wait "$guard" 2>/dev/null
  return "$status"
}

remove_container() {
  [ -n "$CREATE_SENT" ] || return 0
  local id
  id="$(cat "$WORK/cid" 2>/dev/null)"
  if [ -z "$id" ]; then
    # no id was written: look for this run's own name and label, and nothing else
    within 30 docker ps -aq --no-trunc --filter "name=^/${NAME}\$" --filter label=tejente.bench=1 >"$WORK/found" || {
      say "COULD NOT ASK the engine for the container $NAME: if it exists, docker rm -f -v $NAME"
      return 1
    }
    id="$(cat "$WORK/found")"
    [ -n "$id" ] || return 0
  fi
  # -v takes the anonymous volume of its data with it
  within 60 docker rm -f -v "$id" >/dev/null 2>&1 || {
    say "COULD NOT REMOVE the container $id: docker rm -f -v it by hand"
    return 1
  }
  say "removed the container $NAME and its data"
}

cleanup() {
  status=$?
  trap - EXIT
  trap '' INT TERM HUP
  set +e
  # `docker create` is not signalled: it is left to write the id of what it made
  if [ -n "$CREATING" ] && [ -n "$CHILD" ]; then
    for _ in $(seq 60); do kill -0 "$CHILD" 2>/dev/null || break; sleep 0.5; done
  fi
  end_group "$CHILD"
  end_group "$SAMPLER"
  end_group "$WATCHDOG"
  wait 2>/dev/null
  remove_container || status=1
  rm -rf "$WORK"
  exit "$status"
}
trap cleanup EXIT
trap 'say "interrupted"; exit 130' INT
trap '[ -e "$WORK/over" ] && say "the limit of $TIME_LIMIT s is over"; say "terminated"; exit 143' TERM HUP

set -m
(sleep "$TIME_LIMIT" && touch "$WORK/over" && kill -TERM $$) >/dev/null 2>&1 &
WATCHDOG=$!
set +m

# ask COMMAND...: runs it, waited for, with what it prints in $WORK/out
ask() {
  set -m
  "$@" >"$WORK/out" 2>>"$LOG" &
  CHILD=$!
  set +m
  local status=0
  wait "$CHILD" || status=$?
  CHILD=
  return "$status"
}
# run COMMAND...: the same, and what it prints goes to the log
run() {
  local status=0
  ask "$@" || status=$?
  cat "$WORK/out" >>"$LOG"
  return "$status"
}

# --- the Elixir side, outside the container -------------------------------------
export MIX_ENV=test TEJENTE_TEST_S3=off ELIXIR_ERL_OPTIONS="+S $ELIXIR_SCHEDULERS:$ELIXIR_SCHEDULERS"
unset OPENROUTER_API_KEY
cd "$PROJECT"

say "compiling (output in $LOG)"
run nice -n "$NICE" mix compile || die "the project does not compile: see $LOG"

# --- the container ----------------------------------------------------------------
ask docker image inspect "$IMAGE" || { say "pulling $IMAGE"; run docker pull "$IMAGE"; }

CREATE_SENT=1
CREATING=1
run docker create --cidfile "$WORK/cid" --name "$NAME" --label tejente.bench=1 \
  --cpus="$CPUS" --memory="$MEMORY" --memory-swap="$MEMORY_SWAP" \
  -e POSTGRES_PASSWORD=postgres -p 127.0.0.1::5432 "$IMAGE" postgres \
  -c shared_buffers="$SHARED_BUFFERS" -c maintenance_work_mem="$MAINTENANCE_WORK_MEM" \
  -c max_parallel_workers=0 -c max_parallel_workers_per_gather=0 -c max_parallel_maintenance_workers=0 \
  -c max_connections="$MAX_CONNECTIONS" || die "the container was not created: see $LOG"
CREATING=
CID="$(cat "$WORK/cid")"
run docker start "$CID" || die "the container did not start: see $LOG"
say "container $NAME (${CID:0:12})"

# the first start runs a server on the socket only: over TCP it is ready when the last one is
ready=
for _ in $(seq 120); do
  if ask docker exec "$CID" pg_isready -q -h 127.0.0.1 -U postgres; then ready=1; break; fi
  sleep 0.5
done
[ -n "$ready" ] || die "Postgres did not answer in the container"
ask docker port "$CID" 5432/tcp || die "the port of the container is not known: see $LOG"
PORT="$(head -1 "$WORK/out" | sed 's/.*://')"

ask docker inspect -f 'NanoCpus={{.HostConfig.NanoCpus}} Memory={{.HostConfig.Memory}} MemorySwap={{.HostConfig.MemorySwap}}
  Cmd={{join .Config.Cmd " "}}
  Ports={{json .NetworkSettings.Ports}}
  Mounts={{range .Mounts}}{{.Type}} {{.Destination}} {{end}}' "$CID" ||
  die "the container could not be inspected: see $LOG"
INSPECT="$(cat "$WORK/out")"
say "docker inspect: $INSPECT"

set -m
(
  while :; do
    docker stats --no-stream --format '{{.MemUsage}}' "$CID" 2>/dev/null | awk '{print "mem", $1}'
    docker exec "$CID" du -sk /var/lib/postgresql/data 2>/dev/null | awk '{print "disk", $1}'
    sleep 3
  done
) >"$WORK/samples" 2>/dev/null &
SAMPLER=$!
set +m

# --- measuring ------------------------------------------------------------------
say "seeding and measuring (size $SIZE) on 127.0.0.1:$PORT"
timer=()
if /usr/bin/time -l true >/dev/null 2>&1; then timer=(/usr/bin/time -l); fi
status=0
TEJENTE_BENCH_PORT="$PORT" TEJENTE_BENCH_VAULT="$WORK/vault" run ${timer[@]+"${timer[@]}"} nice -n "$NICE" mix run --no-start scripts/bench_queries.exs \
  --size "$SIZE" --database "$DATABASE" --out "$OUT" || status=$?
grep '^bench ' "$LOG" || true
[ "$status" -eq 0 ] || { tail -30 "$LOG" >&2; die "the measurement failed (status $status): see $LOG"; }

# --- what the run cost ----------------------------------------------------------
peak_memory="$(awk '$1 == "mem" { v = $2 + 0; if ($2 ~ /GiB/) v *= 1024; if ($2 ~ /KiB/) v /= 1024; if (v > m) m = v } END { printf "%d", m }' "$WORK/samples")"
peak_disk="$(awk '$1 == "disk" && $2 > d { d = $2 } END { printf "%d", d / 1024 }' "$WORK/samples")"
rss="$(awk '/maximum resident set size/ { printf "%d", $1 / 1048576 }' "$LOG")"
{
  echo
  echo "## The run"
  echo
  echo "- duration: ${SECONDS} s (limit $TIME_LIMIT s)"
  echo "- highest memory of the container: ${peak_memory} MiB (limit $MEMORY, no swap); of Elixir: ${rss:-?} MB"
  echo "- highest size of the data of the container: ${peak_disk} MB; free disk before: ${FREE_BEFORE} GB, now: $(free_gb) GB"
  echo "- limits: --cpus=$CPUS --memory=$MEMORY --memory-swap=$MEMORY_SWAP, shared_buffers=$SHARED_BUFFERS, maintenance_work_mem=$MAINTENANCE_WORK_MEM, max_connections=$MAX_CONNECTIONS, no parallel workers"
  echo "- docker inspect: $INSPECT"
} >>"$OUT/report.txt"
sed -n '/^## The run/,$p' "$OUT/report.txt" | tee -a "$LOG"
say "report: $OUT/report.txt (summary), $OUT/report.json (every query with its plan)"

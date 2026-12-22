#!/usr/bin/env bash
# Definition of done of an elixir-hexagonal-ddd umbrella: every check, real output.
#   scripts/verify.sh [project_dir]
set -euo pipefail
PROJECT="$(cd "${1:-$(pwd)}" && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJECT"

step() { echo; echo "==> $*"; }

# AD7: the tests of the S3 vault are part of done: no S3 server is a failure, and they cannot be left out here.
unset TEJENTE_TEST_S3
S3_ENDPOINT="${TEJENTE_TEST_S3_ENDPOINT:-http://localhost:8333}"
if ! curl -fsS -o /dev/null --max-time 5 "$S3_ENDPOINT/healthz"; then
  echo "verify: FAILED: no S3 server answers at $S3_ENDPOINT (docker compose up -d s3)" >&2
  exit 1
fi

# One run per machine: two at once would share the partition databases and pass Postgres' 100 connections.
LOCK=/tmp/tejente-verify.lock
until mkdir "$LOCK" 2>/dev/null; do
  owner="$(cat "$LOCK/pid" 2>/dev/null || true)"
  if [ -n "$owner" ] && ! kill -0 "$owner" 2>/dev/null; then rm -rf "$LOCK"; continue; fi
  echo "waiting for another verify.sh (pid ${owner:-unknown}); if none is running: rm -rf $LOCK"
  sleep 5
done
echo $$ >"$LOCK/pid"
LOGS="$(mktemp -d)"
killtree() { local c; for c in $(pgrep -P "$1"); do killtree "$c"; done; kill "$1" 2>/dev/null || true; }
cleanup() { local p; for p in $(jobs -p); do killtree "$p"; done; rm -rf "$LOGS" "$LOCK"; }
trap cleanup EXIT
trap 'exit 130' INT TERM

check_format() {
  step "mix format --check-formatted (root and every app)"
  mix format --check-formatted
  # the root formatter does not reach the apps' lib/ and test/: check each app too (CI does)
  for app in apps/*/; do (cd "$app" && mix format --check-formatted); done
}

check_credo() { step "mix credo --strict"; mix credo --strict; }

# gettext.check recompiles everything: in its own build directory so it does not touch the others'
check_gettext() {
  step "mix gettext.check (texts extracted, merged and translated)"
  MIX_BUILD_PATH="$PROJECT/_build/gettext" mix gettext.check
}

check_boundaries() { step "verify_boundaries.sh"; "$HERE/verify_boundaries.sh" "$PROJECT"; }

# The web tests are almost all synchronous, so they are split in WEB_PARTITIONS processes, each with its
# own database (rebuilt every run: another branch may have left other migrations in it). The other apps
# run afterwards: at the same time they would not fit in Postgres' connections.
WEB=tejente_web
# How many processes comes from the connection budget (ADR-075, the rule CI also follows): as many as fit in
# TEJENTE_DB_MAX_CONNECTIONS (default 100, the one of Postgres). WEB_PARTITIONS asks for another number, refused
# if it does not fit: WEB_PARTITIONS=1 scripts/verify.sh, or TEJENTE_DB_MAX_CONNECTIONS=300 WEB_PARTITIONS=4.
WEB_PARTITIONS="$(elixir -r apps/tejente_shared/lib/tejente/shared/pool_budget.ex "$HERE/test_partitions.exs" ${WEB_PARTITIONS:-})"
check_tests() {
  step "mix test --include outbox_e2e ($WEB in $WEB_PARTITIONS partitions, then the other apps)"
  export MIX_ENV=test
  mix compile
  local i pids="" failed=0 others=""
  for i in $(seq "$WEB_PARTITIONS"); do
    TEST_DB_SUFFIX=_verify MIX_TEST_PARTITION=$i mix do ecto.drop --quiet --force-drop + ecto.create --quiet + ecto.migrate --quiet
  done
  for i in $(seq "$WEB_PARTITIONS"); do
    TEST_DB_SUFFIX=_verify MIX_TEST_PARTITION=$i mix do --app "$WEB" test --include outbox_e2e \
      --partitions "$WEB_PARTITIONS" >"$LOGS/partition$i" 2>&1 &
    pids="$pids $!"
  done
  i=0
  for pid in $pids; do
    i=$((i + 1))
    wait "$pid" || failed=1
    echo; echo "--- $WEB partition $i/$WEB_PARTITIONS"; cat "$LOGS/partition$i"
  done
  for app in apps/*/; do
    app="$(basename "$app")"
    [ "$app" = "$WEB" ] || others="$others --app $app"
  done
  mix do ecto.create --quiet + ecto.migrate --quiet
  # shellcheck disable=SC2086
  mix do $others test --include outbox_e2e || failed=1
  return $failed
}

step "mix compile --force --warnings-as-errors"; mix compile --force --warnings-as-errors

# independent checks run at the same time; their output is printed in order once each one ends
CHECKS="format credo gettext boundaries tests"
echo; echo "running at the same time: $CHECKS"
pids=""
for check in $CHECKS; do
  (
    start=$SECONDS
    # a subshell of its own keeps `set -e` in force inside the check
    set +e; (set -e; "check_$check"); status=$?
    echo "($check: $((SECONDS - start))s)"
    exit $status
  ) >"$LOGS/$check" 2>&1 &
  pids="$pids $!"
done
failed=""
set -- $CHECKS
for pid in $pids; do
  wait "$pid" || failed="$failed $1"
  cat "$LOGS/$1"
  shift
done
if [ -n "$failed" ]; then echo; echo "verify: FAILED:$failed"; exit 1; fi

step "mix ddd.check_migrations";               MIX_ENV=test mix ddd.check_migrations
# CI runs this too: a migration that cannot roll back (e.g. flush() inside change) only shows up here
step "migrations roll back and apply again";     MIX_ENV=test mix ecto.rollback --all && MIX_ENV=test mix ecto.migrate
echo; echo "verify: all green (${SECONDS}s)"

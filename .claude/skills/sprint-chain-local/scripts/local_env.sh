#!/usr/bin/env bash
# The throwaway Postgres of a local chain: no Docker, its own data folder, on the port of config/{dev,test}.exs.
#
#   local_env.sh start DIR     create the cluster in DIR if there is none, and start it
#   local_env.sh status DIR
#   local_env.sh stop DIR      stop it and keep its data
#   local_env.sh destroy DIR   stop it and delete DIR
#
# DIR must be a full path outside the repository. It only starts, stops or deletes clusters it created (they have a
# mark), and never touches whatever else listens on the port.
set -euo pipefail

PORT=5436
MARK=.sprint-chain-local
# the app and several test partitions at once: with the default 100 they run out
MAX_CONNECTIONS=300
# without a UTF-8 locale Postgres stops on macOS ("became multithreaded during startup")
export LC_ALL=en_US.UTF-8

die() { echo "error: $*" >&2; exit 1; }

find_bin() {
  local dir
  for dir in "${PG_BIN:-}" "$(brew --prefix postgresql@17 2>/dev/null || true)/bin" /usr/lib/postgresql/17/bin; do
    if [ -n "$dir" ] && [ -x "$dir/pg_ctl" ]; then echo "$dir"; return; fi
  done
  die "Postgres 17 was not found: install it or set PG_BIN to its bin folder"
}

[ $# -eq 2 ] || { sed -n '2,10p' "$0"; exit 2; }
command=$1
dir=$2
case "$dir" in /*) ;; *) die "DIR must be a full path" ;; esac
data="$dir/data"

running() { "$BIN/pg_ctl" -D "$data" status >/dev/null 2>&1; }
owned() { [ -f "$dir/$MARK" ]; }
stop() { if running; then "$BIN/pg_ctl" -D "$data" -m fast -w stop >/dev/null; fi; }

BIN=$(find_bin)

case "$command" in
  start)
    if owned && running; then echo "already running on $PORT"; exit 0; fi
    if (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then
      die "port $PORT is taken by something else: it is not stopped here, ask the user"
    fi
    [ -f "$("$BIN/pg_config" --sharedir)/extension/vector.control" ] ||
      die "this Postgres has no pgvector"
    if ! owned; then
      if [ -d "$dir" ] && [ -n "$(ls -A "$dir")" ]; then die "$dir is not empty and is not mine"; fi
      mkdir -p "$dir"
      touch "$dir/$MARK"
    fi
    # local connections only, and no data to keep: no password is checked
    [ -f "$data/PG_VERSION" ] || "$BIN/initdb" -D "$data" -U postgres --auth=trust -E UTF8 >"$dir/initdb.log"
    options="-p $PORT -c listen_addresses=localhost -c unix_socket_directories=''"
    options="$options -c max_connections=$MAX_CONNECTIONS -c fsync=off"
    "$BIN/pg_ctl" -D "$data" -l "$dir/postgres.log" -w start -o "$options" >/dev/null || { tail -5 "$dir/postgres.log" >&2; die "Postgres did not start"; }
    echo "running on $PORT, data in $data"
    ;;
  status)
    if owned && running; then echo "running on $PORT"; else echo "stopped"; fi
    ;;
  stop)
    owned || die "$dir was not created by this script"
    stop
    echo "stopped"
    ;;
  destroy)
    owned || die "$dir was not created by this script"
    stop
    rm -rf "$dir"
    echo "deleted $dir"
    ;;
  *) die "unknown command $command" ;;
esac

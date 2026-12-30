# shellcheck shell=bash
# Stand-ins for the servers of the tests of `tejente-fleet create`, `ssh` and `list`. Sourced by fleet_test.sh,
# which has test_helpers.sh, WORK, BIN and SECRETS.
#
# `ssh` and `ssh-keyscan` are replaced on the computer of the test. A "server" is a directory: the script that
# arrives on the standard input of ssh runs there for real, with its own PATH, home of Tejente and TMPDIR, and
# every program it runs records its arguments in <server>/argv. The release is made of a stand-in of install.sh
# and of `tejente`. Nothing reaches a network.
# The code of the stand-ins is literal on purpose.
# shellcheck disable=SC2016

SSH_BIN="$WORK/ssh_bin"
HOSTS="$WORK/hosts"
mkdir -p "$SSH_BIN" "$HOSTS"

printf '#!/bin/sh\nhosts="%s"\nargv="%s"\ngnu="%s"\n' "$HOSTS" "$ARGV" "${FLEET_TEST_SERVER_PATH:-}" >"$SSH_BIN/ssh"
cat >>"$SSH_BIN/ssh" <<'STUB'
printf 'ssh %s\n' "$*" >>"$argv"
port=22 login="" known="" strict=""
while [ $# -gt 0 ]; do
  case "$1" in
    -F | -i) shift 2 ;;
    -p) port="$2"; shift 2 ;;
    -l) login="$2"; shift 2 ;;
    -o)
      case "$2" in
        UserKnownHostsFile=*) known="${2#*=}"; known="${known#\"}"; known="${known%\"}" ;;
        StrictHostKeyChecking=*) strict="${2#*=}" ;;
      esac
      shift 2
      ;;
    --) shift; break ;;
    -*) shift ;;
    *) break ;;
  esac
done
host="$1"
shift
command="$*"
refuse() { echo "ssh: connect to host $host port $port: Connection refused" >&2; exit 255; }
[ -f "$hosts/${host}_$port" ] || refuse
server="$(cat "$hosts/${host}_$port")"
[ ! -f "$server/state/down" ] || refuse
[ ! -f "$server/state/hang" ] || exec sleep 100
[ ! -f "$server/state/banner" ] || printf 'banner \033]0;taken\007\033[2Jof the server\n' >&2
# an answer that never stops
[ ! -f "$server/state/flood" ] || exec tr '\000' 'x' </dev/zero
[ "$strict" = yes ] || { echo "the stand-in: no StrictHostKeyChecking=yes" >&2; exit 255; }
if ! grep -qF -- "$(cut -d' ' -f2 "$server/state/hostkey.pub")" "$known" 2>/dev/null; then
  echo "@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @" >&2
  echo "Host key verification failed." >&2
  exit 255
fi
[ -n "$command" ] || { echo "SESSION $login@$host"; exit 0; }
case "$command" in
  'sh -s') as="$login" ;;
  'sudo -n sh -s')
    [ -f "$server/state/sudo" ] || { echo "sudo: a password is required" >&2; exit 1; }
    as=root
    ;;
  true) exit 0 ;;
  'sh -c '*) as="$login" run="$command" ;;
  'sudo -n sh -c '*)
    [ -f "$server/state/sudo" ] || { echo "sudo: a password is required" >&2; exit 1; }
    as=root run="${command#sudo -n }"
    ;;
  *) echo "the stand-in does not take the command: $command" >&2; exit 2 ;;
esac
if [ -z "${run:-}" ]; then cat >"$server/script"; else printf '%s\n' "$run" >"$server/script"; fi
phase="$(sed -n "s/^\(sh -c '\)\{0,1\}# phase: //p" "$server/script" | head -n 1)"
echo "$phase $as" >>"$server/state/phases"
cut=""
[ ! -f "$server/state/cut_$phase" ] || cut="$(cat "$server/state/cut_$phase")"
if [ "$cut" = before ]; then echo "Connection to $host closed by remote host." >&2; exit 255; fi
if [ "$cut" = half ]; then
  # the connection goes while the script is being sent
  head -n "$(($(wc -l <"$server/script") / 2))" "$server/script" >"$server/half"
  mv "$server/half" "$server/script"
fi
status=0
path="$server/bin:${gnu:+$gnu:}/usr/bin:/bin"
# a server where Docker is not installed: nothing of this machine may answer in its place
[ ! -f "$server/state/nodocker" ] || path="$server/bin"
# the scripts that are a command read their data from the input of ssh
in_server() {
  env -i PATH="$path" HOME="$server" TMPDIR="$server/tmp" SERVER="$server" AS="$as" \
    TEJENTE_HOME="$server/opt" TEJENTE_BIN_DIR="$server/usr" TEJENTE_ETC="$server/etc" \
    TEJENTE_DOCKER_VOLUMES="$server/docker/volumes" "$@"
}
if [ -z "${run:-}" ]; then
  in_server sh -s <"$server/script" || status=$?
elif [ "$cut" = half ]; then
  # the connection goes while the data is being sent
  cut=""
  head -c 1000 | in_server sh -c "$run" || status=$?
  cut=half
else
  in_server sh -c "$run" || status=$?
fi
if [ -n "$cut" ]; then echo "Connection to $host closed by remote host." >&2; exit 255; fi
exit "$status"
STUB
printf '#!/bin/sh\nhosts="%s"\nargv="%s"\n' "$HOSTS" "$ARGV" >"$SSH_BIN/ssh-keyscan"
cat >>"$SSH_BIN/ssh-keyscan" <<'STUB'
printf 'ssh-keyscan %s\n' "$*" >>"$argv"
port=22
while [ $# -gt 1 ]; do
  case "$1" in -p) port="$2"; shift ;; -T | -t) shift ;; esac
  shift
done
[ -f "$hosts/${1}_$port" ] || exit 1
server="$(cat "$hosts/${1}_$port")"
[ ! -f "$server/state/down" ] || exit 1
printf '[%s]:%s %s\n' "$1" "$port" "$(cut -d' ' -f1,2 "$server/state/hostkey.pub")"
STUB
chmod +x "$SSH_BIN/ssh" "$SSH_BIN/ssh-keyscan"
shim "$SSH_BIN" ssh-keygen

# ── The files of a release ──────────────────────────────────────────────────────────────────────

# make_release <directory>
make_release() {
  mkdir -p "$1"
  echo 'services: {}' >"$1/docker-compose.yml"
  echo ':80' >"$1/Caddyfile"
  echo 'TEJENTE_IMAGE=example.invalid/tejente' >"$1/env.example"
  cat >"$1/install.sh" <<'STUB'
#!/bin/sh
set -eu
TEJENTE_RELEASE="v9.9.9"
echo "install $*" >>"$SERVER/state/calls"
[ ! -f "$SERVER/state/noisy" ] || printf 'step \033[31mred\033[0m\007 done\rprogress\n'
[ "$1 $2" = "--unattended --from" ] || exit 2
[ ! -f "$SERVER/state/fail_install" ] || { echo "install: it fails here" >&2; exit 1; }
for file in docker-compose.yml Caddyfile env.example tejente SHA256SUMS; do [ -f "$3/$file" ] || exit 3; done
mkdir -p "$TEJENTE_HOME" "$TEJENTE_BIN_DIR"
cp "$3/docker-compose.yml" "$TEJENTE_HOME/"
cp "$3/tejente" "$TEJENTE_BIN_DIR/tejente"
chmod 755 "$TEJENTE_BIN_DIR/tejente"
if [ ! -f "$TEJENTE_HOME/.env" ]; then
  {
    printf "%s='%s'\n" TEJENTE_PUBLIC_URL "$TEJENTE_PUBLIC_URL"
    printf "%s='%s'\n" TEJENTE_ADMIN_EMAIL "$TEJENTE_ADMIN_EMAIL"
    printf "%s='%s'\n" TEJENTE_ADMIN_PASSWORD "$TEJENTE_ADMIN_PASSWORD"
    printf "%s='%s'\n" OPENROUTER_API_KEY "$OPENROUTER_API_KEY"
    printf 'SECRET_KEY_BASE=%s\n' "$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
  } >"$TEJENTE_HOME/.env"
  cp "$TEJENTE_HOME/.env" "$SERVER/state/first_env"
  echo once >>"$SERVER/state/installs"
fi
[ ! -f "$SERVER/state/fail_start" ] || { echo "tejente: the services are not healthy" >&2; exit 1; }
echo "Tejente is running."
STUB
  cat >"$1/tejente" <<'STUB'
#!/bin/sh
set -eu
echo "tejente $*" >>"$SERVER/state/calls"
case "$*" in
  "backup-schedule set --stdin")
    [ -f "$SERVER/state/systemd" ] || {
      cat >/dev/null
      echo "tejente: this server does not run systemd, so nothing was scheduled." >&2
      exit 1
    }
    cat >"$TEJENTE_HOME/backup.conf"
    [ ! -f "$SERVER/state/noisy" ] || printf 'scheduled \033]52;c;eA==\007 end\n' >&2
    ;;
  start) rm -f "$SERVER/state/stopped" ;;
  backup-run)
    [ ! -f "$SERVER/state/stopped" ] || echo "backup with the application stopped" >>"$SERVER/state/calls"
    [ ! -f "$SERVER/state/fail_backup" ] || { echo "tejente: the backup was not sent everywhere" >&2; exit 1; }
    recipient="$(sed -n "s/^BACKUP_AGE_RECIPIENT='\(.*\)'\$/\1/p" "$TEJENTE_HOME/backup.conf")"
    # a real backup: what `tejente` puts in one, encrypted with the real age
    work="$(mktemp -d)"
    cd "$work"
    printf 'PGDMP %s\n' "$(cat "$SERVER/state/data" 2>/dev/null || echo "PLAINDATA of $SERVER")" >database.dump
    mkdir vault
    echo "PLAINDATA document" >vault/document
    tar -C vault -cf vault.tar .
    cp "$TEJENTE_HOME/.env" env 2>/dev/null || echo 'SECRET_KEY_BASE=none' >env
    version="$(cat "$SERVER/state/version" 2>/dev/null || echo v9.9.9)"
    printf 'format=1\ncreated=%s\nimage=x\nversion=%s\nvault_backend=disk\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$version" >manifest
    sha256sum database.dump env manifest vault.tar >SHA256SUMS
    tar -cf backup.tar SHA256SUMS database.dump env manifest vault.tar
    # with a real store the date is that of now; without, fixed, so that two runs leave the same status
    made=2026-12-30T03:00:00Z stamp=20261230T030000Z
    [ ! -f "$SERVER/state/store" ] || made="$(date -u +%Y-%m-%dT%H:%M:%SZ)" stamp="$(date -u +%Y%m%dT%H%M%SZ)"
    name="tejente-backup-$(cat "$SERVER/state/stamp" 2>/dev/null || echo "$stamp").tar.age"
    "$(cat "$SERVER/state/age")" -r "$recipient" <backup.tar >"$SERVER/state/backup.age"
    # one that has the size and does not open
    [ ! -f "$SERVER/state/corrupt_backup" ] || { tr 'a' 'b' <"$SERVER/state/backup.age" >backup.tar; cp backup.tar "$SERVER/state/backup.age"; }
    cd /
    rm -rf "${work:?}"
    if [ -f "$SERVER/state/store" ]; then
      for n in 1 2 3; do
        bucket="$(sed -n "s/^BACKUP_${n}_BUCKET='\(.*\)'\$/\1/p" "$TEJENTE_HOME/backup.conf")"
        [ -n "$bucket" ] || continue
        place="$(cat "$SERVER/state/store")/$bucket/$(sed -n "s/^BACKUP_${n}_PREFIX='\(.*\)'\$/\1/p" "$TEJENTE_HOME/backup.conf")"
        mkdir -p "$place"
        cp "$SERVER/state/backup.age" "$place/$name"
      done
    fi
    printf 'date=%s\nresult=ok\nfile=%s\nsize=%s\nlast_ok=2026-12-30T03:00:00Z\n' "$made" \
      "$name" "$(($(wc -c <"$SERVER/state/backup.age")))" >"$TEJENTE_HOME/backup.status"
    echo "Backup sent."
    ;;
  "restore --yes "*)
    if [ -f "$SERVER/state/slow_restore" ]; then
      : >"$SERVER/state/in_restore"
      sleep 2
      echo "still restoring"
    fi
    work="$(mktemp -d "$TEJENTE_HOME/.restore.XXXXXX")"
    trap 'rm -rf "${work:?}"' EXIT
    tar -xf "$3" -C "$work"
    (cd "$work" && sha256sum -c SHA256SUMS >/dev/null)
    cmp -s "$TEJENTE_HOME/.env" "$work/env" || cp "$TEJENTE_HOME/.env" "$TEJENTE_HOME/.env.before-restore"
    echo since=now >"$TEJENTE_HOME/restore.unfinished"
    cp "$work/env" "$TEJENTE_HOME/.env"
    [ ! -f "$SERVER/state/fail_restore" ] || { echo "tejente: the database could not be loaded" >&2; exit 1; }
    cp "$work/database.dump" "$SERVER/state/restored_data"
    rm "$TEJENTE_HOME/restore.unfinished"
    echo once >>"$SERVER/state/restores"
    echo "Restored."
    ;;
  "config set TEJENTE_PUBLIC_URL "*)
    sed "s#^TEJENTE_PUBLIC_URL=.*#TEJENTE_PUBLIC_URL='$4'#" "$TEJENTE_HOME/.env" >"$TEJENTE_HOME/.env.new"
    mv "$TEJENTE_HOME/.env.new" "$TEJENTE_HOME/.env"
    ;;
  restart) rm -f "$SERVER/state/stopped" ;;
  stop)
    [ ! -f "$SERVER/state/fail_stop" ] || { echo "tejente: cannot stop" >&2; exit 1; }
    touch "$SERVER/state/stopped"
    ;;
  *) exit 2 ;;
esac
STUB
  (cd "$1" && sha256sum Caddyfile docker-compose.yml env.example install.sh tejente >SHA256SUMS)
}

# ── A server ────────────────────────────────────────────────────────────────────────────────────

# new_server <name> <address>: S is its directory. It runs no systemd until $S/state/systemd exists
new_server() {
  S="$WORK/servers/$1"
  mkdir -p "$S/state" "$S/bin" "$S/opt" "$S/usr" "$S/etc" "$S/tmp"
  TOOL_PATH_FROM="${FLEET_TEST_SERVER_PATH:+$FLEET_TEST_SERVER_PATH:}/usr/bin:/bin" tool_path "$S/bin"
  local host="${2%:*}" port=22
  case "$2" in *:*) port="${2##*:}" ;; esac
  [ "$host" != "$2" ] || host="$2"
  echo "$S" >"$HOSTS/${host}_$port"
  ssh-keygen -q -t ed25519 -N '' -C '' -f "$S/state/hostkey"
  echo "$WORK/age/age" >"$S/state/age"
  echo "$host" >"$S/state/ips"
  : >"$S/argv"
  printf '#!/bin/sh\n[ "${1:-}" != -u ] || { [ "$AS" = root ] && echo 0 || echo 1000; exit 0; }\nexec /usr/bin/id "$@"\n' \
    >"$S/bin/id"
  printf '#!/bin/sh\necho "sudo $*" >>"$SERVER/argv"\n[ -f "$SERVER/state/sudo" ] || exit 1\n' >"$S/bin/sudo"
  printf '#!/bin/sh\ncat "$SERVER/state/ips"\n' >"$S/bin/hostname"
  cat >"$S/bin/getent" <<'STUB'
#!/bin/sh
case "$2" in
  *[!0-9.]*) ;;
  *) [ "$1" != ahostsv4 ] || echo "$2 STREAM $2"; exit 0 ;;
esac
file="$SERVER/state/dns4_$2"
[ "$1" != ahostsv6 ] || file="$SERVER/state/dns6_$2"
[ -f "$file" ] || exit 2
while read -r address; do echo "$address STREAM $2"; done <"$file"
STUB
  cat >"$S/bin/docker" <<'STUB'
#!/bin/sh
case "$1" in
  volume) [ ! -f "$SERVER/state/volumes" ] || cat "$SERVER/state/volumes" ;;
  ps)
    [ ! -f "$SERVER/state/dockerdown" ] || { echo "Cannot connect to the Docker daemon" >&2; exit 1; }
    [ -f "$SERVER/state/stopped" ] || printf 'a\nb\nc\n'
    ;;
  inspect)
    echo "app healthy example.invalid/tejente:v9.9.9"
    echo "db healthy postgres:17"
    echo "caddy $([ -f "$SERVER/state/sick" ] && echo unhealthy || echo healthy) caddy:2"
    ;;
esac
STUB
  chmod +x "$S/bin/id" "$S/bin/sudo" "$S/bin/hostname" "$S/bin/getent" "$S/bin/docker"
}

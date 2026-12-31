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
port=22 login="" known="" strict="" identity="" forward="" batch="" auth="" reverse="" exit_on=""
while [ $# -gt 0 ]; do
  case "$1" in
    -i) identity="$2"; shift 2 ;;
    -L) forward="$2"; shift 2 ;;
    -R) reverse="$2"; shift 2 ;;
    -F) shift 2 ;;
    -p) port="$2"; shift 2 ;;
    -l) login="$2"; shift 2 ;;
    -o)
      case "$2" in
        UserKnownHostsFile=*) known="${2#*=}"; known="${known#\"}"; known="${known%\"}" ;;
        StrictHostKeyChecking=*) strict="${2#*=}" ;;
        BatchMode=*) batch="${2#*=}" ;;
        PreferredAuthentications=*) auth="${2#*=}" ;;
        ExitOnForwardFailure=*) exit_on="${2#*=}" ;;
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
# after its sshd is reloaded, a server may refuse some connections
if [ -s "$server/state/refuse" ]; then
  left="$(cat "$server/state/refuse")"
  if [ "$left" -gt 0 ]; then
    echo $((left - 1)) >"$server/state/refuse"
    echo "ssh: connect to host $host port $port: Connection refused" >&2
    exit 255
  fi
fi
# with many keys in the agent, sshd ends the connection before it asks a password
if [ -f "$server/state/too_many" ] && [ -z "$identity" ]; then
  case "$auth" in
    *publickey*)
      echo "Received disconnect from $host port $port:2: Too many authentication failures" >&2
      exit 255
      ;;
  esac
fi
# a server that takes only the keys of authorized_keys, and a password when it is asked for
if [ -f "$server/state/keys" ]; then
  blob=""
  [ -z "$identity" ] || [ ! -f "$identity.pub" ] || blob="$(cut -d' ' -f2 "$identity.pub")"
  if [ -n "$blob" ] && grep -v '^#' "$server/.ssh/authorized_keys" 2>/dev/null | grep -qF -- "$blob"; then
    :
  else
    case "$auth:$batch" in
      *password*:no) echo "ssh $login" >>"$server/state/passwords" ;;
      *) echo "$login@$host: Permission denied (publickey,password)." >&2; exit 255 ;;
    esac
  fi
fi
if [ -n "$forward" ]; then
  local_port="${forward#127.0.0.1:}"
  echo "$forward $identity" >>"$server/state/tunnels"
  exec "$(cat "$hosts/web")" "${local_port%%:*}" "$server/state"
fi
# a port of the server listened to for the computer, for as long as this connection lasts
if [ -n "$reverse" ]; then
  tunnel_port="${reverse#127.0.0.1:}" tunnel_port="${tunnel_port%%:*}"
  [ "$exit_on" = yes ] || { echo "the stand-in: -R with no ExitOnForwardFailure=yes" >&2; exit 255; }
  held="$(cat "$server/state/held" 2>/dev/null || true)"
  if [ -f "$server/state/no_forwarding" ] || [ -f "$server/state/port_taken" ] ||
    { [ -n "$held" ] && kill -0 "$held" 2>/dev/null; }; then
    echo "Error: remote port forwarding failed for listen port $tunnel_port" >&2
    exit 255
  fi
  # where the server listens: the loopback, or every address when its sshd has GatewayPorts
  listens=0100007F
  [ ! -f "$server/state/gateway_ports" ] || listens=00000000
  proc="$server/proc.$$"
  cp -R "$server/proc" "$proc"
  printf '   9: %s:%04X 00000000:0000 0A\n' "$listens" "$tunnel_port" >>"$proc/net/tcp"
  echo "$reverse $command" >>"$server/state/reverse"
  echo $$ >>"$server/state/tunnel_pids"
fi
[ -n "$command" ] || { echo "SESSION $login@$host"; exit 0; }
case "$command" in *'echo ready; exec cat >/dev/null')
  TEJENTE_PROC="${proc:-$server/proc}" sh -c "${command%echo ready; exec cat*}"
  echo $$ >"$server/state/held"
  echo ready
  exec cat >/dev/null
  ;;
esac
granted() {
  [ -f "$server/state/sudo" ] ||
    grep -qxF "$login ALL=(ALL) NOPASSWD: ALL" "$server/etc/sudoers.d/tejente-fleet" 2>/dev/null
}
case "$command" in
  'sh -s') as="$login" ;;
  'sudo -n sh -s')
    granted || { echo "sudo: a password is required" >&2; exit 1; }
    as=root
    ;;
  true) exit 0 ;;
  'sh -c '*) as="$login" run="$command" ;;
  'sudo -n sh -c '*)
    granted || { echo "sudo: a password is required" >&2; exit 1; }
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
  env -i PATH="$path" HOME="$server" TMPDIR="$server/tmp" SERVER="$server" AS="$as" LOGIN="$login" \
    TEJENTE_PROC="${proc:-$server/proc}" TEJENTE_RUN="$server/run" \
    TEJENTE_HOME="$server/opt" TEJENTE_BIN_DIR="$server/usr" TEJENTE_ETC="$server/etc" \
    TEJENTE_DOCKER_VOLUMES="$server/docker/volumes" TUNNEL="$reverse" "$@"
}
if [ "$cut" = lost ]; then
  # the connection goes while the script runs, which goes on: what it writes fails
  in_server sh -s <"$server/script" 2>&1 | :
elif [ -z "${run:-}" ]; then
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
    [ -z "${RESEND_API_KEY:-}" ] || printf "%s='%s'\n" RESEND_API_KEY "$RESEND_API_KEY"
    [ -z "${TEJENTE_MAIL_FROM:-}" ] || printf "%s='%s'\n" TEJENTE_MAIL_FROM "$TEJENTE_MAIL_FROM"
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
    if [ -f "$SERVER/state/slow_backup" ]; then
      : >"$SERVER/state/in_backup"
      sleep 20
    fi
    # a store at 127.0.0.1 is on the computer: reached only through a tunnel of this connection or one held open
    for port in $(sed -n "s#^BACKUP_[0-9]_ENDPOINT='http://127.0.0.1:\([0-9]*\)'\$#\1#p" "$TEJENTE_HOME/backup.conf"); do
      held="$(cat "$SERVER/state/held" 2>/dev/null || true)"
      [ "${TUNNEL:-}" = "127.0.0.1:$port:127.0.0.1:$port" ] || { [ -n "$held" ] && kill -0 "$held" 2>/dev/null; } ||
        { echo "tejente: 127.0.0.1:$port: connection refused" >&2; exit 1; }
    done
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
  restart)
    [ ! -f "$SERVER/state/fail_restart" ] || { echo "tejente: the services did not get healthy" >&2; exit 1; }
    rm -f "$SERVER/state/stopped"
    ;;
  "config set OPENROUTER_API_KEY --stdin")
    IFS= read -r key || [ -n "$key" ] || exit 1
    { grep -v '^OPENROUTER_API_KEY=' "$TEJENTE_HOME/.env"; printf "OPENROUTER_API_KEY='%s'\n" "$key"; } >"$TEJENTE_HOME/.env.new"
    mv "$TEJENTE_HOME/.env.new" "$TEJENTE_HOME/.env"
    echo "OPENROUTER_API_KEY is set."
    ;;
  "config show" | "config set RESEND_API_KEY "* | "config set TEJENTE_MAIL_FROM "*)
    if { [ "$*" = "config set RESEND_API_KEY --stdin" ] && [ -f "$SERVER/state/fail_mail_key" ]; } ||
      { [ "${3:-}" = TEJENTE_MAIL_FROM ] && [ -f "$SERVER/state/fail_mail_from" ]; }; then
      cat >/dev/null
      # what fails after it fails too: the undo of the sender
      [ ! -f "$SERVER/state/fail_undo" ] || touch "$SERVER/state/fail_mail_from"
      echo "tejente: it fails here" >&2
      exit 1
    fi
    # another tejente, which holds the lock as this one comes and writes .env meanwhile
    if [ -f "$SERVER/state/locked_at" ] && [ "${3:-}" = "$(cat "$SERVER/state/locked_at")" ]; then
      rm "$SERVER/state/locked_at"
      exec 8>>"$TEJENTE_HOME/.lock"
      flock 8
      sed 's/^TEJENTE_TAG=.*/TEJENTE_TAG=v9.9.9-other/' "$TEJENTE_HOME/.env" >"$TEJENTE_HOME/.env.other"
      cat "$TEJENTE_HOME/.env.other" >"$TEJENTE_HOME/.env"
      rm "$TEJENTE_HOME/.env.other"
      TEJENTE_LOCK_SECONDS=1 sh "$SERVER/state/tejente.real" "$@" 8>&-
      exit
    fi
    r_status=0
    sh "$SERVER/state/tejente.real" "$@" || r_status=$?
    # the connection, or a person, ends the script that runs this
    if [ "$2" = set ] && [ -f "$SERVER/state/signal_mail" ]; then
      rm "$SERVER/state/signal_mail"
      kill -HUP "$PPID" 2>/dev/null
      kill -TERM "$PPID" 2>/dev/null
      sleep 1
    fi
    exit "$r_status"
    ;;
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
  cp "$FLEET_DIR/../tejente" "$S/state/tejente.real"
  echo "$host" >"$S/state/ips"
  : >"$S/argv"
  cat >"$S/bin/id" <<'STUB'
#!/bin/sh
case "${1:-}" in
  -u) [ "$AS" = root ] && echo 0 || echo 1000 ;;
  -un) [ "$AS" = root ] && echo root || echo "$LOGIN" ;;
  *) exec /usr/bin/id "$@" ;;
esac
STUB
  prepare_stubs "$S"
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

# what `prepare` looks at and changes in a server: an Ubuntu with memory, disk on LVM, free ports and systemd, where
# sudo asks a password of whoever is not in a file of sudoers. Its host key is also in etc/ssh, and a reload of
# sshd makes what is there the one it shows
prepare_stubs() { # <server>
  local s="$1"
  mkdir -p "$s/proc/net" "$s/run/systemd/system" "$s/etc/sudoers.d" "$s/etc/ssh"
  printf 'ID=ubuntu\n' >"$s/etc/os-release"
  printf 'MemTotal:        4000000 kB\n' >"$s/proc/meminfo"
  echo header >"$s/proc/net/tcp"
  echo header >"$s/proc/net/udp"
  cp "$s/state/hostkey" "$s/etc/ssh/ssh_host_ed25519_key"
  cp "$s/state/hostkey.pub" "$s/etc/ssh/ssh_host_ed25519_key.pub"
  # a server has a key of each type
  # one of each type for every server of the test: making an RSA key each time is slow
  [ -f "$WORK/spare_rsa" ] || {
    ssh-keygen -q -t ecdsa -N '' -C '' -f "$WORK/spare_ecdsa"
    ssh-keygen -q -t rsa -b 2048 -N '' -C '' -f "$WORK/spare_rsa"
  }
  cp "$WORK/spare_ecdsa" "$s/etc/ssh/ssh_host_ecdsa_key"
  cp "$WORK/spare_ecdsa.pub" "$s/etc/ssh/ssh_host_ecdsa_key.pub"
  cp "$WORK/spare_rsa" "$s/etc/ssh/ssh_host_rsa_key"
  cp "$WORK/spare_rsa.pub" "$s/etc/ssh/ssh_host_rsa_key.pub"
  cat >"$s/bin/sudo" <<'STUB'
#!/bin/sh
echo "sudo $*" >>"$SERVER/argv"
quiet=""
while :; do
  case "${1:-}" in -n) quiet=yes ;; -k) ;; *) break ;; esac
  shift
done
if [ "$AS" != root ] && [ ! -f "$SERVER/state/sudo" ] &&
  ! grep -qxF "$LOGIN ALL=(ALL) NOPASSWD: ALL" "$SERVER/etc/sudoers.d/tejente-fleet" 2>/dev/null; then
  [ -z "$quiet" ] || { echo "sudo: a password is required" >&2; exit 1; }
  echo "sudo $LOGIN" >>"$SERVER/state/passwords"
  [ ! -f "$SERVER/state/sudo_refuses" ] || { echo "$LOGIN is not in the sudoers file." >&2; exit 1; }
fi
AS=root exec "$@"
STUB
  cat >"$s/bin/su" <<'STUB'
#!/bin/sh
[ "$2 $3 $4" = "-s /bin/sh -c" ] || exit 2
[ ! -f "$SERVER/state/su_fails" ] || exit 1
LOGIN="$1" AS="$1" exec sh -c "$5"
STUB
  cat >"$s/bin/visudo" <<'STUB'
#!/bin/sh
case "$1" in
  -cf) [ ! -f "$SERVER/state/visudo_refuses" ] || exit 1 ;;
  -c) [ ! -f "$SERVER/state/visudo_refuses_all" ] || exit 1 ;;
  *) exit 2 ;;
esac
STUB
  cat >"$s/bin/df" <<'STUB'
#!/bin/sh
echo 'Filesystem 1024-blocks Used Available Capacity Mounted on'
echo "disk 100000000 1 $(cat "$SERVER/state/dfree" 2>/dev/null || echo 50000000) 1% $(cat "$SERVER/state/dmount" 2>/dev/null || echo /)"
STUB
  cat >"$s/bin/findmnt" <<'STUB'
#!/bin/sh
case "$3" in
  FSTYPE) cat "$SERVER/state/fstype" 2>/dev/null || echo ext4 ;;
  SOURCE) echo /dev/mapper/ubuntu--vg-ubuntu--lv ;;
esac
STUB
  # the stand-ins of LVM: nothing here ever reaches a device
  cat >"$s/bin/lvs" <<'STUB'
#!/bin/sh
echo "lvs $*" >>"$SERVER/state/lvm"
[ ! -f "$SERVER/state/no_lvm" ] || exit 5
echo "  ubuntu-vg"
STUB
  cat >"$s/bin/vgs" <<'STUB'
#!/bin/sh
echo "vgs $*" >>"$SERVER/state/lvm"
# as a server in Spanish, which writes the decimals after a comma
point=,
[ "${LC_ALL:-}" != C ] || point=.
echo "  $(cat "$SERVER/state/vgfree" 2>/dev/null || echo 0)${point}00"
STUB
  cat >"$s/bin/lvextend" <<'STUB'
#!/bin/sh
echo "lvextend $*" >>"$SERVER/state/lvm"
echo "$(($(cat "$SERVER/state/dfree") + $(cat "$SERVER/state/vgfree")))" >"$SERVER/state/dfree"
echo 0 >"$SERVER/state/vgfree"
STUB
  cat >"$s/bin/systemctl" <<'STUB'
#!/bin/sh
echo "systemctl $*" >>"$SERVER/state/calls"
case "$*" in "reload ssh")
  cp "$SERVER/etc/ssh/ssh_host_ed25519_key.pub" "$SERVER/state/hostkey.pub"
  [ ! -f "$SERVER/state/slow_reload" ] || echo 3 >"$SERVER/state/refuse"
  ;;
esac
STUB
  chmod +x "$s/bin/sudo" "$s/bin/su" "$s/bin/visudo" "$s/bin/df" "$s/bin/findmnt" "$s/bin/lvs" "$s/bin/vgs" \
    "$s/bin/lvextend" "$s/bin/systemctl"
}

# The web of a server at the other end of a tunnel: it takes the websocket from any port of localhost, or, when
# <state>/old_web is there, only from port 80, as the releases before FL7
cat >"$WORK/web.py" <<'WEB'
#!/usr/bin/python3 -I
import http.server, os, sys

port, state = int(sys.argv[1]), sys.argv[2]


class Web(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        status = 200
        if self.path.startswith("/live/websocket"):
            old = os.path.exists(os.path.join(state, "old_web"))
            status = 403 if old and self.headers["Origin"] != "http://localhost" else 101
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, *args):
        pass


try:
    server = http.server.ThreadingHTTPServer(("127.0.0.1", port), Web)
except OSError:
    sys.exit("bind [127.0.0.1]:%d: Address already in use" % port)
server.serve_forever()
WEB
chmod +x "$WORK/web.py"
echo "$WORK/web.py" >"$HOSTS/web"

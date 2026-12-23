#!/usr/bin/env bash
# Tests of deploy/install.sh with stand-ins for everything it would change or download: docker, curl, the package
# manager and /etc, /proc, the installation folder and the folder of the command are all under a temporary
# directory. Nothing of this machine is touched. deploy/install_e2e.sh is the real installation.
#   deploy/install_test.sh
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=test_helpers.sh
. "$DEPLOY_DIR/test_helpers.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
SHELL_UNDER_TEST="${SHELL_UNDER_TEST:-$(command -v dash || command -v sh)}"
BIN="$WORK/bin"
HOME_DIR="$WORK/opt/tejente"
COMMAND="$WORK/usr-local-bin/tejente"
ENV_FILE="$HOME_DIR/.env"
RELEASE="$WORK/release"
"$DEPLOY_DIR/release_assets.sh" v9.8.7 "$RELEASE"
BASE=https://github.com/tejente/tejente

stub() {
  local file="$BIN/$1"
  printf "#!/bin/sh\nstate='%s'\n" "$WORK" >"$file"
  cat >>"$file"
  chmod +x "$file"
}
tools() {
  rm -rf "${BIN:?}"
  tool_path "$BIN"
  rm -f "${BIN:?}/id" "${BIN:?}/uname" "${BIN:?}/df"
  stub id <<'STUB'
cat "$state/uid" 2>/dev/null || echo 0
STUB
  stub uname <<'STUB'
case "$1" in -s) cat "$state/kernel" 2>/dev/null || echo Linux ;; -m) cat "$state/machine" 2>/dev/null || echo x86_64 ;; esac
STUB
  stub df <<'STUB'
echo 'Filesystem 1024-blocks Used Available Capacity Mounted'
echo "disk 100000000 1 $(cat "$state/disk" 2>/dev/null || echo 50000000) 1% /"
STUB
  stub curl <<'STUB'
printf 'curl %s\n' "$*" >>"$state/calls"
url="" out="" head=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift ;;
    -w | --proto | --proto-redir) shift ;;
    -*I*) head=yes ;;
    -*) ;;
    *) url="$1" ;;
  esac
  shift
done
printf '%s\n' "$url" >>"$state/urls"
if [ -n "$head" ]; then printf '%s' "https://github.com/tejente/tejente/releases/tag/$(cat "$state/latest" 2>/dev/null || echo v9.8.7)"; exit 0; fi
case "$url" in
  https://download.docker.com/*) echo key >"$out" ;;
  https://github.com/tejente/tejente/releases/download/*)
    path="${url#https://github.com/tejente/tejente/releases/download/}"
    cp "$state/served/$path" "$out" 2>/dev/null || { echo 'curl: (22) 404' >&2; exit 22; } ;;
  *) echo "curl: unexpected $url" >&2; exit 2 ;;
esac
STUB
  stub dpkg <<'STUB'
echo amd64
STUB
  stub service <<'STUB'
printf 'service %s\n' "$*" >>"$state/calls"
STUB
  stub systemctl <<'STUB'
printf 'systemctl %s\n' "$*" >>"$state/calls"
STUB
  stub apt-get <<'STUB'
printf 'apt-get %s\n' "$*" >>"$state/calls"
case "$*" in *docker-ce*) cp "$state/docker.stub" "$state/bin/docker" ;; esac
STUB
  stub dnf <<'STUB'
printf 'dnf %s\n' "$*" >>"$state/calls"
case "$*" in *'install docker-ce'*) cp "$state/docker.stub" "$state/bin/docker" ;; esac
STUB
  docker_stub "$BIN" "$WORK"
  cp "$BIN/docker" "$WORK/docker.stub"
}
# a new server, with Docker unless `fresh no-docker`
fresh() {
  rm -rf "${WORK:?}/opt" "${WORK:?}/usr-local-bin" "${WORK:?}/etc" "${WORK:?}/proc" "${WORK:?}/served"
  rm -f "${WORK:?}"/{calls,urls,uid,kernel,machine,disk,latest,engine,compose_version,volumes,daemon_status}
  : >"$WORK/calls"
  : >"$WORK/urls"
  tools
  [ "${1:-}" != no-docker ] || rm -f "${BIN:?}/docker"
  mkdir -p "$WORK/etc/apt/sources.list.d" "$WORK/proc/net" "$WORK/served/v9.8.7"
  printf 'ID=debian\nVERSION_CODENAME=trixie\n' >"$WORK/etc/os-release"
  echo 'MemTotal:        4000000 kB' >"$WORK/proc/meminfo"
  echo '  sl  local_address rem_address   st' >"$WORK/proc/net/tcp"
  cp "$RELEASE"/* "$WORK/served/v9.8.7/"
}
UNATTENDED_ENV=(TEJENTE_PUBLIC_URL=http://localhost TEJENTE_ADMIN_EMAIL=owner@example.com
  TEJENTE_ADMIN_PASSWORD=unattended-password OPENROUTER_API_KEY=sk-or-test)
environment() {
  env -i PATH="$BIN" HOME="$WORK" TMPDIR="$WORK" TEJENTE_HOME="$HOME_DIR" TEJENTE_BIN_DIR="$WORK/usr-local-bin" \
    TEJENTE_ETC="$WORK/etc" TEJENTE_PROC="$WORK/proc" "$@"
}
# install <script> [arguments]: without a terminal; sets OUT and STATUS
install_with() {
  local script="$1"
  shift
  STATUS=0
  OUT="$(environment "${UNATTENDED_ENV[@]}" "$SHELL_UNDER_TEST" "$script" "$@" 2>&1 </dev/null)" || STATUS=$?
}
# on a terminal: answer <answers> <script> [arguments]
answer() {
  local answers="$1" script="$2"
  shift 2
  STATUS=0
  OUT="$(on_tty "$answers" env -i PATH="$BIN" HOME="$WORK" TMPDIR="$WORK" TEJENTE_HOME="$HOME_DIR" \
    TEJENTE_BIN_DIR="$WORK/usr-local-bin" TEJENTE_ETC="$WORK/etc" TEJENTE_PROC="$WORK/proc" \
    "$SHELL_UNDER_TEST" "$script" "$@" 2>&1)" || STATUS=$?
}
installed() {
  local found=""
  [ -e "$HOME_DIR/docker-compose.yml" ] && found=files
  [ -e "$COMMAND" ] && found="$found command"
  [ -e "$ENV_FILE" ] && found="$found env"
  echo "${found:-nothing}"
}

echo "== unattended, from a release"
fresh
install_with "$RELEASE/install.sh" --unattended
check "it succeeds" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "files, command and configuration are there" "$(installed)" "files command env"
check "the command can be run" "$(stat -c %a "$COMMAND" 2>/dev/null)" 755
check ".env is private" "$(stat -c %a "$ENV_FILE" 2>/dev/null)" 600
contains "the services are started" "$(cat "$WORK/calls")" "up --detach --wait"
check "a released installer asks nobody which release is the latest" "$(grep -c latest "$WORK/urls" || true)" 0
check "every file is of its release" "$(grep -vc "^$BASE/releases/download/v9.8.7/" "$WORK/urls" || true)" 0
check "over HTTPS only, and after redirects too" \
  "$(grep '^curl' "$WORK/calls" | grep -vc -- '--proto =https --proto-redir =https' || true)" 0
check "no temporary directory is left" "$(find "$WORK" -mindepth 1 -maxdepth 1 -name 'tmp.*' | wc -l)" 0

echo "== a second run"
cp "$ENV_FILE" "$WORK/first.env"
echo '# changed by hand' >>"$HOME_DIR/Caddyfile"
cp "$HOME_DIR/Caddyfile" "$WORK/first.caddy"
printf 'tejente-prod_pgdata\n' >"$WORK/volumes"
echo '8: 00000000:0050 00000000:0000 0A' >>"$WORK/proc/net/tcp"
install_with "$RELEASE/install.sh" --unattended
check "it succeeds, with the ports taken by the installation itself" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check ".env is kept byte for byte" "$(cmp -s "$WORK/first.env" "$ENV_FILE" && echo same || echo changed)" same
check "the installed files are not replaced" \
  "$(cmp -s "$WORK/first.caddy" "$HOME_DIR/Caddyfile" && echo same || echo changed)" same
contains "it says that it does not update" "$OUT" "does not update"
contains "  and points to the command that does" "$OUT" "sudo tejente update"

echo "== a second run on a server that is short of disk or memory"
# the minimums are of a new installation: the one that is there took its share of the disk
for short in "little disk:disk:2000000" "little memory:proc/meminfo:MemTotal: 900000 kB"; do
  name="${short%%:*}" rest="${short#*:}"
  fresh
  install_with "$RELEASE/install.sh" --unattended
  cp "$ENV_FILE" "$WORK/first.env"
  printf '%s\n' "${rest#*:}" >"$WORK/${rest%%:*}"
  : >"$WORK/calls"
  install_with "$RELEASE/install.sh" --unattended
  check "an installation goes on with $name" "$STATUS" 0
  [ "$STATUS" = 0 ] || echo "$OUT"
  check "  and keeps .env" "$(cmp -s "$ENV_FILE" "$WORK/first.env" && echo same)" same
  contains "  and is started" "$(cat "$WORK/calls")" "up --detach"
done

echo "== the latest release, resolved once"
fresh
install_with "$DEPLOY_DIR/install.sh" --unattended
check "the installer of the repository installs the latest" "$STATUS" 0
check "it asks once" "$(grep -c "^$BASE/releases/latest\$" "$WORK/urls" || true)" 1
check "and takes every file from that one" \
  "$(grep -v "^$BASE/releases/latest\$" "$WORK/urls" | grep -vc "/download/v9.8.7/" || true)" 0
fresh
mkdir "$WORK/served/v1.2.3" && cp "$RELEASE"/* "$WORK/served/v1.2.3/"
install_with "$RELEASE/install.sh" --unattended --version v1.2.3
check "--version chooses the release" "$STATUS:$(grep -vc "/download/v1.2.3/" "$WORK/urls" || true)" "0:0"
fresh
echo nonsense >"$WORK/latest"
install_with "$DEPLOY_DIR/install.sh" --unattended
check "an answer that names no release is refused" "$STATUS:$(installed)" "1:nothing"
fresh
rm -rf "${WORK:?}/served"
install_with "$RELEASE/install.sh" --unattended
check "a download that fails installs nothing" "$STATUS:$(installed)" "1:nothing"

echo "== checksums"
for file in docker-compose.yml Caddyfile env.example tejente; do
  fresh
  echo 'echo tampered' >>"$WORK/served/v9.8.7/$file"
  install_with "$RELEASE/install.sh" --unattended
  check "a tampered $file is refused" "$STATUS:$(installed)" "1:nothing"
  contains "naming the checksum" "$OUT" "checksum"
  lacks "and nothing is started" "$(cat "$WORK/calls")" "up --detach"
  fresh
  sed -i "/  $file\$/d" "$WORK/served/v9.8.7/SHA256SUMS"
  install_with "$RELEASE/install.sh" --unattended
  check "$file missing from SHA256SUMS is refused" "$STATUS:$(installed)" "1:nothing"
done
# a line that `sha256sum -c` would skip, leaving a tampered file unverified
for hash in "$(printf 'g%.0s' $(seq 64))" "$(printf 'A%.0s' $(seq 64))"; do
  fresh
  echo 'echo tampered' >>"$WORK/served/v9.8.7/tejente"
  sed -i "s/^[0-9a-f]*  tejente\$/$hash  tejente/" "$WORK/served/v9.8.7/SHA256SUMS"
  install_with "$RELEASE/install.sh" --unattended
  check "a tampered file with the malformed hash ${hash:0:4}... is refused" "$STATUS:$(installed)" "1:nothing"
  lacks "  and not reported as verified" "$OUT" "Checksums verified"
done
for second in same other; do
  fresh
  line="$(grep '  tejente$' "$WORK/served/v9.8.7/SHA256SUMS")"
  [ "$second" = same ] || line="$(printf '0%.0s' $(seq 64))  tejente"
  echo "$line" >>"$WORK/served/v9.8.7/SHA256SUMS"
  install_with "$RELEASE/install.sh" --unattended
  check "a duplicated line ($second hash) is refused" "$STATUS:$(installed)" "1:nothing"
done
fresh
printf '%s  tejente\n' "$(printf 'g%.0s' $(seq 64))" >>"$WORK/served/v9.8.7/SHA256SUMS"
install_with "$RELEASE/install.sh" --unattended
check "a second line that is malformed is refused too" "$STATUS:$(installed)" "1:nothing"
fresh
install_with "$RELEASE/install.sh" --unattended --from "$WORK/served/v9.8.7"
check "--from installs from a directory" "$STATUS:$(installed)" "0:files command env"
check "without any download" "$(wc -l <"$WORK/urls")" 0
fresh
echo 'echo tampered' >>"$WORK/served/v9.8.7/tejente"
install_with "$RELEASE/install.sh" --unattended --from "$WORK/served/v9.8.7"
check "and verifies it just the same" "$STATUS:$(installed)" "1:nothing"

echo "== the machine"
# refused <name> <file of the stubs> <content> <text of the message>
refused() {
  fresh
  printf '%s\n' "$3" >"$WORK/$2"
  install_with "$RELEASE/install.sh" --unattended
  check "refused: $1" "$STATUS:$(installed)" "1:nothing"
  contains "  saying why" "$OUT" "$4"
}
refused "not root" uid 1000 sudo
refused "not Linux" kernel Darwin Linux
refused "another architecture" machine armv7l armv7l
refused "little memory" proc/meminfo 'MemTotal: 900000 kB' memory
refused "little disk" disk 2000000 disk
refused "port 80 taken" proc/net/tcp '1: 00000000:0050 00000000:0000 0A' "port 80"
refused "port 443 taken over IPv6" proc/net/tcp6 '1: 00000000000000000000000000000000:01BB 00000000000000000000000000000000:0000 0A' "port 443"
refused "port 443 taken over UDP" proc/net/udp '1: 00000000:01BB 00000000:0000 07' "port 443"
refused "an old Docker" engine 24.0.7 "25"
refused "an old Compose" compose_version 2.23.3 "2.24.0"
refused "a Docker that does not answer" daemon_status 1 "Docker"

echo "== Docker"
fresh no-docker
install_with "$RELEASE/install.sh" --unattended
check "unattended installs Docker" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
contains "shows the commands first" "$OUT" "apt-get install -y docker-ce docker-ce-cli containerd.io"
contains "from the repository of Docker for the distribution" \
  "$(cat "$WORK/etc/apt/sources.list.d/docker.sources" 2>/dev/null)" "URIs: https://download.docker.com/linux/debian"
contains "for its release" "$(cat "$WORK/etc/apt/sources.list.d/docker.sources" 2>/dev/null)" "Suites: trixie"
contains "and installs it" "$(cat "$WORK/calls")" "docker-compose-plugin"
fresh no-docker
printf 'ID=ubuntu\nVERSION_CODENAME=noble\nUBUNTU_CODENAME=noble\n' >"$WORK/etc/os-release"
install_with "$RELEASE/install.sh" --unattended
contains "on Ubuntu, its repository" "$(cat "$WORK/etc/apt/sources.list.d/docker.sources" 2>/dev/null)" \
  "URIs: https://download.docker.com/linux/ubuntu"
for distribution in fedora centos rhel; do
  fresh no-docker
  printf 'ID="%s"\n' "$distribution" >"$WORK/etc/os-release"
  install_with "$RELEASE/install.sh" --unattended
  check "on $distribution it installs" "$STATUS" 0
  contains "  from its repository" "$(cat "$WORK/calls")" "download.docker.com/linux/$distribution/docker-ce.repo"
done
fresh no-docker
printf 'ID=alpine\n' >"$WORK/etc/os-release"
install_with "$RELEASE/install.sh" --unattended
check "an unsupported distribution without Docker stops" "$STATUS:$(installed)" "1:nothing"
contains "pointing to the guide of Docker" "$OUT" "docs.docker.com/engine/install"

echo "== asking"
fresh no-docker
answer "$(printf '%s\t%s\n' 'Install Docker' n)" "$RELEASE/install.sh"
check "no to Docker stops" "$STATUS:$(installed)" "1:nothing"
contains "after showing the commands" "$OUT" "apt-get install -y docker-ce"
check "and runs none of them" "$(grep -c '^apt-get' "$WORK/calls" || true)" 0
fresh
answer "$(printf '%s\t%s\n' 'Install the command' n)" "$RELEASE/install.sh"
check "no to the files stops" "$STATUS:$(installed)" "1:nothing"
fresh
answer "$(printf '%s\t%s\n' 'Install the command' y Domain localhost 'Administrator e-mail:' owner@example.com \
  'Administrator password' typed-password-1 again typed-password-1 'OpenRouter API key' sk-or-typed \
  'Resend API key' '')" "$RELEASE/install.sh"
check "with yes and the answers it installs" "$STATUS:$(installed)" "0:files command env"
[ "$STATUS" = 0 ] || echo "$OUT"
cp "$ENV_FILE" "$WORK/first.env"
: >"$WORK/calls"
answer "$(printf '%s\t%s\n' 'Start Tejente now' n)" "$RELEASE/install.sh"
check "an existing installation is not started without a yes" \
  "$STATUS:$(grep -c ' up ' "$WORK/calls" || true)" "0:0"
check "and keeps its .env" "$(cmp -s "$WORK/first.env" "$ENV_FILE" && echo same || echo changed)" same
for flags in "" "--from $RELEASE"; do
  fresh no-docker
  STATUS=0
  # shellcheck disable=SC2086
  OUT="$(environment "$(command -v setsid)" -w "$SHELL_UNDER_TEST" "$RELEASE/install.sh" $flags 2>&1 </dev/null)" ||
    STATUS=$?
  check "without a terminal it stops ${flags:+($flags)}" "$STATUS:$(installed)" "1:nothing"
  contains "  and names --unattended" "$OUT" "--unattended"
  check "  having run nothing" "$(grep -c '^apt-get' "$WORK/calls" || true)" 0
done

echo "== curl | sh"
fresh
STATUS=0
OUT="$(environment "${UNATTENDED_ENV[@]}" "$SHELL_UNDER_TEST" -s -- --unattended <"$RELEASE/install.sh" 2>&1)" ||
  STATUS=$?
check "read from stdin it installs" "$STATUS:$(installed)" "0:files command env"
# a download cut anywhere before the last line runs nothing
lines="$(wc -l <"$RELEASE/install.sh")"
for cut in $((lines / 4)) $((lines / 2)) $((lines * 3 / 4)) $((lines - 1)); do
  fresh no-docker
  head -n "$cut" "$RELEASE/install.sh" |
    environment "${UNATTENDED_ENV[@]}" "$SHELL_UNDER_TEST" -s -- --unattended >/dev/null 2>&1 || true
  check "cut after $cut of $lines lines, nothing runs" "$(wc -l <"$WORK/calls"):$(installed)" "0:nothing"
done
check "the last line is the call" "$(tail -n 1 "$DEPLOY_DIR/install.sh")" 'main "$@"'

exit "$failed"

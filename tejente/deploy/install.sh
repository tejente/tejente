#!/bin/sh
# Installs Tejente on a Linux server: checks the machine, installs Docker if it is missing, downloads the files
# of one release, verifies them and installs the `tejente` command, which then asks what it needs and starts it.
#
#   curl -fsSL https://github.com/tejente/tejente/releases/latest/download/install.sh | sudo sh
#   sudo sh install.sh [--unattended] [--version vX.Y.Z] [--from <directory with the files of a release>]
#
# It asks before every change of the system, on the terminal. Without a terminal it stops, unless --unattended
# says that every answer is yes.
#
# POSIX sh and not bash: `curl ... | sh` runs it with whatever /bin/sh is, dash on Debian and Ubuntu.
# Everything is in functions, called on the last line: a download cut short runs nothing.
set -eu

# the release these files belong to: deploy/release_assets.sh writes it in the installer that a release attaches
TEJENTE_RELEASE=""

REPOSITORY=https://github.com/tejente/tejente
FILES="docker-compose.yml Caddyfile env.example tejente"
COMPOSE_MINIMUM=2.24.0
ENGINE_MINIMUM=25
# a server sold as 2 GB reports a little less
MEMORY_MINIMUM_KB=1800000
DISK_MINIMUM_KB=10485760
DOCKER_GUIDE=https://docs.docker.com/engine/install/

say() { printf '%s\n' "$*"; }
die() {
  printf 'install: %s\n' "$*" >&2
  exit 1
}

usage() {
  say "usage: install.sh [--unattended] [--version vX.Y.Z] [--from <directory with the files of a release>]"
}

# answers come from the terminal: stdin is the script itself in `curl | sh`
have_terminal() { (: </dev/tty) 2>/dev/null; }

confirm() {
  if [ -n "$UNATTENDED" ]; then
    say "$1 yes (unattended)"
    return 0
  fi
  printf '%s [y/N] ' "$1" >/dev/tty
  IFS= read -r reply </dev/tty || return 1
  case "$reply" in y | Y | yes | Yes | YES) return 0 ;; esac
  return 1
}

parse_arguments() {
  UNATTENDED="" VERSION="" FROM=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --unattended) UNATTENDED=yes ;;
      --version)
        [ $# -ge 2 ] || die "--version needs a release, such as v1.2.3"
        VERSION="$2"
        shift
        ;;
      --from)
        [ $# -ge 2 ] || die "--from needs a directory"
        FROM="$2"
        shift
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      *) die "unknown argument '$1'. $(usage)" ;;
    esac
    shift
  done
  [ -z "$VERSION" ] || release_tag "$VERSION" || die "'$VERSION' is not a release (vX.Y.Z)"
}

release_tag() {
  case "$1" in v*.*.*) ;; *) return 1 ;; esac
  case "${1#v}" in *[!0-9.]* | .* | *. | *..* | *.*.*.*) return 1 ;; esac
}

# version_at_least <version> <minimum>
version_at_least() {
  have="${1#v}."
  want="$2."
  while [ -n "$want" ]; do
    h="${have%%.*}"
    w="${want%%.*}"
    h="${h%%[!0-9]*}"
    [ "${h:-0}" -le "$w" ] || return 0
    [ "${h:-0}" -ge "$w" ] || return 1
    have="${have#*.}"
    want="${want#*.}"
  done
}

# ── The machine ─────────────────────────────────────────────────────────────────────────────────

# port_taken <tcp|udp> <port in hexadecimal>: something listens, on IPv4 or IPv6
port_taken() {
  state=0A
  [ "$1" = tcp ] || state=07
  for table in "$PROC/net/$1" "$PROC/net/${1}6"; do
    [ -r "$table" ] || continue
    if awk -v port=":$2" -v state="$state" \
      '$4 == state && substr($2, length($2) - 4) == port { found = 1 } END { exit !found }' "$table"; then
      return 0
    fi
  done
  return 1
}

check_machine() {
  [ "$(uname -s)" = Linux ] || die "Tejente installs on Linux"
  [ "$(id -u)" = 0 ] || die "run it as root, with sudo: curl -fsSL ... | sudo sh"
  machine="$(uname -m)"
  case "$machine" in x86_64 | amd64 | aarch64 | arm64) ;; *)
    die "there is no image for the architecture $machine: it needs amd64 (x86_64) or arm64"
    ;;
  esac
  # the minimums are of a new installation: one that exists took its share of the disk and holds its ports,
  # and refusing over its memory would not stop it
  if [ -z "$INSTALLED" ]; then
    memory="$(awk '$1 == "MemTotal:" { print $2 }' "$PROC/meminfo")"
    [ "${memory:-0}" -ge "$MEMORY_MINIMUM_KB" ] || die "not enough memory: Tejente needs a server with 2 GB or more"
    for disk in /var/lib/docker /var /; do [ -d "$disk" ] && break; done
    free="$(df -Pk "$disk" | awk 'NR == 2 { print $4 }')"
    [ "${free:-0}" -ge "$DISK_MINIMUM_KB" ] || die "not enough free disk in $disk: Tejente needs 10 GB or more"
    for busy in "tcp 0050 80" "tcp 01BB 443" "udp 01BB 443"; do
      # shellcheck disable=SC2086  # three words
      set -- $busy
      ! port_taken "$1" "$2" || die "port $3 ($1) is taken: Tejente needs ports 80 and 443 free (ss -lntup)"
    done
  fi
  for tool in awk base64 head od sed sha256sum mktemp; do
    command -v "$tool" >/dev/null 2>&1 || die "this server lacks '$tool': install it and run this again"
  done
  [ -n "$FROM" ] || command -v curl >/dev/null 2>&1 || die "this server lacks 'curl': install it and run this again"
}

# ── Docker ──────────────────────────────────────────────────────────────────────────────────────

os_field() {
  # in a subshell: the file is shell, the one the system ships, and Docker's own guide reads it this way
  (
    # shellcheck source=/dev/null
    . "$ETC/os-release"
    eval "printf '%s' \"\${$1:-}\""
  )
}

# the commands of Docker's guide for this distribution, as they will be run
docker_commands() {
  distribution="$(os_field ID)"
  case "$distribution" in
    debian | ubuntu)
      codename="$(os_field VERSION_CODENAME)"
      if [ "$distribution" = ubuntu ]; then
        ubuntu="$(os_field UBUNTU_CODENAME)"
        codename="${ubuntu:-$codename}"
      fi
      case "$codename" in '' | *[!a-z0-9.-]*) return 1 ;; esac
      cat <<COMMANDS
apt-get update
apt-get install -y ca-certificates curl
install -m 0755 -d $ETC/apt/keyrings
curl -fsSL https://download.docker.com/linux/$distribution/gpg -o $ETC/apt/keyrings/docker.asc
chmod a+r $ETC/apt/keyrings/docker.asc
printf '%s\n' 'Types: deb' 'URIs: https://download.docker.com/linux/$distribution' 'Suites: $codename' 'Components: stable' "Architectures: \$(dpkg --print-architecture)" 'Signed-By: $ETC/apt/keyrings/docker.asc' >$ETC/apt/sources.list.d/docker.sources
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
COMMANDS
      ;;
    fedora)
      cat <<'COMMANDS'
dnf -y config-manager addrepo --from-repofile https://download.docker.com/linux/fedora/docker-ce.repo
dnf -y install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
COMMANDS
      ;;
    centos | rhel)
      cat <<COMMANDS
dnf -y install dnf-plugins-core
dnf config-manager --add-repo https://download.docker.com/linux/$distribution/docker-ce.repo
dnf -y install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
COMMANDS
      ;;
    *) return 1 ;;
  esac
  if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
    say "systemctl enable --now docker"
  else
    say "service docker start"
  fi
}

check_docker() {
  engine="$(docker version --format '{{.Server.Version}}' 2>/dev/null)" ||
    die "Docker is installed but does not answer: start it (systemctl enable --now docker) and run this again"
  version_at_least "$engine" "$ENGINE_MINIMUM" ||
    die "Docker Engine $engine is too old: Tejente needs $ENGINE_MINIMUM or later. Upgrade it: $DOCKER_GUIDE"
  version="$(docker compose version --short 2>/dev/null)" ||
    die "Docker Compose is missing: install the docker-compose-plugin package ($DOCKER_GUIDE)"
  version_at_least "$version" "$COMPOSE_MINIMUM" ||
    die "Docker Compose $version is too old: Tejente needs $COMPOSE_MINIMUM or later. Upgrade it: $DOCKER_GUIDE"
}

ensure_docker() {
  if command -v docker >/dev/null 2>&1; then
    check_docker
    return 0
  fi
  commands="$(docker_commands)" ||
    die "Docker is missing and this distribution is not one the installer knows. Install Docker ($DOCKER_GUIDE)
and run this again."
  say "Docker is missing. These commands of its guide install it from its own repository:"
  say ""
  say "$commands" | sed 's/^/    /'
  say ""
  confirm "Install Docker?" || die "Docker was not installed, and nothing was changed"
  # stdin is closed to them: in `curl | sh` it is the script
  DEBIAN_FRONTEND=noninteractive sh -euc "$commands" </dev/null || die "Docker could not be installed"
  attempt=0
  until docker version >/dev/null 2>&1; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 60 ] || break
    sleep 1
  done
  check_docker
}

# ── The files of the release ────────────────────────────────────────────────────────────────────

https_get() {
  curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL "$@"
}

resolve_release() {
  [ -n "$VERSION" ] || VERSION="$TEJENTE_RELEASE"
  [ -z "$VERSION" ] || return 0
  # asked once, so that every file is of the same release
  latest="$(curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSLI -o /dev/null -w '%{url_effective}' \
    "$REPOSITORY/releases/latest")" || die "cannot ask $REPOSITORY for its latest release"
  VERSION="${latest##*/releases/tag/}"
  release_tag "$VERSION" || die "$REPOSITORY has no release to install"
}

# into $WORK, from the release or from --from, and only what SHA256SUMS vouches for
fetch_files() {
  if [ -n "$FROM" ]; then
    say "Files of $FROM"
    for file in $FILES SHA256SUMS; do
      cp "$FROM/$file" "$WORK/$file" || die "$FROM/$file cannot be read"
    done
  else
    resolve_release
    say "Downloading Tejente $VERSION"
    for file in SHA256SUMS $FILES; do
      https_get -o "$WORK/$file" "$REPOSITORY/releases/download/$VERSION/$file" ||
        die "cannot download $file of $VERSION"
    done
  fi
  # each file on its own, compared here: `sha256sum -c` skips a line it cannot parse and still succeeds
  for file in $FILES; do
    expected="$(awk -v file="$file" '
      $2 == file { lines++; if (NF == 2 && length($1) == 64 && $1 !~ /[^0-9a-f]/) hash = $1 }
      END { if (lines == 1) print hash }' "$WORK/SHA256SUMS")"
    [ -n "$expected" ] || die "SHA256SUMS has no single valid checksum for $file: nothing installed"
    actual="$(sha256sum "$WORK/$file" | awk '{ print $1 }')"
    [ "$actual" = "$expected" ] || die "$file does not match its checksum in SHA256SUMS: nothing installed"
  done
  say "Checksums verified."
}

# put <file of $WORK> <destination> <mode>: replaced in one step
put() {
  cp "$WORK/$1" "$2.new"
  chmod "$3" "$2.new"
  mv -f "$2.new" "$2"
}

install_files() {
  if [ -n "$INSTALLED" ] && [ -x "$BIN_DIR/tejente" ] && [ -f "$HOME_DIR/docker-compose.yml" ]; then
    say "Tejente is already installed in $HOME_DIR: its files and .env are left as they are."
    say "This installer does not update an installation: run 'sudo tejente update' for that."
    return 0
  fi
  if [ -n "$INSTALLED" ]; then
    confirm "Put back the files that are missing from $HOME_DIR and $BIN_DIR/tejente?" || die "nothing was changed"
  else
    confirm "Install the command $BIN_DIR/tejente and its files in $HOME_DIR?" || die "nothing was changed"
  fi
  fetch_files
  mkdir -p "$HOME_DIR" "$BIN_DIR"
  chmod 755 "$HOME_DIR"
  for file in docker-compose.yml Caddyfile env.example; do
    # an installation with a configuration keeps the files that go with it
    if [ -z "$INSTALLED" ] || [ ! -f "$HOME_DIR/$file" ]; then put "$file" "$HOME_DIR/$file" 644; fi
  done
  if [ -z "$INSTALLED" ] || [ ! -x "$BIN_DIR/tejente" ]; then put tejente "$BIN_DIR/tejente" 755; fi
}

main() {
  parse_arguments "$@"
  umask 022
  # for the tests; `sudo` drops them
  HOME_DIR="${TEJENTE_HOME:-/opt/tejente}"
  BIN_DIR="${TEJENTE_BIN_DIR:-/usr/local/bin}"
  ETC="${TEJENTE_ETC:-/etc}"
  PROC="${TEJENTE_PROC:-/proc}"
  INSTALLED=""
  [ ! -f "$HOME_DIR/.env" ] || INSTALLED=yes

  [ -n "$UNATTENDED" ] || have_terminal ||
    die "there is no terminal to ask on, so nothing was done. Run it on a terminal, or with --unattended and the
variables of the installation (see the guide): curl -fsSL ... | sudo sh -s -- --unattended"
  check_machine

  WORK="$(mktemp -d)"
  trap 'rm -rf "${WORK:?}"' EXIT
  trap 'exit 130' INT TERM HUP

  ensure_docker
  install_files

  say ""
  # starting what is already there is a change too
  if [ -n "$INSTALLED" ]; then
    confirm "Start Tejente now?" || exit 0
  fi
  set -- install
  [ -z "$UNATTENDED" ] || set -- install --unattended
  # not exec: the trap still has the temporary directory to remove
  "$BIN_DIR/tejente" "$@" </dev/null || exit $?
}

main "$@"

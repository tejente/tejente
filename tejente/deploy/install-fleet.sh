#!/bin/sh
# Installs `tejente-fleet`, or updates it, in the home of the user, without root (FL2):
#
#   sh install-fleet.sh [--version vX.Y.Z] [--from <directory>]
#
# It downloads the package of a release of Tejente and its SHA256SUMS by HTTPS, or takes both from --from, and
# installs it in $XDG_DATA_HOME/tejente-fleet (~/.local/share), with the command in ~/.local/bin. Each version
# goes to a directory of its own, and the last step, which replaces the command by one that runs it, is a rename:
# the installation is changed whole or not at all.
#
# The checksums prove that the files arrived whole and are those of the release. They do not prove who made them:
# they come from the same place as the package.
#
# POSIX sh, for Linux and macOS (bash 3.2). Everything is in functions and `main` is the last line, so that a
# script that was cut while it was downloaded does nothing.
set -eu
LC_ALL=C
export LC_ALL
unset CDPATH

TEJENTE_RELEASE=""
REPOSITORY=https://github.com/tejente/tejente
MARK="# tejente-fleet, as installed by install-fleet.sh: run that again to update it, do not edit"
FILES="Caddyfile docker-compose.yml env.example install.sh tejente"

say() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() {
  printf 'install-fleet: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'HELP'
sh install-fleet.sh [--version vX.Y.Z] [--from <directory>]

  --version   the release to install; without it, the one of this script
  --from      a directory with SHA256SUMS and the package of that release, instead of downloading them
HELP
}

release_tag() {
  case "$1" in *[!v0-9.]*) return 1 ;; v[0-9]*.[0-9]*.[0-9]*) return 0 ;; *) return 1 ;; esac
}

# the command of the user is only replaced when this script wrote it, and nothing is written through a link
check_destination() {
  [ ! -L "$COMMAND" ] || die "$COMMAND is a symbolic link, which is not replaced: remove it and run this again"
  if [ -e "$COMMAND" ]; then
    { [ -f "$COMMAND" ] && [ "$(sed -n 2p "$COMMAND")" = "$MARK" ]; } ||
      die "$COMMAND was not written by install-fleet.sh: it is not replaced"
  fi
  for directory in "$DATA" "$DATA/versions"; do
    [ ! -L "$directory" ] || die "$directory is a symbolic link: nothing is written through it"
    { [ ! -e "$directory" ] || [ -d "$directory" ]; } || die "$directory is not a directory"
  done
}

check_computer() {
  case "$(uname -s)" in
    Linux) ;;
    Darwin) warn "tejente-fleet was not tried on macOS: it is published for Linux and WSL" ;;
    *) die "tejente-fleet runs on Linux, macOS and WSL, not on $(uname -s)" ;;
  esac
  case "${HOME:-}" in /*) ;; *) die "HOME is not set to a directory" ;; esac
  [ "$(id -u)" != 0 ] || [ -z "${SUDO_USER:-}" ] ||
    die "run it without sudo, as the user that will use tejente-fleet: it needs no root"
  missing=""
  for tool in tar gzip awk sed find diff mktemp; do
    command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
  done
  command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1 || missing="$missing sha256sum"
  [ -n "$FROM" ] || command -v curl >/dev/null 2>&1 || missing="$missing curl"
  [ -z "$missing" ] || die "this computer lacks:$missing"
}

resolve_release() {
  [ -n "$VERSION" ] || VERSION="$TEJENTE_RELEASE"
  if [ -z "$VERSION" ]; then
    [ -z "$FROM" ] || die "say which release is in $FROM: --version vX.Y.Z"
    latest="$(curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSLI -o /dev/null -w '%{url_effective}' \
      "$REPOSITORY/releases/latest")" || die "cannot ask $REPOSITORY for its latest release"
    VERSION="${latest##*/releases/tag/}"
  fi
  release_tag "$VERSION" || die "'$VERSION' is not a release (vX.Y.Z)"
}

# into $WORK
fetch() {
  for file in SHA256SUMS "$PACKAGE"; do
    if [ -n "$FROM" ]; then
      cp "$FROM/$file" "$WORK/$file" || die "cannot read $FROM/$file"
    else
      curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL --connect-timeout 20 --max-time 600 \
        --max-filesize 50000000 -o "$WORK/$file" "$REPOSITORY/releases/download/$VERSION/$file" ||
        die "cannot download $file of $VERSION: nothing was installed"
    fi
  done
}

# checksum_holds <directory with SHA256SUMS> <file of it>: its own single line, compared here: `sha256sum -c`
# skips a line it cannot parse and still succeeds
checksum_holds() {
  expected="$(awk -v file="$2" '
    $2 == file { lines++; if (NF == 2 && length($1) == 64 && $1 !~ /[^0-9a-f]/) hash = $1 }
    END { if (lines == 1) print hash }' "$1/SHA256SUMS")"
  [ -n "$expected" ] || die "SHA256SUMS has no single valid checksum for $2: nothing was installed"
  if command -v sha256sum >/dev/null 2>&1; then
    actual="$(sha256sum <"$1/$2")"
  else
    actual="$(shasum -a 256 <"$1/$2")"
  fi
  [ "${actual%% *}" = "$expected" ] || die "$2 does not match its checksum in SHA256SUMS: nothing was installed"
}

# Only files and directories below the folder of this release: looked at before anything is unpacked
check_members() {
  tar -tzf "$WORK/$PACKAGE" >"$WORK/names" || die "$PACKAGE cannot be read: it is not installed"
  tar -tvzf "$WORK/$PACKAGE" >"$WORK/listing" || die "$PACKAGE cannot be read: it is not installed"
  awk -v top="$TOP/" '
    index($0, top) != 1 || $0 !~ /^[A-Za-z0-9._\/-]+$/ || $0 ~ /(^|\/)\.\.(\/|$)/ { bad = 1 }
    END { exit (bad || NR == 0) }' "$WORK/names" ||
    die "$PACKAGE has a member outside $TOP, or with a name that no release has: it is not installed"
  [ "$(awk 'substr($0, 1, 1) != "-" && substr($0, 1, 1) != "d" { n++ } END { print n + 0 }' "$WORK/listing")" = 0 ] &&
    [ "$(awk 'END { print NR }' "$WORK/listing")" = "$(awk 'END { print NR }' "$WORK/names")" ] ||
    die "$PACKAGE has a member that is neither a file nor a directory: it is not installed"
}

unpack() {
  mkdir "$WORK/unpacked"
  tar -xzf "$WORK/$PACKAGE" -C "$WORK/unpacked" || die "cannot unpack $PACKAGE: nothing was installed"
  [ -z "$(find "$WORK/unpacked" ! -type f ! -type d)$(find "$WORK/unpacked" -type f -links +1)" ] ||
    die "$PACKAGE has a member that is neither a file nor a directory: it is not installed"
  new="$WORK/unpacked/$TOP"
  for file in tejente-fleet release/SHA256SUMS digitalocean/server/main.tf digitalocean/server/.terraform.lock.hcl \
    digitalocean/dns/main.tf digitalocean/dns/.terraform.lock.hcl; do
    [ -f "$new/$file" ] || die "$PACKAGE lacks $file: nothing was installed"
  done
  for file in $FILES; do
    [ -f "$new/release/$file" ] || die "$PACKAGE lacks release/$file: nothing was installed"
    checksum_holds "$new/release" "$file"
  done
  [ "$(grep -c "^VERSION=$VERSION\$" "$new/tejente-fleet")" = 1 ] ||
    die "the tejente-fleet of $PACKAGE is not of $VERSION: nothing was installed"
  sh -n "$new/tejente-fleet" || die "the tejente-fleet of $PACKAGE cannot be read by sh: nothing was installed"
  chmod 755 "$new/tejente-fleet"
}

# quoted <text>: between single quotes, for sh
quoted() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# the directory that the command of now runs, when it is one of ours
installed_directory() {
  CURRENT=""
  [ -f "$COMMAND" ] || return 0
  name="$(sed -n "3s/.*\/versions\/\([A-Za-z0-9._-]*\)\/tejente-fleet' \"\\\$@\"\$/\1/p" "$COMMAND")"
  [ -z "$name" ] || [ ! -d "$DATA/versions/$name" ] || CURRENT="$DATA/versions/$name"
}

install_it() {
  installed_directory
  if [ -n "$CURRENT" ] && diff -r "$new" "$CURRENT" >/dev/null 2>&1 && [ -x "$COMMAND" ]; then
    say "tejente-fleet $VERSION is already installed: nothing was changed."
    return 0
  fi
  mkdir -p "$DATA/versions" "${COMMAND%/*}" || die "cannot create $DATA and ${COMMAND%/*}: nothing was changed"
  FINAL="$(mktemp -d "$DATA/versions/$VERSION.XXXXXX")" || die "cannot write in $DATA/versions: nothing was changed"
  cp -R "$new/." "$FINAL/" || die "cannot write in $FINAL: nothing was changed"
  STAGED="$(mktemp "${COMMAND%/*}/.tejente-fleet.XXXXXX")" || die "cannot write in ${COMMAND%/*}: nothing was changed"
  {
    printf '#!/bin/sh\n%s\n' "$MARK"
    printf 'exec %s "$@"\n' "$(quoted "$FINAL/tejente-fleet")"
  } >"$STAGED" || die "cannot write in ${COMMAND%/*}: nothing was changed"
  chmod 755 "$STAGED" || die "cannot write in ${COMMAND%/*}: nothing was changed"
  mv -f "$STAGED" "$COMMAND" || die "cannot write $COMMAND: nothing was changed"
  say "Installed tejente-fleet $VERSION: $COMMAND"
}

# the directory of a version that the command does not run goes; the ones it did run before stay
cleanup() {
  status=$?
  trap - EXIT
  trap '' INT TERM HUP QUIT PIPE
  [ -z "$STAGED" ] || rm -f "${STAGED:?}"
  if [ -n "$FINAL" ] && ! grep -qF "/versions/${FINAL##*/}/" "$COMMAND" 2>/dev/null; then rm -rf "${FINAL:?}"; fi
  [ -z "$WORK" ] || rm -rf "${WORK:?}"
  exit "$status"
}

main() {
  VERSION="" FROM="" WORK="" FINAL="" STAGED=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --version) [ $# -ge 2 ] || die "--version needs a release"; VERSION="$2"; shift ;;
      --from) [ $# -ge 2 ] || die "--from needs a directory"; FROM="$2"; shift ;;
      -h | --help) usage; return 0 ;;
      *) die "there is no option '$1': run 'sh install-fleet.sh --help'" ;;
    esac
    shift
  done
  check_computer
  data_home="${XDG_DATA_HOME:-}"
  case "$data_home" in /*) ;; *) data_home="$HOME/.local/share" ;; esac
  DATA="$data_home/tejente-fleet"
  COMMAND="$HOME/.local/bin/tejente-fleet"
  check_destination
  resolve_release
  PACKAGE="tejente-fleet-$VERSION.tar.gz"
  TOP="tejente-fleet-$VERSION"

  trap cleanup EXIT
  trap 'exit 130' INT TERM HUP QUIT PIPE
  umask 077
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/install-fleet.XXXXXX")" || die "cannot create a temporary directory"
  fetch
  checksum_holds "$WORK" "$PACKAGE"
  check_members
  unpack
  install_it

  case ":${PATH:-}:" in
    *":${COMMAND%/*}:"*) say "Start with: tejente-fleet help" ;;
    *) say "${COMMAND%/*} is not in your PATH: add it, or run $COMMAND help" ;;
  esac
  say "The checksums of the release show that the files arrived whole, not who made them: both come from the same
place."
}

main "$@"

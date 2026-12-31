#!/usr/bin/env bash
# Tests of deploy/release_assets.sh. Needs Docker Compose to read the generated file; it starts nothing.
#   deploy/release_assets_test.sh
# the code of the stand-ins is literal on purpose
# shellcheck disable=SC2016
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$DEPLOY_DIR/release_assets.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
failed=0

check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$3', got '$2'"; failed=1; fi
}
status() { if "$@" >/dev/null 2>&1; then echo passes; else echo fails; fi; }
# the image of the application that compose would run with the downloaded files, with this TEJENTE_TAG
image() {
  local dir="$WORK/install"
  rm -rf "$dir" && cp -r "$WORK/out" "$dir"
  sed -e "s/^TEJENTE_TAG=.*/TEJENTE_TAG=$1/" \
    -e 's|^TEJENTE_PUBLIC_URL=.*|TEJENTE_PUBLIC_URL=http://localhost|' \
    -e 's/^\(POSTGRES_PASSWORD\|SECRET_KEY_BASE\|TEJENTE_VAULT_KEY\|OPENROUTER_API_KEY\)=.*/\1=x/' \
    "$dir/env.example" >"$dir/.env"
  env -i PATH="$PATH" HOME="$HOME" docker compose --project-directory "$dir" -f "$dir/docker-compose.yml" \
    config --images | grep tejente
}

check "the assets are written" "$(status "$SCRIPT" v9.8.7 "$WORK/out")" passes
check "exactly these files" "$(find "$WORK/out" -mindepth 1 -printf '%f\n' | LC_ALL=C sort | paste -sd' ')" \
  "Caddyfile SHA256SUMS docker-compose.yml env.example install-fleet.sh install.sh tejente tejente-fleet-v9.8.7.tar.gz"
check "the checksums verify with the downloaded names" \
  "$(cd "$WORK/out" && status sha256sum --check --strict SHA256SUMS)" passes
check "the checksums cover every file" \
  "$(awk '{print $2}' "$WORK/out/SHA256SUMS" | LC_ALL=C sort | paste -sd' ')" \
  "Caddyfile docker-compose.yml env.example install-fleet.sh install.sh tejente tejente-fleet-v9.8.7.tar.gz"
check "the installer of a release is pinned to it" \
  "$(grep -c '^TEJENTE_RELEASE="v9.8.7"$' "$WORK/out/install.sh")" 1
check "and is otherwise the one of the repository" \
  "$(diff "$DEPLOY_DIR/install.sh" "$WORK/out/install.sh" | grep -c '^>')" 1
check "the command is the one of the repository" "$(status cmp "$DEPLOY_DIR/tejente" "$WORK/out/tejente")" passes
check "without TEJENTE_TAG the release is the one of the files" "$(image '')" "ghcr.io/tejente/tejente:v9.8.7"
check "TEJENTE_TAG still chooses another one" "$(image v1.0.0)" "ghcr.io/tejente/tejente:v1.0.0"
check "the Caddyfile is the one of the repository" \
  "$(status cmp "$DEPLOY_DIR/Caddyfile" "$WORK/out/Caddyfile")" passes
check "the copy instructions name the downloaded template" \
  "$(grep -c 'cp env\.example \.env' "$WORK/out/env.example")" 1
check "the template of the application keeps its path in the repository" \
  "$(grep -c 'tejente/\.env\.example' "$WORK/out/env.example")" 1
check "no other line of a downloaded file mentions .env.example" \
  "$(grep -h '\.env\.example' "$WORK"/out/* | grep -v 'tejente/\.env\.example' || true)" ""
check "the compose of the repository still asks for the tag" \
  "$(grep -c 'TEJENTE_TAG:?' "$DEPLOY_DIR/docker-compose.yml")" 1
printf 'x' >>"$WORK/out/Caddyfile"
check "a changed file does not verify" "$(cd "$WORK/out" && status sha256sum --check SHA256SUMS)" fails
for bad in "" 9.8.7 v9.8 latest 'v9.8.7}' v9.8.7-rc.1; do
  check "'$bad' is refused as a version" "$(status "$SCRIPT" "$bad" "$WORK/bad")" fails
done

# a copy of the directory whose compose lost the line that is pinned
mkdir "$WORK/broken" && cp "$SCRIPT" "$DEPLOY_DIR/Caddyfile" "$DEPLOY_DIR/.env.example" "$DEPLOY_DIR/install.sh" "$DEPLOY_DIR/tejente" \
  "$DEPLOY_DIR/install-fleet.sh" "$WORK/broken/"
cp -R "$DEPLOY_DIR/fleet" "$WORK/broken/fleet"
sed 's/TEJENTE_TAG:?/OTHER_TAG:?/' "$DEPLOY_DIR/docker-compose.yml" >"$WORK/broken/docker-compose.yml"
check "a compose with nothing to pin is refused" \
  "$(status "$WORK/broken/release_assets.sh" v9.8.7 "$WORK/bad")" fails
cp "$DEPLOY_DIR/docker-compose.yml" "$WORK/broken/"
sed 's/^TEJENTE_RELEASE=""$/OTHER=""/' "$DEPLOY_DIR/install.sh" >"$WORK/broken/install.sh"
check "an installer with nothing to pin is refused" \
  "$(status "$WORK/broken/release_assets.sh" v9.8.7 "$WORK/bad")" fails
sed 's/^VERSION=dev$/VERSION=other/' "$DEPLOY_DIR/fleet/tejente-fleet" >"$WORK/broken/fleet/tejente-fleet"
cp "$DEPLOY_DIR/install.sh" "$WORK/broken/"
check "a tejente-fleet with no version to write is refused" \
  "$(status "$WORK/broken/release_assets.sh" v9.8.7 "$WORK/bad")" fails

# ── tejente-fleet: its package and install-fleet.sh (FL1, FL2) ─────────────────────────────────

FLEET_PACKAGE=tejente-fleet-v9.8.7.tar.gz
"$SCRIPT" v9.8.7 "$WORK/rel" >/dev/null
"$SCRIPT" v9.9.0 "$WORK/rel_next" >/dev/null
INSTALLER="$WORK/rel/install-fleet.sh"

check "FL1 the package of a release holds the command, its modules and the files it installs" \
  "$(tar -tzf "$WORK/rel/$FLEET_PACKAGE" | grep -v '/$' | sed 's#^tejente-fleet-v9.8.7/##' | LC_ALL=C sort | paste -sd' ')" \
  "digitalocean/dns/.terraform.lock.hcl digitalocean/dns/main.tf digitalocean/server/.terraform.lock.hcl digitalocean/server/main.tf release/Caddyfile release/SHA256SUMS release/docker-compose.yml release/env.example release/install.sh release/tejente tejente-fleet"
(umask 077 && sleep 1 && "$SCRIPT" v9.8.7 "$WORK/rel_again" >/dev/null)
check "FL1 the same release gives the same package, byte for byte" \
  "$(status cmp "$WORK/rel/$FLEET_PACKAGE" "$WORK/rel_again/$FLEET_PACKAGE")" passes
check "FL2 the installer of a release is pinned to it" \
  "$(grep -c '^TEJENTE_RELEASE="v9.8.7"$' "$INSTALLER")" 1
check "FL2 and is otherwise the one of the repository" \
  "$(diff "$DEPLOY_DIR/install-fleet.sh" "$INSTALLER" | grep -c '^>')" 1

# a computer: its HOME. `inst` runs the installer there with the shell IS_SH; STUBS goes before its PATH
mkdir "$WORK/tmp"
computer() { H="$WORK/homes/$1"; rm -rf "${H:?}"; mkdir -p "$H"; }
STUBS=""
IS_SH=dash
FROM_DIR="$WORK/rel"
installer_run() { # <arguments of the installer>
  STATUS=0
  # shellcheck disable=SC2086  # a shell and its option
  OUT="$(env -i PATH="${STUBS:+$STUBS:}/usr/bin:/bin" HOME="$H" TMPDIR="$WORK/tmp" $IS_SH "$INSTALLER" "$@" 2>&1)" || STATUS=$?
}
inst() { installer_run --from "$FROM_DIR" "$@"; }
installed() { env -i PATH=/usr/bin:/bin HOME="$H" "$H/.local/bin/tejente-fleet" "$@" 2>&1; }
snap() { (cd "$H" && find . | LC_ALL=C sort && find . -type f -exec sha256sum {} + | LC_ALL=C sort); }
contains() {
  case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: '$3' is not in: $2"; failed=1 ;; esac
}
# refused <name> <text of the message>: nothing was installed, and nothing is left behind
refused() {
  check "$1: it stops" "$STATUS" 1
  contains "  saying why" "$OUT" "$2"
  check "  and nothing was installed" "$(find "$H" -type f 2>/dev/null | wc -l)" 0
  check "  nor left behind" "$(ls -A "$WORK/tmp")" ""
}
# a release directory whose package is changed by the python code, with its checksum written again
tampered() { # <name> <python, with `members`: list of (TarInfo, data) and add(name, data, type, link)>
  local dir="$WORK/bad/$1"
  mkdir -p "$dir"
  python3 -I - "$WORK/rel/$FLEET_PACKAGE" "$dir/$FLEET_PACKAGE" "$2" <<'PY'
import io, sys, tarfile

source, target, code = sys.argv[1:4]
with tarfile.open(source) as old:
    members = [(m, old.extractfile(m).read() if m.isfile() else None) for m in old.getmembers()]


def add(name, data=b"evil\n", kind=tarfile.REGTYPE, link=""):
    info = tarfile.TarInfo(name)
    info.type, info.linkname, info.mode = kind, link, 0o644
    info.size = len(data) if kind == tarfile.REGTYPE else 0
    members.append((info, data if kind == tarfile.REGTYPE else None))


exec(code)
with tarfile.open(target, "w:gz", format=tarfile.USTAR_FORMAT) as new:
    for info, data in members:
        new.addfile(info, io.BytesIO(data) if data is not None else None)
PY
  (cd "$dir" && sha256sum "$FLEET_PACKAGE" >SHA256SUMS)
  FROM_DIR="$dir"
}

for IS_SH in dash "bash --posix"; do
  echo "== install-fleet.sh with $IS_SH"
  FROM_DIR="$WORK/rel"
  computer one
  inst
  check "FL2 it installs in an empty home" "$STATUS" 0
  [ "$STATUS" = 0 ] || echo "$OUT"
  check "  the installed command says the release" "$(installed version)" "tejente-fleet v9.8.7"
  contains "  and answers help" "$(installed help)" "tejente-fleet create <name>"
  dir="$(sed -n "s/^exec '\(.*\)\/tejente-fleet'.*/\1/p" "$H/.local/bin/tejente-fleet")"
  check "  with the files of the release beside it, which verify" \
    "$(cd "$dir/release" && status sha256sum --check --strict SHA256SUMS)" passes
  check "  and its modules" "$([ -f "$dir/digitalocean/server/main.tf" ] && [ -f "$dir/digitalocean/dns/.terraform.lock.hcl" ] && echo there)" there
  contains "  it says that the checksums do not prove who made the files" "$OUT" "not who made them"
  contains "  and that the directory of the command is not in the PATH" "$OUT" "PATH"
  check "  nothing is left in the temporary directory" "$(ls -A "$WORK/tmp")" ""

  before="$(snap)"
  inst
  check "FL2 run again with the same release, nothing changes" "$STATUS:$([ "$(snap)" = "$before" ] && echo same)" 0:same
  contains "  saying so" "$OUT" "already"
  echo damaged >>"$dir/tejente-fleet"
  inst
  check "  but a damaged installation is installed again" "$STATUS:$(installed version)" "0:tejente-fleet v9.8.7"
  FROM_DIR="$WORK/rel_next"
  cp "$WORK/rel_next/install-fleet.sh" "$WORK/next.sh"
  INSTALLER="$WORK/next.sh"
  inst
  check "FL2 the installer of a newer release updates it" "$STATUS:$(installed version)" "0:tejente-fleet v9.9.0"
  inst --version v9.9.0
  check "  --version names the release" "$STATUS" 0
  INSTALLER="$WORK/rel/install-fleet.sh" FROM_DIR="$WORK/rel"

  # one changed byte
  computer byte
  mkdir -p "$WORK/byte" && cp "$WORK/rel/SHA256SUMS" "$WORK/rel/$FLEET_PACKAGE" "$WORK/byte/"
  python3 -I -c 'import sys; p=sys.argv[1]; b=bytearray(open(p,"rb").read()); b[len(b)//2]^=1; open(p,"wb").write(b)' \
    "$WORK/byte/$FLEET_PACKAGE"
  FROM_DIR="$WORK/byte"
  inst
  refused "FL2 one changed byte of the package" "does not match its checksum"
  head -c 2000 "$WORK/rel/$FLEET_PACKAGE" >"$WORK/byte/$FLEET_PACKAGE"
  inst
  refused "FL2 a package that was cut" "does not match its checksum"
  cp "$WORK/rel/$FLEET_PACKAGE" "$WORK/byte/"
  grep -v tejente-fleet "$WORK/rel/SHA256SUMS" >"$WORK/byte/SHA256SUMS"
  inst
  refused "FL2 a SHA256SUMS that does not list it" "no single valid checksum"

  while IFS='|' read -r name code; do
    computer "hostile_$name"
    tampered "$name" "$code"
    inst
    refused "FL2 a package with $name" "is not installed"
    check "  and nothing was written outside" "$([ -e "$WORK/escaped" ] || [ -e "$WORK/homes/escaped" ] || echo none)" none
  done <<CASES
a member that climbs up|add("tejente-fleet-v9.8.7/../../escaped")
an absolute member|add("$WORK/escaped")
a member outside its folder|add("escaped")
a member of another folder|add("tejente-fleet-v9.8.7-other/escaped")
a symbolic link|add("tejente-fleet-v9.8.7/link", kind=tarfile.SYMTYPE, link="$WORK/escaped")
a hard link|add("tejente-fleet-v9.8.7/link", kind=tarfile.LNKTYPE, link="tejente-fleet-v9.8.7/tejente-fleet")
a device|add("tejente-fleet-v9.8.7/pipe", kind=tarfile.FIFOTYPE)
a name with a new line|add("tejente-fleet-v9.8.7/a\\\\nb")
CASES

  computer incomplete
  tampered incomplete 'members = [(m, d) for m, d in members if not m.name.endswith("server/main.tf")]'
  inst
  refused "FL2 a package that lacks a module" "lacks"
  computer changed_inside
  tampered changed_inside 'members = [(m, d + b"#" if m.name.endswith("release/Caddyfile") else d) for m, d in members]
for m, d in members:
    if d is not None: m.size = len(d)'
  inst
  refused "FL2 a release file inside that does not match" "does not match its checksum"
  computer other_version
  tampered other_version 'members = [(m, d.replace(b"\nVERSION=v9.8.7\n", b"\nVERSION=v1.0.0\n") if d else d) for m, d in members]'
  inst
  refused "FL2 a package whose command is of another release" "not of v9.8.7"

  # what is already there
  FROM_DIR="$WORK/rel"
  computer link
  mkdir -p "$H/.local/bin"
  echo mine >"$H/theirs"
  ln -s "$H/theirs" "$H/.local/bin/tejente-fleet"
  before="$(snap)"
  inst
  check "FL2 a symbolic link where the command goes is not replaced" "$STATUS:$([ "$(snap)" = "$before" ] && echo same)" 1:same
  contains "  saying so" "$OUT" "symbolic link"
  computer somebody
  mkdir -p "$H/.local/bin"
  printf '#!/bin/sh\necho mine\n' >"$H/.local/bin/tejente-fleet"
  before="$(snap)"
  inst
  check "FL2 a file of somebody else is not replaced" "$STATUS:$([ "$(snap)" = "$before" ] && echo same)" 1:same
  contains "  saying so" "$OUT" "was not written by install-fleet.sh"
  computer datalink
  mkdir -p "$H/.local/share" "$H/elsewhere"
  ln -s "$H/elsewhere" "$H/.local/share/tejente-fleet"
  inst
  check "FL2 nor written through a link where its files go" "$STATUS:$(ls -A "$H/elsewhere")" 1:

  # interrupted: a tool that is told to stop the installer when it is about to do its part
  computer stopped
  inst
  before="$(snap)"
  stops() { # <tool> <case pattern of its arguments> <before|after>
    local real
    real="$(PATH=/usr/bin:/bin command -v "$1")"
    rm -rf "$WORK/stops" && mkdir "$WORK/stops"
    {
      printf '#!/bin/sh\nreal="%s"\ncase "$*" in\n  %s)\n' "$real" "$2"
      [ "$3" = before ] || printf '    "$real" "$@"\n'
      printf '    kill -TERM "$PPID"\n    exit 1\n    ;;\nesac\nexec "$real" "$@"\n'
    } >"$WORK/stops/$1"
    chmod +x "$WORK/stops/$1"
    STUBS="$WORK/stops"
  }
  FROM_DIR="$WORK/rel_next" INSTALLER="$WORK/next.sh"
  while IFS='|' read -r tool pattern when; do
    stops "$tool" "$pattern" "$when"
    inst
    STUBS=""
    check "FL2 stopped at $tool ($when): it fails and the version that was there works" \
      "$([ "$STATUS" != 0 ] && echo fails):$(installed version)" "fails:tejente-fleet v9.8.7"
    check "  and nothing is left" "$([ "$(snap)" = "$before" ] && echo same):$(ls -A "$WORK/tmp")" same:
  done <<'STOPS'
tar|*-xzf*|after
cp|*/versions/*|after
chmod|*/.tejente-fleet.*|before
mv|*/.local/bin/tejente-fleet|before
STOPS
  stops mv '*/.local/bin/tejente-fleet' after
  inst
  STUBS=""
  check "FL2 stopped just after the switch: the new one is whole" "$(installed version)" "tejente-fleet v9.9.0"
  INSTALLER="$WORK/rel/install-fleet.sh" FROM_DIR="$WORK/rel"

  # downloads: a stand-in of curl, which serves the release
  mkdir -p "$WORK/curl" "$WORK/serve"
  cp "$WORK/rel/SHA256SUMS" "$WORK/rel/$FLEET_PACKAGE" "$WORK/serve/"
  printf '#!/bin/sh\nserve="%s"\nlog="%s"\n' "$WORK/serve" "$WORK/curl.log" >"$WORK/curl/curl"
  cat >>"$WORK/curl/curl" <<'STUB'
printf '%s\n' "$*" >>"$log"
out="" url="" head=""
while [ $# -gt 0 ]; do
  case "$1" in -o) out="$2"; shift ;; -fsSLI) head=yes ;; https://*) url="$1" ;; esac
  shift
done
if [ -n "$head" ]; then printf '%s' "${url%/latest}/tag/v9.8.7"; exit 0; fi
if [ -f "$serve/cut" ]; then head -c 1000 "$serve/${url##*/}" >"$out"; exit 18; fi
cp "$serve/${url##*/}" "$out"
STUB
  chmod +x "$WORK/curl/curl"
  computer download
  : >"$WORK/curl.log"
  STUBS="$WORK/curl"
  installer_run
  check "FL2 without --from it downloads its release" "$STATUS:$(installed version)" "0:tejente-fleet v9.8.7"
  contains "  from the releases of the repository" "$(cat "$WORK/curl.log")" \
    "https://github.com/tejente/tejente/releases/download/v9.8.7/$FLEET_PACKAGE"
  check "  only by HTTPS, redirects included" \
    "$(grep -cv -- "--proto =https --proto-redir =https --tlsv1.2" "$WORK/curl.log" || true)" 0
  : >"$WORK/curl.log"
  computer latest
  cp "$DEPLOY_DIR/install-fleet.sh" "$WORK/unpinned.sh"
  INSTALLER="$WORK/unpinned.sh"
  installer_run
  check "  an unpinned one asks for the latest" "$STATUS:$(installed version)" "0:tejente-fleet v9.8.7"
  contains "  asking the repository which it is" "$(cat "$WORK/curl.log")" \
    "https://github.com/tejente/tejente/releases/latest"
  check "  that question too only by HTTPS, redirects included" \
    "$(grep -cv -- "--proto =https --proto-redir =https --tlsv1.2" "$WORK/curl.log" || true)" 0
  INSTALLER="$WORK/rel/install-fleet.sh"
  computer cut
  touch "$WORK/serve/cut"
  installer_run
  refused "FL2 a download that was cut" "cannot download"
  rm "$WORK/serve/cut"
  STUBS=""

  # the script itself cut: a download of it that did not end runs nothing
  computer half
  for size in 500 2000 4000 6000 "$(($(wc -c <"$WORK/rel/install-fleet.sh") - 10))"; do
    head -c "$size" "$WORK/rel/install-fleet.sh" >"$WORK/half.sh"
    INSTALLER="$WORK/half.sh"
    inst
    check "FL2 the script cut at $size bytes installs nothing" "$(find "$H" -type f | wc -l)" 0
  done
  INSTALLER="$WORK/rel/install-fleet.sh"

  mkdir -p "$WORK/mac" "$WORK/bsd" "$WORK/root"
  printf '#!/bin/sh\n[ "${1:-}" != -s ] || { echo Darwin; exit 0; }\nexec /usr/bin/uname "$@"\n' >"$WORK/mac/uname"
  printf '#!/bin/sh\n[ "${1:-}" != -s ] || { echo FreeBSD; exit 0; }\nexec /usr/bin/uname "$@"\n' >"$WORK/bsd/uname"
  printf '#!/bin/sh\n[ "${1:-}" != -u ] || { echo 0; exit 0; }\nexec /usr/bin/id "$@"\n' >"$WORK/root/id"
  chmod +x "$WORK/mac/uname" "$WORK/bsd/uname" "$WORK/root/id"
  computer mac
  STUBS="$WORK/mac"
  inst
  check "FL3 on macOS it installs" "$STATUS" 0
  contains "  warning that it was not tried there" "$OUT" "was not tried on macOS"
  computer linux
  STUBS=""
  inst
  check "  and on Linux it does not warn" "$(grep -c macOS <<<"$OUT" || true)" 0
  computer bsd
  STUBS="$WORK/bsd"
  inst
  refused "FL2 another system" "Linux, macOS and WSL"
  computer sudo
  STATUS=0
  # shellcheck disable=SC2086
  OUT="$(env -i PATH="$WORK/root:/usr/bin:/bin" HOME="$H" TMPDIR="$WORK/tmp" SUDO_USER=somebody $IS_SH "$INSTALLER" --from "$WORK/rel" 2>&1)" || STATUS=$?
  refused "FL2 with sudo" "without sudo"
  STUBS=""
done

exit "$failed"

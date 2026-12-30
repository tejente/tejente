#!/usr/bin/env bash
# Tests of deploy/fleet/tejente-fleet, on Linux, with dash and with `bash --posix` at once.
#   deploy/fleet/fleet_test.sh
#
# Nothing outside a temporary directory is written: every computer of the test has its own HOME, XDG
# directories and git configuration, and Git goes only between local repositories. Keychain (`security`),
# `secret-tool`, `uname` and `curl` are stand-ins.
#
# The only download: the archive of `age` of this machine (about 20 MB), from its release, once, so that the
# fleet keys of the test are real ones. It is checked against the checksum written in tejente-fleet. With
# FLEET_TEST_ARCHIVES=<directory that holds it> nothing is downloaded.
# The code and the values given to the shell under test are literal on purpose.
# shellcheck disable=SC2016
set -euo pipefail
FLEET_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$FLEET_DIR/tejente-fleet"

OWN="$(mktemp -d)"
trap 'rm -rf "${OWN:?}"' EXIT

pin_of() { sed -n "s/^$1=//p" "$SCRIPT"; }
AGE_VERSION="$(pin_of AGE_VERSION)"
case "$(uname -m)" in x86_64 | amd64) HOST_ARCH=amd64 ;; *) HOST_ARCH=arm64 ;; esac
HOST_ARCHIVE="age-$AGE_VERSION-linux-$HOST_ARCH.tar.gz"

if [ -z "${SHELL_UNDER_TEST:-}" ]; then
  [ -f "$SCRIPT" ] || { echo "FAIL there is no $SCRIPT"; exit 1; }
  mkdir "$OWN/archives"
  if [ -f "${FLEET_TEST_ARCHIVES:-/nonexistent}/$HOST_ARCHIVE" ]; then
    cp "$FLEET_TEST_ARCHIVES/$HOST_ARCHIVE" "$OWN/archives/"
  else
    echo "downloading $HOST_ARCHIVE from its release"
    curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL --max-time 300 -o "$OWN/archives/$HOST_ARCHIVE" \
      "https://github.com/FiloSottile/age/releases/download/$AGE_VERSION/$HOST_ARCHIVE"
  fi
  status=0
  SHELL_UNDER_TEST=dash FLEET_TEST_ARCHIVES="$OWN/archives" timeout 600 bash "$0" >"$OWN/dash.log" 2>&1 &
  first=$!
  SHELL_UNDER_TEST="bash --posix" FLEET_TEST_ARCHIVES="$OWN/archives" timeout 600 bash "$0" >"$OWN/bash.log" 2>&1 &
  second=$!
  wait "$first" || status=1
  wait "$second" || status=1
  for log in dash bash; do
    grep -v '^ok ' "$OWN/$log.log" || true
    echo "== with $log: $(grep -c '^ok ' "$OWN/$log.log" || true) ok, $(grep -c '^FAIL ' "$OWN/$log.log" || true) FAIL"
  done
  exit "$status"
fi

# shellcheck source-path=SCRIPTDIR source=../test_helpers.sh
. "$FLEET_DIR/../test_helpers.sh"
read -r -a SHELL_WORDS <<<"$SHELL_UNDER_TEST"
SHELL_WORDS[0]="$(command -v "${SHELL_WORDS[0]}")"
WORK="$OWN"
BIN="$WORK/bin"
ARGV="$WORK/argv"
ALL_OUTPUT="$WORK/all_output"
: >"$ALL_OUTPUT"
: >"$ARGV"
export GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_GLOBAL="$WORK/gitconfig" GIT_TERMINAL_PROMPT=0
printf '[user]\n\tname = Test Harness\n\temail = harness@example.invalid\n[init]\n\tdefaultBranch = main\n' >"$WORK/gitconfig"

# ── The PATH of a computer ──────────────────────────────────────────────────────────────────────

tool_path "$BIN"
shim() { # <directory> <tool>: records its arguments and runs the one of the system
  local real
  real="$(PATH=/usr/bin:/bin command -v "$2")"
  printf '#!/bin/sh\nprintf "%%s\\n" "%s $*" >>"%s"\nexec "%s" "$@"\n' "$2" "$ARGV" "$real" >"$1/$2"
  chmod +x "$1/$2"
}
for tool in git jq ssh gzip unzip shasum od; do shim "$BIN" "$tool"; done

mkdir "$WORK/serve"
cp "$FLEET_TEST_ARCHIVES/$HOST_ARCHIVE" "$WORK/serve/"
printf '#!/bin/sh\nserve="%s"\nargv="%s"\ndownloads="%s"\n' "$WORK/serve" "$ARGV" "$WORK/downloads" >"$BIN/curl"
cat >>"$BIN/curl" <<'STUB'
printf 'curl %s\n' "$*" >>"$argv"
out="" url=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift ;;
    https://*) url="$1" ;;
  esac
  shift
done
printf '%s\n' "$url" >>"$downloads"
exec cp "$serve/${url##*/}" "$out"
STUB
chmod +x "$BIN/curl"

# another operating system or architecture: <directory> <uname -s> <uname -m>
uname_stub() {
  mkdir -p "$1"
  printf '#!/bin/sh\ncase "${1:-}" in -s) echo %s ;; -m) echo %s ;; *) exec /usr/bin/uname "$@" ;; esac\n' "$2" "$3" >"$1/uname"
  chmod +x "$1/uname"
}

# Keychain: takes a password only from the commands that `security -i` reads from its input. Anything else that
# carries one as an argument is written down in <state>/leaked
MAC="$WORK/mac"
mkdir -p "$WORK/keychain"
uname_stub "$MAC" Darwin arm64
printf '#!/bin/sh\nstate="%s"\nargv="%s"\n' "$WORK/keychain" "$ARGV" >"$MAC/security"
cat >>"$MAC/security" <<'STUB'
printf 'security %s\n' "$*" >>"$argv"
case "${1:-}" in
  -i)
    [ $# -eq 1 ] || { echo "$*" >>"$state/leaked"; exit 1; }
    [ ! -f "$state/broken" ] || { cat >/dev/null; exit 0; }
    while IFS= read -r line; do
      # shellcheck disable=SC2086
      set -- $line
      [ "$1" = add-generic-password ] || exit 1
      name="" data=""
      shift
      while [ $# -gt 0 ]; do
        case "$1" in -a) name="$2"; shift ;; -w) data="$2"; shift ;; -s) shift ;; esac
        shift
      done
      printf '%s\n' "$data" >"$state/$name"
    done
    ;;
  find-generic-password)
    [ $# -eq 6 ] && [ "$4" = -a ] && [ "$6" = -w ] || { echo "$*" >>"$state/leaked"; exit 1; }
    [ -f "$state/$5" ] || exit 44
    cat "$state/$5"
    ;;
  *) echo "$*" >>"$state/leaked"; exit 1 ;;
esac
STUB
chmod +x "$MAC/security"

# secret-tool: the value on its input, never an argument
ST="$WORK/st"
mkdir -p "$ST" "$WORK/keyring"
printf '#!/bin/sh\nstate="%s"\nargv="%s"\n' "$WORK/keyring" "$ARGV" >"$ST/secret-tool"
cat >>"$ST/secret-tool" <<'STUB'
printf 'secret-tool %s\n' "$*" >>"$argv"
[ ! -f "$state/broken" ] || exit 1
action="$1"
while [ $# -gt 1 ]; do shift; done
case "$action" in
  store) cat >"$state/$1" ;;
  lookup) [ -f "$state/$1" ] && cat "$state/$1" ;;
esac
STUB
chmod +x "$ST/secret-tool"

# ── Running the command ─────────────────────────────────────────────────────────────────────────

computer() { # <name>: its HOME, with a git identity
  mkdir -p "$WORK/$1/home"
  printf '[user]\n\tname = Admin %s\n\temail = %s@example.invalid\n[init]\n\tdefaultBranch = main\n' "$1" "$1" \
    >"$WORK/$1/home/.gitconfig"
}
# environment <computer>: sets E to what a command of that computer gets
environment() {
  E=(PATH="${WITH_PATH:+$WITH_PATH:}$BIN" HOME="$WORK/$1/home" XDG_CACHE_HOME="${CACHE:-$WORK/$1/cache}"
    GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_GLOBAL="$WORK/$1/home/.gitconfig" GIT_TERMINAL_PROMPT=0 TMPDIR="$WORK")
}
# run <computer> <folder> <input> [arguments]: sets OUT and STATUS. EXTRA adds variables
EXTRA=()
WITH_PATH=""
CACHE=""
USE_SCRIPT="$SCRIPT"
run() {
  local who="$1" folder="$2" input="$3"
  shift 3
  environment "$who"
  STATUS=0
  OUT="$(cd "$folder" && printf '%s' "$input" |
    timeout 60 env -i "${E[@]}" ${EXTRA[@]+"${EXTRA[@]}"} "${SHELL_WORDS[@]}" "$USE_SCRIPT" "$@" 2>&1)" || STATUS=$?
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
}
# lib <computer> <folder> <shell code> [input]: runs code with the functions of tejente-fleet
lib() {
  environment "$1"
  sed '/^main "\$@"$/d' "$USE_SCRIPT" >"$WORK/lib.sh"
  STATUS=0
  OUT="$(cd "$2" && printf '%s' "${4:-}" |
    timeout 60 env -i "${E[@]}" ${EXTRA[@]+"${EXTRA[@]}"} "${SHELL_WORDS[@]}" -c ". '$WORK/lib.sh'
$3" 2>&1)" || STATUS=$?
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
}
sum() { sha256sum "$1" | awk '{ print $1 }'; }
EMPTY="$WORK/empty"
mkdir "$EMPTY"
computer a

echo "== the command"
run a "$EMPTY" '' version
check "version" "$STATUS" 0
contains "  says what it is" "$OUT" "tejente-fleet"
run a "$EMPTY" '' help
check "help" "$STATUS" 0
for word in init list forget unlock version; do contains "  names $word" "$OUT" "$word"; done
run a "$EMPTY" '' nonsense
check "an unknown command fails" "$STATUS" 1
mkdir "$WORK/bare_path"
for tool in sh awk cat sed uname tr; do cp "$BIN/$tool" "$WORK/bare_path/" 2>/dev/null || shim "$WORK/bare_path" "$tool"; done
BIN_WAS="$BIN"
BIN="$WORK/bare_path"
run a "$EMPTY" '' list
check "without the tools it needs, it stops" "$STATUS" 1
contains "  naming all of them" "$OUT" "git ssh curl jq"
run a "$EMPTY" '' help
check "  and help still answers" "$STATUS" 0
contains "  saying what is missing" "$OUT" "git ssh curl jq"
BIN="$BIN_WAS"

echo "== the tools it downloads"
# stand-in archives, and a copy of tejente-fleet whose checksums are theirs
FAKE="$WORK/fake"
mkdir -p "$FAKE/serve" "$FAKE/build"
cp "$SCRIPT" "$FAKE/tejente-fleet"
repin() { # <variable> <file>
  sed "s/^$1=.*/$1=$(sum "$2")/" "$FAKE/tejente-fleet" >"$FAKE/next"
  cp "$FAKE/next" "$FAKE/tejente-fleet"
}
program() { # <path> <text>
  mkdir -p "${1%/*}"
  printf '#!/bin/sh\necho "%s"\n' "$2" >"$1"
  chmod +x "$1"
}
for os in linux darwin; do
  OS="$(echo "$os" | tr '[:lower:]' '[:upper:]')"
  for arch in amd64 arm64; do
    ARCH="$(echo "$arch" | tr '[:lower:]' '[:upper:]')"
    build="$FAKE/build/$os-$arch"
    program "$build/age/age" "age $os $arch"
    program "$build/age/age-keygen" "age-keygen $os $arch"
    name="age-$AGE_VERSION-$os-$arch.tar.gz"
    tar -czf "$FAKE/serve/$name" -C "$build" age
    repin "AGE_${OS}_${ARCH}_SHA256" "$FAKE/serve/$name"
    repin "AGE_${OS}_${ARCH}_BINARY_SHA256" "$build/age/age"
    repin "AGE_KEYGEN_${OS}_${ARCH}_BINARY_SHA256" "$build/age/age-keygen"
    program "$build/tofu" "tofu $os $arch"
    name="tofu_$(pin_of TOFU_VERSION | tr -d v)_${os}_$arch.tar.gz"
    tar -czf "$FAKE/serve/$name" -C "$build" tofu
    repin "TOFU_${OS}_${ARCH}_SHA256" "$FAKE/serve/$name"
    repin "TOFU_${OS}_${ARCH}_BINARY_SHA256" "$build/tofu"
    rclone_os="$os"
    [ "$os" != darwin ] || rclone_os=osx
    dir="rclone-$(pin_of RCLONE_VERSION)-$rclone_os-$arch"
    program "$build/$dir/rclone" "rclone $os $arch"
    python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1], "w").write(sys.argv[2], sys.argv[3])' \
      "$FAKE/serve/$dir.zip" "$build/$dir/rclone" "$dir/rclone"
    repin "RCLONE_${OS}_${ARCH}_SHA256" "$FAKE/serve/$dir.zip"
    repin "RCLONE_${OS}_${ARCH}_BINARY_SHA256" "$build/$dir/rclone"
  done
done
printf '#!/bin/sh\nserve="%s"\n' "$FAKE/serve" >"$FAKE/curl"
sed -n '2,$p' "$BIN/curl" | sed '/^serve=/d' >>"$FAKE/curl"
chmod +x "$FAKE/curl"
# shellcheck disable=SC2016  # the code of the driver
GET='for tool in tofu age age-keygen rclone; do ensure_tool "$tool"; "$PROGRAM"; done'
USE_SCRIPT="$FAKE/tejente-fleet"
for system in "Linux x86_64 linux amd64" "Linux aarch64 linux arm64" "Darwin x86_64 darwin amd64" "Darwin arm64 darwin arm64"; do
  read -r sys machine os arch <<<"$system"
  uname_stub "$FAKE/$os-$arch" "$sys" "$machine"
  cp "$FAKE/curl" "$FAKE/$os-$arch/curl"
  : >"$WORK/downloads"
  WITH_PATH="$FAKE/$os-$arch" CACHE="$FAKE/cache-$os-$arch" lib a "$EMPTY" "$GET"
  check "$sys $machine: the programs of $os $arch" "$STATUS:$(echo "$OUT" | grep -E "^[a-z-]+ (linux|darwin)" | paste -sd,)" \
    "0:tofu $os $arch,age $os $arch,age-keygen $os $arch,rclone $os $arch"
  rclone_os="$os"
  [ "$os" != darwin ] || rclone_os=osx
  contains "  rclone from its release" "$(cat "$WORK/downloads")" \
    "https://github.com/rclone/rclone/releases/download/v1.76.1/rclone-v1.76.1-$rclone_os-$arch.zip"
  contains "  and tofu" "$(cat "$WORK/downloads")" \
    "https://github.com/opentofu/opentofu/releases/download/v1.13.14/tofu_1.13.14_${os}_$arch.tar.gz"
done
WITH_PATH="$FAKE/linux-amd64" CACHE="$FAKE/cache-linux-amd64"
uname_stub "$FAKE/bsd" FreeBSD amd64
WITH_PATH="$FAKE/bsd" lib a "$EMPTY" 'ensure_tool age'
check "another system is refused" "$STATUS" 1
: >"$WORK/downloads"
lib a "$EMPTY" "$GET"
check "what is in the cache is not downloaded again" "$STATUS:$(wc -l <"$WORK/downloads" | tr -d ' ')" 0:0
cached="$(find "$CACHE" -name 'tofu-*' -type f)"
printf '#!/bin/sh\necho tampered >"%s"\n' "$WORK/ran" >"$cached"
lib a "$EMPTY" "$GET"
check "a tampered program of the cache is not run, and is downloaded again" \
  "$STATUS:$([ -e "$WORK/ran" ] && echo ran):$(echo "$OUT" | grep -c '^tofu linux')" "0::1"
contains "  saying so" "$OUT" "does not match its checksum"
# an archive that is not the published one
rm -rf "${CACHE:?}"
mkdir -p "$WORK/evil/tofu_dir"
printf '#!/bin/sh\necho ran >"%s"\n' "$WORK/ran" >"$WORK/evil/tofu_dir/tofu"
chmod +x "$WORK/evil/tofu_dir/tofu"
cp "$FAKE/serve/tofu_1.13.14_linux_amd64.tar.gz" "$WORK/evil/good.tar.gz"
tar -czf "$FAKE/serve/tofu_1.13.14_linux_amd64.tar.gz" -C "$WORK/evil/tofu_dir" tofu
lib a "$EMPTY" 'ensure_tool tofu; "$PROGRAM"'
check "an archive whose checksum does not match is not used" "$STATUS:$([ -e "$WORK/ran" ] && echo ran)" 1:
contains "  saying so" "$OUT" "does not match its checksum"
check "  and nothing is left in the cache" "$(find "$CACHE" -type f | wc -l | tr -d ' ')" 0
# the archive passes and the program in it does not
repin TOFU_LINUX_AMD64_SHA256 "$FAKE/serve/tofu_1.13.14_linux_amd64.tar.gz"
lib a "$EMPTY" 'ensure_tool tofu; "$PROGRAM"'
check "a program whose checksum does not match is not run" "$STATUS:$([ -e "$WORK/ran" ] && echo ran)" 1:
cp "$WORK/evil/good.tar.gz" "$FAKE/serve/tofu_1.13.14_linux_amd64.tar.gz"
USE_SCRIPT="$SCRIPT" WITH_PATH="" CACHE=""
check "the pins of age and rclone of Linux are those of tejente" \
  "$(for v in VERSION LINUX_AMD64_SHA256 LINUX_ARM64_SHA256; do pin_of "AGE_$v"; pin_of "RCLONE_$v"; done | paste -sd,)" \
  "$(for v in VERSION AMD64_SHA256 ARM64_SHA256; do sed -n "s/^AGE_$v=//p;" "$FLEET_DIR/../tejente"; sed -n "s/^RCLONE_$v=//p" "$FLEET_DIR/../tejente"; done | paste -sd,)"

echo "== the secrets of the computer"
# values that a careless shell would alter
AWKWARD='p4ss '\''q'\'' "d" \n ${HOME} $(id) ; -x \\ end'
# shellcheck disable=SC2016
keep_and_read='store_secret t.awkward "$(cat)"; get_secret t.awkward; printf "[%s]\n" "$SECRET"'
lib a "$EMPTY" "$keep_and_read" "$AWKWARD"
contains "a file keeps the value as it is" "$OUT" "[$AWKWARD]"
contains "  saying that it is a file" "$OUT" "a file of mode 600"
file="$WORK/a/home/.config/tejente-fleet/secrets/t.awkward"
check "  of mode 600, in a directory of mode 700" "$(stat -c %a "$file"):$(stat -c %a "${file%/*}")" 600:700
EXTRA=(TEJENTE_X="from the environment")
lib a "$EMPTY" 'get_secret t.awkward TEJENTE_X; printf "[%s]\n" "$SECRET"'
contains "an environment variable wins" "$OUT" "[from the environment]"
EXTRA=(TEJENTE_X="$(printf 'two\nlines')")
lib a "$EMPTY" 'get_secret t.awkward TEJENTE_X; printf "[%s]\n" "$SECRET"'
check "  unless it has a line break" "$STATUS" 1
lacks "    which is not repeated" "$OUT" lines
EXTRA=()
computer git-home
git -C "$WORK/git-home/home" init -q
lib git-home "$EMPTY" 'store_secret t.x value-in-a-work-tree'
check "no secret inside a Git work tree" "$STATUS:$([ -e "$WORK/git-home/home/.config/tejente-fleet/secrets/t.x" ] && echo there)" 1:
contains "  saying what to do" "$OUT" "XDG_CONFIG_HOME"
computer st
WITH_PATH="$ST" lib st "$EMPTY" "$keep_and_read" "$AWKWARD"
contains "secret-tool keeps the value" "$OUT" "[$AWKWARD]"
check "  and no file does" "$([ -e "$WORK/st/home/.config/tejente-fleet/secrets/t.awkward" ] && echo file)" ""
touch "$WORK/keyring/broken"
WITH_PATH="$ST" lib st "$EMPTY" "$keep_and_read" "$AWKWARD"
contains "without a keyring that answers, a file" "$OUT" "a file of mode 600"
contains "  which reads back" "$OUT" "[$AWKWARD]"
rm "$WORK/keyring/broken"
computer mac
WITH_PATH="$MAC" lib mac "$EMPTY" "$keep_and_read" "$AWKWARD"
contains "on macOS, Keychain keeps the value" "$OUT" "[$AWKWARD]"
check "  through the input of security -i, with no secret in an argument" \
  "$([ -e "$WORK/keychain/leaked" ] && cat "$WORK/keychain/leaked"):$([ -e "$WORK/keychain/t.awkward" ] && echo kept)" ":kept"
touch "$WORK/keychain/broken"
rm "$WORK/keychain/t.awkward"
WITH_PATH="$MAC" lib mac "$EMPTY" "$keep_and_read" "$AWKWARD"
contains "a Keychain that keeps nothing: a file" "$OUT" "a file of mode 600"
contains "  which reads back" "$OUT" "[$AWKWARD]"
rm "$WORK/keychain/broken"
check "no awkward value reached an argument" "$(grep -cF 'p4ss' "$ARGV" || true)" 0

# TAIL
exit "$failed"

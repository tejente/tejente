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
# The shells are those of FLEET_TEST_SHELLS, separated by "|" (by default dash and `bash --posix`; on macOS its own
# /bin/sh). Parts run FLEET_TEST_JOBS at a time (by default twice the processors).
#
# On macOS, which this was never run on, the tests themselves need GNU tools on the PATH (bash 4 or later,
# coreutils, findutils, sed, tar and grep), and the stand-in of a server, which is a Linux one, takes them from
# FLEET_TEST_SERVER_PATH. What tejente-fleet runs there is still what macOS has.
# The code and the values given to the shell under test are literal on purpose.
# shellcheck disable=SC2016
set -euo pipefail
FLEET_DIR="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$FLEET_DIR/tejente-fleet"

OWN="$(mktemp -d)"
trap 'rm -rf "${OWN:?}"' EXIT
# as `pwd -P` gives it: on macOS the temporary directory is reached by a link into /private
OWN="$(cd "${OWN:?}" && pwd -P)"

pin_of() { sed -n "s/^$1=//p" "$SCRIPT"; }
AGE_VERSION="$(pin_of AGE_VERSION)"
case "$(uname -m)" in x86_64 | amd64) HOST_ARCH=amd64 ;; *) HOST_ARCH=arm64 ;; esac
case "$(uname -s)" in Darwin) HOST_OS=darwin ;; *) HOST_OS=linux ;; esac
HOST_ARCHIVE="age-$AGE_VERSION-$HOST_OS-$HOST_ARCH.tar.gz"
if [ "$HOST_OS" = darwin ] && ! { command -v timeout >/dev/null && command -v sha256sum >/dev/null &&
  date -d now >/dev/null 2>&1 && [ "${BASH_VERSINFO[0]}" -ge 4 ]; }; then
  echo "FAIL on macOS these tests need GNU tools and bash 4 on the PATH: see the head of this file"
  exit 1
fi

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
  status=0 pids=()
  default_shells="dash|bash --posix"
  [ "$HOST_OS" != darwin ] || default_shells=/bin/sh
  IFS='|' read -r -a shells <<<"${FLEET_TEST_SHELLS:-$default_shells}"
  shell_names=()
  # A few parts at once and not all: with all of them together each takes as long as the whole run, which is what
  # its `timeout` counts, and they are slower in all. First those that mostly wait
  jobs_at_once="${FLEET_TEST_JOBS:-$(($(getconf _NPROCESSORS_ONLN) * 2))}"
  for under in "${shells[@]}"; do
    shell="${under%% *}"
    shell="${shell##*/}"
    shell_names+=("$shell")
  done
  # store first: it waits more than it computes, and started last it would end the run by itself
  for part in store safety droplet rebuild corrections backup base create cloud destroy recovery removal billing restore prepare open mail; do
    for i in "${!shells[@]}"; do
      while [ "$(jobs -rp | wc -l)" -ge "$jobs_at_once" ]; do sleep 0.2; done
      SHELL_UNDER_TEST="${shells[i]}" PART="$part" FLEET_TEST_ARCHIVES="$OWN/archives" timeout 600 bash "$0" \
        >"$OWN/${shell_names[i]}-$part.log" 2>&1 &
      pids+=($!)
    done
  done
  for pid in "${pids[@]}"; do wait "$pid" || status=1; done
  for shell in "${shell_names[@]}"; do
    cat "$OWN/$shell"-*.log >"$OWN/$shell.log"
    grep -v '^ok ' "$OWN/$shell.log" || true
    echo "== with $shell: $(grep -c '^ok ' "$OWN/$shell.log" || true) ok, $(grep -c '^FAIL ' "$OWN/$shell.log" || true) FAIL"
  done
  exit "$status"
fi

# shellcheck source-path=SCRIPTDIR source=../test_helpers.sh
. "$FLEET_DIR/../test_helpers.sh"
PART="${PART:-base}"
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
  real="$(PATH=/usr/bin:/bin command -v "$2")" || return 0
  printf '#!/bin/sh\nprintf "%%s\\n" "%s $*" >>"%s"\nexec "%s" "$@"\n' "$2" "$ARGV" "$real" >"$1/$2"
  chmod +x "$1/$2"
}
for tool in git jq ssh gzip unzip shasum od mkfifo; do shim "$BIN" "$tool"; done

# OpenRouter: says whether a key works. A key with `refused` in it does not, and <work>/openrouter_down is no answer.
# No test reaches the real one
cat >"$WORK/openrouter" <<STUB
#!/bin/sh
config="\$(cat)"
case "\$config" in *'/domains?limit='*) printf '%s\n' "\$config" | sh "$WORK/resend"; exit \$? ;; esac
printf '%s\n' "\$config" | sed -n 's/^url = "\(.*\)"\$/\1/p' >>"$WORK/openrouter_asked"
[ ! -f "$WORK/openrouter_down" ] || { printf 000; exit 7; }
case "\$config" in *refused*) printf 401 ;; *forbidden*) printf 403 ;; *) printf 200 ;; esac
STUB
chmod +x "$WORK/openrouter"

# Resend: the list of domains, as its documentation answers each key. What a key holds chooses the answer, and
# <work>/resend_down is no answer. No test reaches the real one
cat >"$WORK/resend" <<STUB
config="\$(cat)"
printf '%s\n' "\$config" | sed -n 's/^url = "\(.*\)"\$/\1/p' >>"$WORK/resend_asked"
[ ! -f "$WORK/resend_down" ] || { printf '\n000'; exit 7; }
error() { printf '{"statusCode":%s,"name":"%s","message":"%s"}\n%s' "\$1" "\$2" "\$3" "\$1"; }
case "\$config" in
  *re_refused*) error 400 validation_error 'API key is invalid' ;;
  *re_inactive*) error 403 restricted_api_key 'API key is not active.' ;;
  *re_suspended*) error 403 suspended_api_key 'API key is suspended.' ;;
  *re_invalid*) error 403 invalid_api_key 'API key is invalid.' ;;
  *re_sendonly*) error 401 restricted_api_key 'This API key is restricted to only send emails.' ;;
  *re_forbidden*) printf '<html>blocked</html>\n403' ;;
  *re_limited*) error 429 rate_limit_exceeded 'Too many requests.' ;;
  *) printf '%s\n200' '{"object":"list","has_more":false,"data":[{"name":"Example.org","status":"verified"},{"name":"pending.example.org","status":"pending"}]}' ;;
esac
STUB

mkdir "$WORK/serve"
cp "$FLEET_TEST_ARCHIVES/$HOST_ARCHIVE" "$WORK/serve/"
printf '#!/bin/sh\nserve="%s"\nargv="%s"\ndownloads="%s"\n' "$WORK/serve" "$ARGV" "$WORK/downloads" >"$BIN/curl"
printf 'openrouter="%s"\n' "$WORK/openrouter" >>"$BIN/curl"
cat >>"$BIN/curl" <<'STUB'
printf 'curl %s\n' "$*" >>"$argv"
# the question about a key, and what goes to this computer
case " $* " in
  *" --config - "*) exec "$openrouter" ;;
  *" http://127.0.0.1:"* | *" http://[::1]:"*) exec /usr/bin/curl "$@" ;;
esac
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
  # `$(...; echo .)` keeps the empty answers at the end
  input="${input%.}"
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

# ── What the parts share ─────────────────────────────────────────────────────────────────────

TOKEN='dop_v1_t0ken '\''q'\'' "d" \n $HOME end'
WRITE_ID='WRITEID-0123456789'
WRITE_SECRET='wr1te/secret+$(id) value'
READ_ID='READID-9876543210'
READ_SECRET='r3ad\secret;value=='
SECRETS=("$TOKEN" "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET")
SSH_KEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGtlc3RrZXl0ZXN0a2V5dGVzdGtleXRlc3RrZXl0ZXN0 me "laptop" \ one'
BARE="$WORK/remote.git"
git init -q --bare "$BARE"
clone() { # <computer> [folder]
  computer "$1"
  git clone -q "$BARE" "$WORK/$1/${2:-fleet}" 2>/dev/null
}
new_digitalocean() { # <account> [domain]
  printf '%s\n' "$1" digitalocean fra1 "$TOKEN" "${2-example.org}" "$SSH_KEY" '' \
    copies https://s3.example.org eu-central /acme/ "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" '' '' '' '' ''
}
# what a folder holds, to prove that nothing was written in it
snapshot() { (cd "$1" && find . -path ./.git -prune -o -type f -exec sha256sum {} + | sort && { git rev-parse HEAD 2>/dev/null || true; }); }
remote_files() { git -C "$BARE" ls-tree -r --name-only main 2>/dev/null | paste -sd' '; }

# the records that `create` will write (SPRINT-171)
new_instances() { # <computer> <folder> <account> <name>...
  local who="$1" folder="$2" account="$3" name
  shift 3
  for name in "$@"; do
    lib "$who" "$folder" "open_fleet; new_instance $name $account"
    check "a record for $name" "$STATUS" 0
    [ "$STATUS" = 0 ] || echo "$OUT"
  done
}
pull() { git -C "$1" pull -q --ff-only; }
remote_has() { git -C "$BARE" cat-file -e "main:$1" 2>/dev/null && echo yes; }
clean() { git -C "$1" status --porcelain --untracked-files=no; }
# hold <computer> <folder> <name>: forget, stopped at its question with the lock taken. Sets HELD, its process
FIFO="$WORK/answers"
mkfifo "$FIFO"
exec 7<>"$FIFO"
hold() {
  environment "$1"
  : >"$WORK/held.log"
  (cd "$2" && exec env -i "${E[@]}" "${SHELL_WORDS[@]}" "$SCRIPT" forget "$3" <"$FIFO" >"$WORK/held.log" 2>&1 7>&-) &
  HELD=$!
  # until it asks: the lock is taken and pushed by then
  for _ in $(seq 300); do
    ! grep -q 'y/N' "$WORK/held.log" || return 0
    sleep 0.1
  done
  echo "FAIL forget $3 never asked: $(cat "$WORK/held.log")"
  failed=1
}
ended() { # waits for the held process: sets STATUS
  STATUS=0
  wait "$HELD" 2>/dev/null || STATUS=$?
  cat "$WORK/held.log" >>"$ALL_OUTPUT"
}

# ── Fleets of their own for what follows ────────────────────────────────────────────────────────

# new_fleet <computer> [git]: a folder with the account acme; F is the folder and FB its remote
new_fleet() {
  computer "$1"
  F="$WORK/$1/fleet" FB="$WORK/$1.git"
  if [ "${2:-}" = git ]; then
    git init -q --bare "$FB"
    git clone -q "$FB" "$F" 2>/dev/null
  else
    mkdir -p "$F"
  fi
  run "$1" "$F" "$(new_digitalocean acme; echo .)" init
  [ "$STATUS" = 0 ] || { echo "FAIL the fleet of $1: $OUT"; failed=1; }
}
add_account() { run "$1" "$2" "$(printf '%s\n' "$3" server '' "$SSH_KEY" '' ''; echo .)" init; }
# a git that runs the lines of a hook before the one of the system
git_stand_in() { # <directory> <lines of sh>
  mkdir -p "$1"
  printf '#!/bin/sh\nreal="%s"\n%s\nexec "$real" "$@"\n' "$BIN/git" "$2" >"$1/git"
  chmod +x "$1/git"
}
victim_is_whole() { [ "$(cat "$WORK/victim/file" 2>/dev/null)" = precious ] && [ "$(ls -A "$WORK/victim")" = file ] && echo whole; }
mkdir "$WORK/victim"
echo precious >"$WORK/victim/file"

if [ "$PART" = base ]; then
echo "== the command"
run a "$EMPTY" '' version
check "version" "$STATUS" 0
contains "  says what it is" "$OUT" "tejente-fleet"
run a "$EMPTY" '' help
check "help" "$STATUS" 0
for word in init create list ssh forget unlock version; do contains "  names $word" "$OUT" "$word"; done
run a "$EMPTY" '' nonsense
check "an unknown command fails" "$STATUS" 1
uname_stub "$WORK/darwin" Darwin arm64
WITH_PATH="$WORK/darwin" run a "$EMPTY" '' version
contains "FL3 on macOS it warns that it was not tried there" "$OUT" "was not tried on macOS"
contains "  and goes on" "$STATUS:$OUT" "tejente-fleet dev"
run a "$EMPTY" '' version
[ "$HOST_OS" != linux ] || check "  and on Linux it does not warn" "$(grep -c macOS <<<"$OUT" || true)" 0

# FL4: the guide against `help`. A command is what is written as code: a line of a block, or between back quotes
guide_against_help() { # <guide> <file with the output of help>: the differences, one a line
  python3 -I - "$1" "$2" <<'PY'
import re, sys

guide, told = (open(path, encoding="utf-8").read() for path in sys.argv[1:3])
helped, command = {}, None
for line in told.splitlines():
    found = re.match(r"  tejente-fleet (\S+)(.*)", line)
    if found:
        command = found[1]
        helped[command] = set(re.findall(r"--[a-z-]+", found[2]))
    elif command and line.startswith("   "):
        helped[command] |= set(re.findall(r"--[a-z-]+", line))
    else:
        command = None

code, block = [], False
for line in guide.replace("\\\n", " ").splitlines():
    if line.lstrip().startswith("```"):
        block = not block
    elif block:
        code.append(line)
    else:
        code += re.findall(r"`([^`]+)`", line)

used = {}
for piece in code:
    found = re.search(r"(?:^|\s)tejente-fleet +([a-z<][^ ]*)(.*)", piece.split(" #")[0])
    if found and not found[1].startswith("<"):
        used.setdefault(found[1], set()).update(re.findall(r"--[a-z-]+", found[2]))

for command in sorted(used):
    if command not in helped:
        print(f"the guide names the command {command}, which help does not list")
    else:
        for option in sorted(used[command] - helped[command]):
            print(f"the guide gives {command} the option {option}, which help does not list")
for command in sorted(helped):
    if command not in used:
        print(f"the guide does not show the command {command}")
    else:
        for option in sorted(helped[command] - used[command]):
            print(f"the guide does not show the option {option} of {command}")
PY
}
run a "$EMPTY" '' help
printf '%s\n' "$OUT" >"$WORK/help"
printf '%s\n' 'Run `tejente-fleet nope` or `tejente-fleet list --all`.' '```bash' 'tejente-fleet version' '```' >"$WORK/wrong.md"
wrong="$(guide_against_help "$WORK/wrong.md" "$WORK/help")"
contains "FL4 the comparison finds a command that help does not list" "$wrong" "the command nope"
contains "  an option it does not list" "$wrong" "the option --all"
contains "  a command the guide does not show" "$wrong" "does not show the command destroy"
printf '%s\n' '`tejente-fleet destroy acme`' >"$WORK/wrong.md"
contains "  and an option" "$(guide_against_help "$WORK/wrong.md" "$WORK/help")" "does not show the option --without-backup of destroy"
check "FL4 every command and option of docs/FLEET.md is in help, and every one of help is in the guide" \
  "$(guide_against_help "$FLEET_DIR/../../docs/FLEET.md" "$WORK/help" 2>&1)" ""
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

echo '== case in $( ) for bash 3.2'
# bash 3.2, the sh of macOS, fails to parse a pattern of `case` with no leading "(" inside $( ). This finds them;
# bash 3.2 itself is not run by these tests
bare_patterns() { # <script>: the lines of such patterns
  python3 -I - "$1" <<'PY'
import re, sys

text = open(sys.argv[1]).read()
i, line, stack, found, heredocs = 0, 1, [["code", ""]], [], []
while i < len(text):
    c, frame = text[i], stack[-1]
    boundary = i == 0 or text[i - 1] in " \t\n;&|()"
    if c == "\n":
        line += 1
        i += 1
        while heredocs:
            end = text.find("\n" + heredocs.pop(0) + "\n", i - 1)
            line += text.count("\n", i, end + 1) + 1
            i = text.find("\n", end + 1) + 1
        continue
    if c == "\\":
        line += text[i + 1 : i + 2] == "\n"
        i += 2
        continue
    if frame[0] == "dq":
        if c == '"':
            stack.pop()
        elif text.startswith("$((", i):
            stack += [["arith", ""], ["arith", ""]]
            i += 2
        elif text.startswith("$(", i):
            stack.append(["code", "sub"])
            i += 1
        i += 1
        continue
    if frame[0] == "pattern":
        if c in " \t":
            i += 1
        elif c == "#":
            i = text.index("\n", i)
        elif re.match(r"esac\b", text[i:]):
            stack.pop()
            i += 4
        else:
            if c != "(" and any(f[1] == "sub" for f in stack):
                found.append(str(line))
            # to the ")" that ends the pattern
            quote = ""
            while quote or text[i] != ")":
                if text[i] == "\\" and quote != "'":
                    i += 1
                elif text[i] == quote:
                    quote = ""
                elif not quote and text[i] in "'\"":
                    quote = text[i]
                line += text[i] == "\n"
                i += 1
            i += 1
            stack[-1] = ["body", ""]
        continue
    if c == "#" and boundary:
        end = text.find("\n", i)
        i = len(text) if end < 0 else end
    elif c == "'":
        end = text.index("'", i + 1)
        line += text.count("\n", i, end)
        i = end + 1
    elif c == '"':
        stack.append(["dq", ""])
        i += 1
    elif text.startswith("<<", i):
        word = re.match(r"<<-?\s*\\?['\"]?(\w+)['\"]?", text[i:])
        if word:
            heredocs.append(word.group(1))
            i += word.end()
        else:
            i += 2
    elif text.startswith("$((", i):
        stack += [["arith", ""], ["arith", ""]]
        i += 3
    elif text.startswith("$(", i):
        stack.append(["code", "sub"])
        i += 2
    elif text.startswith(";;", i) and frame[0] == "body":
        stack[-1] = ["pattern", ""]
        i += 2
    elif boundary and re.match(r"case[ \t]", text[i:]):
        stack.append(["head", ""])
        i += 4
    elif frame[0] == "head" and boundary and re.match(r"in\b", text[i:]):
        stack[-1] = ["pattern", ""]
        i += 2
    elif frame[0] == "body" and boundary and re.match(r"esac\b", text[i:]):
        stack.pop()
        i += 4
    elif c == "(":
        stack.append(["arith" if frame[0] == "arith" else "paren", ""])
        i += 1
    elif c == ")" and len(stack) > 1:
        stack.pop()
        i += 1
    else:
        i += 1
if len(stack) != 1:
    found.append("unread:" + "/".join(f[0] for f in stack[1:4]))
print(" ".join(found))
PY
}
printf '%s\n' 'a="$(case "$1" in x) echo ")" ;; (y) : ;; esac)"' 'case $a in z) : ;; esac' 'b=$(' '  # a )' \
  '  case $1 in' '    (a) ;;' '    b | c) ;;' '  esac' ')' >"$WORK/sample.sh"
check 'the check finds them, and only inside $( )' "$(bare_patterns "$WORK/sample.sh")" "1 7"
check "tejente-fleet has none" "$(bare_patterns "$SCRIPT")" ""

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

echo "== init"
clone a
A="$WORK/a/fleet"
printf 'OPENROUTER_API_KEY=sk-or-left-behind\n' >"$A/.env"
echo notes >"$A/notes.txt"
# hooks, signing and ignores of the user's Git
mkdir "$WORK/a/hooks"
for hook in pre-commit prepare-commit-msg commit-msg post-commit pre-push; do
  printf '#!/bin/sh\necho ran >>"%s"\nexit 1\n' "$WORK/hook_ran" >"$WORK/a/hooks/$hook"
  chmod +x "$WORK/a/hooks/$hook"
done
printf '*.json\n' >"$WORK/a/ignored"
printf '[core]\n\thooksPath = %s\n\texcludesFile = %s\n[commit]\n\tgpgsign = true\n[gpg]\n\tprogram = false\n[push]\n\tfollowTags = true\n' \
  "$WORK/a/hooks" "$WORK/a/ignored" >>"$WORK/a/home/.gitconfig"
run a "$A" "$(new_digitalocean acme; echo .)" init
check "init of an empty clone" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  records the format and the public half of the fleet key" \
  "$(jq -r '"\(.format) \(.public_key[0:7])"' "$A/fleet.json" 2>/dev/null)" "1 age1pq1"
check "  the account" "$(jq -r '[.name, .type, .region, .base_domain, (.ssh_keys|length|tostring), .backups[0].bucket, .backups[0].endpoint, .backups[0].prefix] | join(" ")' "$A/accounts/acme.json" 2>/dev/null)" \
  "acme digitalocean fra1 example.org 1 copies https://s3.example.org acme"
check "  the SSH key as it is" "$(jq -r '.ssh_keys[0]' "$A/accounts/acme.json" 2>/dev/null)" "$SSH_KEY"
check "  only the files of the format are committed and pushed, never the .env" "$(remote_files)" \
  ".gitignore accounts/acme.json fleet.json"
check "  no hook of the user ran" "$([ -e "$WORK/hook_ran" ] && echo ran)" ""
contains "  asks to keep a copy of the fleet key" "$OUT" "Keep a copy of the fleet key"
FLEET_ID="$(jq -r .public_key "$A/fleet.json" | tr -d '\n' | sha256sum | cut -c1-16)"
SECRETS_DIR="$WORK/a/home/.config/tejente-fleet/secrets"
KEY_FILE="$SECRETS_DIR/$FLEET_ID.fleet-key"
FLEET_KEY="$(cat "$KEY_FILE" 2>/dev/null || echo none)"
contains "  the fleet key is kept outside the folder" "$FLEET_KEY" "AGE-SECRET-KEY-PQ-1"
check "  a post-quantum one, whose public half is long" "$([ "$(jq -r '.public_key | length' "$A/fleet.json")" -gt 1900 ] && echo long)" long
check "  with mode 600" "$(stat -c %a "$KEY_FILE" 2>/dev/null)" 600
check "  and its public half is the one recorded" \
  "$(printf '%s\n' "$FLEET_KEY" | "$(find "$WORK/a/cache" -name 'age-keygen-*')" -y)" "$(jq -r .public_key "$A/fleet.json")"
check "  the token is kept with the secrets" "$(cat "$SECRETS_DIR/$FLEET_ID.acme.token" 2>/dev/null)" "$TOKEN"
check "  and the two credentials of the destination" \
  "$(cat "$SECRETS_DIR/$FLEET_ID.acme.dest1."{write-id,write-secret,read-id,read-secret} 2>/dev/null)" \
  "$(printf '%s\n' "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET")"
SECRETS+=("$FLEET_KEY")

run a "$A" "$(printf '%s\n' acme '' '' new.example.org n n '' '' '' ''; echo .)" init
check "run again, it changes an account" "$STATUS:$(jq -r '"\(.region) \(.base_domain)"' "$A/accounts/acme.json")" "0:fra1 new.example.org"
check "  keeping the token and the rest" \
  "$(cat "$SECRETS_DIR/$FLEET_ID.acme.token"):$(jq -r '.backups|length' "$A/accounts/acme.json")" "$TOKEN:1"
printf '%s\n' "$SSH_KEY" >"$WORK/a/key.pub"
run a "$WORK/a" "$(printf '%s\n' own server '' key.pub '' ''; echo .)" init fleet
check "and adds another, of a server, with the key in a file" \
  "$STATUS:$(jq -r '"\(.type) \(.ssh_keys[0] == $k)"' --arg k "$SSH_KEY" "$A/accounts/own.json" 2>/dev/null)" "0:server true"
check "  pushed" "$(remote_files)" ".gitignore accounts/acme.json accounts/own.json fleet.json"
EXTRA=(TEJENTE_FLEET_DIR="$A")
run a "$EMPTY" "$(printf '%s\n' own '' '' n n; echo .)" init
check "TEJENTE_FLEET_DIR names the folder" "$STATUS" 0
EXTRA=(TEJENTE_FLEET_ENVACC_TOKEN=from-the-environment-0001)
run a "$A" "$(printf '%s\n' envacc digitalocean fra1 '' "$SSH_KEY" '' '' '' '' ''; echo .)" init
check "a token of the environment is not asked nor kept" \
  "$STATUS:$([ -e "$SECRETS_DIR/$FLEET_ID.envacc.token" ] && echo kept)" "0:"
EXTRA=()
SECRETS+=(from-the-environment-0001)

echo "== refusals of init"
before="$(snapshot "$A")"
for name in -x .. A1 a 1ab a_b 'a b' 'a/b' abcdefghijklmnopqrstuvwxyz12345; do
  run a "$A" "$(printf '%s\n' "$name" server '' "$SSH_KEY" '' ''; echo .)" init
  check "the name '$name' is refused" "$STATUS:$(snapshot "$A" | sum /dev/stdin)" "1:$(echo "$before" | sum /dev/stdin)"
done
refused_init() { # <name> <answers...>
  local what="$1"
  shift
  run a "$A" "$(printf '%s\n' "$@"; echo .)" init
  check "refused: $what, and nothing is written" "$STATUS:$(snapshot "$A" | sum /dev/stdin)" "1:$(echo "$before" | sum /dev/stdin)"
}
refused_init "another type" bad droplet
refused_init "a private key as SSH public key" bad server '' '-----BEGIN OPENSSH PRIVATE KEY----- pr1vate'
lacks "  which is not repeated" "$OUT" pr1vate
printf -- '-----BEGIN OPENSSH PRIVATE KEY-----\npr1vatebytes\n' >"$WORK/a/id_key"
refused_init "a file with a private key" bad server '' "$WORK/a/id_key"
lacks "  whose content is not shown" "$OUT" pr1vatebytes
refused_init "no SSH key for DigitalOcean" bad digitalocean fra1 "$TOKEN" '' ''
run a "$WORK/a" "$(printf '%s\n' own server '' '' ''; echo .)" init keyless
check "FL7 an account of a server of one's own takes the key of this computer" \
  "$STATUS:$(jq -r '.ssh_keys[]' "$WORK/a/keyless/accounts/own.json" 2>/dev/null)" \
  "0:$(cut -d' ' -f1,2 "$WORK/a/home/.config/tejente-fleet/ssh/id_ed25519.pub" 2>/dev/null) tejente-fleet"
[ "$STATUS" = 0 ] || echo "$OUT"
refused_init "an endpoint with a user" bad server '' "$SSH_KEY" '' copies https://u:p4ssw0rd@s3.example.org
lacks "  which is not repeated" "$OUT" p4ssw0rd
refused_init "the token typed where it is recorded" bad digitalocean fra1 tok.en.abc.secret tok.en.abc.secret "$SSH_KEY" '' ''
refused_init "input that ends halfway" bad digitalocean fra1
mkdir "$WORK/a/halfway"
run a "$WORK/a/halfway" "$(printf '%s\n' acme digitalocean; echo .)" init
check "an init that ends halfway leaves a new folder empty" "$STATUS:$(find "$WORK/a/halfway" -mindepth 1 | wc -l)" 1:0

echo "== another computer"
clone b
B="$WORK/b/fleet"
before="$(snapshot "$B")"
run b "$B" '' init
check "without the fleet key it stops" "$STATUS" 1
contains "  saying what is missing" "$OUT" "fleet key"
check "  and changes nothing" "$(snapshot "$B")" "$before"
check "  no secret is written" "$([ -e "$WORK/b/home/.config/tejente-fleet" ] && echo written)" ""
other_key="$("$(find "$WORK/a/cache" -name 'age-keygen-*')" 2>/dev/null | grep '^AGE-SECRET')"
run b "$B" "$other_key"$'\n' init
check "with another key too" "$STATUS:$(snapshot "$B")" "1:$before"
lacks "  without repeating it" "$OUT" "$other_key"
EXTRA=(TEJENTE_FLEET_KEY="$FLEET_KEY")
run b "$B" "$(printf '%s\n' own '' '' n n; echo .)" init
check "with the key in the environment it opens" "$STATUS" 0
check "  keeping no copy" "$([ -e "$WORK/b/home/.config/tejente-fleet/secrets/$FLEET_ID.fleet-key" ] && echo kept)" ""
EXTRA=()
# typed, with no line end after it; then the secrets that this computer lacks
run b "$B" "$(printf '%s\n' "$FLEET_KEY" acme '' "$TOKEN" '' n n "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" '' '' '' ''; echo .)" init
check "typing the key opens it and keeps it" \
  "$STATUS:$(cat "$WORK/b/home/.config/tejente-fleet/secrets/$FLEET_ID.fleet-key" 2>/dev/null)" "0:$FLEET_KEY"
check "  and asks for the secrets of the account that are not here" \
  "$(cat "$WORK/b/home/.config/tejente-fleet/secrets/$FLEET_ID.acme.dest1.read-secret" 2>/dev/null)" "$READ_SECRET"

echo "== the version of the format"
cp -R "$A" "$WORK/a/newer"
jq '.format = 2' "$A/fleet.json" >"$WORK/a/newer/fleet.json"
git -C "$WORK/a/newer" remote remove origin
git -C "$WORK/a/newer" commit -qam 'format 2'
before="$(snapshot "$WORK/a/newer")"
run a "$WORK/a/newer" "$(new_digitalocean third; echo .)" init
check "a folder with a newer format is refused" "$STATUS:$(snapshot "$WORK/a/newer")" "1:$before"
contains "  naming the version it needs" "$OUT" "format 2"
# the newer format is only in the remote
clone ahead
jq '.format = 2' "$WORK/ahead/fleet/fleet.json" >"$WORK/ahead/next"
cp "$WORK/ahead/next" "$WORK/ahead/fleet/fleet.json"
good="$(git -C "$BARE" rev-parse main)"
git -C "$WORK/ahead/fleet" commit -qam 'format 2'
git -C "$WORK/ahead/fleet" push -q origin main
before="$(snapshot "$A")"
run a "$A" "$(new_digitalocean third; echo .)" init
check "a newer format in the remote is refused before anything is written" "$STATUS:$(snapshot "$A")" "1:$before"
contains "  naming it" "$OUT" "format 2"
git -C "$BARE" update-ref refs/heads/main "$good"
git -C "$A" update-ref refs/remotes/origin/main "$good"

echo "== what is never written nor pushed"
ln -s "$WORK/outside" "$A/accounts/linked.json"
run a "$A" "$(new_digitalocean third; echo .)" init
check "a link among the records is refused" "$STATUS:$([ -e "$WORK/outside" ] && echo written)" 1:
rm "$A/accounts/linked.json"
mkdir -p "$WORK/a/project/sub"
git -C "$WORK/a/project" init -q
run a "$WORK/a/project/sub" "$(new_digitalocean third; echo .)" init
check "a folder inside another repository is refused" "$STATUS:$(find "$WORK/a/project/sub" -mindepth 1 | wc -l)" 1:0
git clone -q "$BARE" "$WORK/a/manual"
printf 'SECRET_KEY_BASE=c0mmitted-by-hand\n' >"$WORK/a/manual/.env"
git -C "$WORK/a/manual" add -f .env
git -C "$WORK/a/manual" -c core.hooksPath=/dev/null commit -qm 'by hand'
head="$(git -C "$WORK/a/manual" rev-parse HEAD)"
run a "$WORK/a/manual" "$(printf '%s\n' own '' new.example.org n n; echo .)" init
check "a .env committed by hand is not pushed with ours" "$STATUS:$(remote_files | grep -c '\.env')" 1:0
check "  and the clone stays as it was" "$(git -C "$WORK/a/manual" rev-parse HEAD):$(git -C "$WORK/a/manual" status --porcelain)" "$head:"
mkdir "$WORK/a/plain"
run a "$WORK/a/plain" "$(new_digitalocean acme; echo .)" init
check "a folder without Git works, and gets none" "$STATUS:$([ -e "$WORK/a/plain/.git" ] && echo git)" 0:
jq '.format = 7' "$WORK/a/plain/fleet.json" >"$WORK/a/plain.next"
cp "$WORK/a/plain.next" "$WORK/a/plain/fleet.json"
run a "$WORK/a/plain" "$(new_digitalocean other; echo .)" init
check "  and a newer one is refused too" "$STATUS:$([ -e "$WORK/a/plain/accounts/other.json" ] && echo written)" 1:
lib a "$A" 'for f in instances/x1/.env instances/../x notes.txt accounts/-x.json archived/ab/lock.json instances/ab/sub/x; do
  allowed_path "$f" && echo "$f"; done; true'
check "no other path is of the format" "$STATUS:$OUT" 0:
printf '{"resources": []}' >"$WORK/plain.tfstate"
printf '{"encrypted_data": "x", "encryption_version": "v0"}' >"$WORK/locked.tfstate"
printf '{"name": "ab", "account": "acme"}{"token": "t"}' >"$WORK/two.json"
lib a "$A" "allowed_content instances/ab/server.tfstate '$WORK/plain.tfstate' && echo plain
allowed_content instances/ab/instance.json '$WORK/two.json' && echo two
allowed_content instances/ab/server.tfstate '$WORK/locked.tfstate' && echo encrypted"
check "a state is committed only encrypted, and a record is one JSON value" "$OUT" encrypted

echo "== typed on a terminal"
computer tty
mkdir "$WORK/tty/fleet"
environment tty
answers="$(printf '%s\t%s\n' "Account name" acme "Type" digitalocean "Region" fra1 "Provider token" "$TOKEN" \
  "Base domain" '' "SSH public key" "$SSH_KEY" "SSH public key" '' "Bucket" copies "Endpoint" '' "Region" '' "Prefix" '' \
  "Write access key id" "$WRITE_ID" "Write secret access key" "$WRITE_SECRET" \
  "Read access key id" "$READ_ID" "Read secret access key" "$READ_SECRET" "Bucket" '' "Size" '' "Addresses" '' "Weekly" '')"
STATUS=0
OUT="$(cd "$WORK/tty/fleet" && on_tty "$answers" env -i "${E[@]}" "${SHELL_WORDS[@]}" "$SCRIPT" init 2>&1)" || STATUS=$?
printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
check "init on a terminal" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
for secret in "$TOKEN" "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET"; do
  lacks "  a secret is not echoed" "$OUT" "$secret"
done

echo "== macOS, with Keychain"
# the programs of macOS are wrappers of those of this machine
real_keygen="$(find "$WORK/a/cache" -name 'age-keygen-*')"
mkdir -p "$FAKE/mac-build/age"
printf '#!/bin/sh\nexec "%s" "$@"\n' "$real_keygen" >"$FAKE/mac-build/age/age-keygen"
chmod +x "$FAKE/mac-build/age/age-keygen"
tar -czf "$FAKE/serve/age-$AGE_VERSION-darwin-arm64.tar.gz" -C "$FAKE/mac-build" age
repin AGE_DARWIN_ARM64_SHA256 "$FAKE/serve/age-$AGE_VERSION-darwin-arm64.tar.gz"
repin AGE_KEYGEN_DARWIN_ARM64_BINARY_SHA256 "$FAKE/mac-build/age/age-keygen"
rm -f "${WORK:?}"/keychain/*
computer mac2
mkdir "$WORK/mac2/fleet"
: >"$WORK/downloads"
USE_SCRIPT="$FAKE/tejente-fleet" WITH_PATH="$MAC:$FAKE/darwin-arm64" run mac2 "$WORK/mac2/fleet" "$(new_digitalocean acme; echo .)" init
check "init on macOS" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  with the programs of macOS" "$(cat "$WORK/downloads")" "age-v1.4.0-darwin-arm64.tar.gz"
check "  the secrets are in Keychain, none in a file" \
  "$(find "$WORK/keychain" -type f -name '*.*' | wc -l):$([ -e "$WORK/mac2/home/.config/tejente-fleet" ] && echo file)" 6:
check "  and none reached an argument" "$([ -e "$WORK/keychain/leaked" ] && cat "$WORK/keychain/leaked")" ""
contains "  says how to read the key to keep a copy" "$OUT" "security find-generic-password"
mac_key="$(cat "$WORK"/keychain/*.fleet-key | base64 --decode)"
SECRETS+=("$mac_key" "$(cat "$WORK"/keychain/*.acme.token)")

echo "== shasum, where there is no sha256sum"
cp -R "$BIN" "$WORK/bin_shasum"
rm -f "$WORK/bin_shasum/sha256sum" # a Mac has none there
printf abc >"$WORK/abc"
BIN_WAS="$BIN"
BIN="$WORK/bin_shasum"
lib a "$EMPTY" "sha256 '$WORK/abc'; echo \"\$DIGEST\""
BIN="$BIN_WAS"
check "gives the same checksum" "$STATUS:$OUT" "0:$(sum "$WORK/abc")"

echo "== instances, their lock and list"
pull "$A"
new_instances a "$A" acme shop blog news one two three four
check "  pushed, with no lock left" "$(remote_has instances/shop/instance.json):$(remote_has instances/shop/lock.json)" yes:
lib a "$A" 'open_fleet; new_instance -x acme'
check "a name such as -x is refused" "$STATUS" 1
lib a "$A" 'open_fleet; new_instance ghost nobody'
check "and an account that is not there" "$STATUS:$(remote_has instances/ghost/instance.json)" 1:
pull "$B"
run b "$B" '' list
check "list" "$STATUS" 0
contains "  the instances" "$OUT" "shop"
contains "  their account" "$OUT" "acme"
contains "  and the accounts of the folder" "$OUT" "own"
computer nokey
git clone -q "$BARE" "$WORK/nokey/fleet"
before="$(snapshot "$WORK/nokey/fleet")"
for arguments in list "forget shop" "unlock shop"; do
  # shellcheck disable=SC2086
  run nokey "$WORK/nokey/fleet" '' $arguments
  check "$arguments without the fleet key" "$STATUS:$(snapshot "$WORK/nokey/fleet")" "1:$before"
  contains "  says what is missing" "$OUT" "TEJENTE_FLEET_KEY"
done

hold a "$A" shop
check "the lock is in the remote while it runs" "$(remote_has instances/shop/lock.json)" yes
head="$(git -C "$BARE" rev-parse main)"
run b "$B" $'y\n' forget shop
check "a second clone that takes the same instance stops" "$STATUS" 1
contains "  saying who has it" "$OUT" "Admin a"
check "  without doing anything" "$(git -C "$BARE" rev-parse main):$(clean "$B"):$(remote_has archived/shop/instance.json)" "$head::"
run b "$B" $'y\n' forget blog
check "of another instance, it goes on" "$STATUS:$(remote_has archived/blog/instance.json)" 0:yes
printf 'n\n' >&7
ended
check "and the first ends, after rebasing on what moved" "$STATUS:$(remote_has instances/shop/lock.json)" 0:
check "  having forgotten nothing" "$(remote_has instances/shop/instance.json):$(remote_has archived/blog/instance.json)" yes:yes

# both at once: another clone pushes between the fetch and the push of this one
mkdir "$WORK/race"
printf '#!/bin/sh\nhook="%s"\ncase " $* " in *" push "*) [ ! -f "$hook" ] || { mv "$hook" "$hook.ran"; "%s" "$hook.ran" >"$hook.log" 2>&1; } ;; esac\nexec "%s" "$@"\n' \
  "$WORK/race/hook" "$(command -v bash)" "$BIN/git" >"$WORK/race/git"
chmod +x "$WORK/race/git"
# other_takes <name>: what computer `a` does meanwhile, keeping the lock
other_takes() {
  environment a
  sed '/^main "\$@"$/d' "$SCRIPT" >"$WORK/race/lib.sh"
  {
    printf 'cd %q && env -i' "$A"
    printf ' %q' "${E[@]}" "${SHELL_WORDS[@]}" -c ". '$WORK/race/lib.sh'
open_fleet; lock_instance $1 test; LOCKED=''"
    printf '\n'
  } >"$WORK/race/hook"
}
pull "$B"
other_takes news
WITH_PATH="$WORK/race" run b "$B" $'y\n' forget news
check "the same instance, taken in between: it stops" "$STATUS:$([ -f "$WORK/race/hook.ran" ] && echo raced)" 1:raced
contains "  saying that somebody else got there first" "$OUT" "somebody else got there first"
check "  its clone is as before the lock, with nothing left" \
  "$(clean "$B"):$([ -e "$B/instances/news/lock.json" ] && echo lock):$(git -C "$B" log origin/main..HEAD --oneline)" "::"
check "  and the lock is the other's" "$(git -C "$BARE" cat-file blob main:instances/news/lock.json | jq -r .by)" \
  "Admin a <a@example.invalid>"
pull "$B"
echo mine >"$B/notes.txt"
other_takes one
rm "$WORK/race/hook.ran"
WITH_PATH="$WORK/race" run b "$B" $'y\n' forget two
check "another instance, taken in between: both go on" \
  "$STATUS:$([ -f "$WORK/race/hook.ran" ] && echo raced):$(remote_has archived/two/instance.json):$(remote_has instances/one/lock.json)" 0:raced:yes:yes
check "  and the work of the user stays" "$(cat "$B/notes.txt")" mine
rm "$B/notes.txt"

# really at once
pull "$A"
pull "$B"
(run a "$A" $'y\n' forget three; echo "$STATUS" >"$WORK/first") &
first=$!
(run b "$B" $'y\n' forget three; echo "$STATUS" >"$WORK/second") &
second=$!
wait "$first" "$second"
check "two at the same time: one goes on and the other does not" \
  "$(sort "$WORK/first" "$WORK/second" | paste -sd' '):$(remote_has archived/three/instance.json):$(remote_has instances/three/lock.json)" "0 1:yes:"
check "  and both clones stay clean" "$(clean "$A")$(clean "$B")" ""

echo "== a run that dies, and unlock"
pull "$A"
hold a "$A" four
kill -TERM "$HELD"
ended
check "a run that is stopped releases its lock" "$STATUS:$(remote_has instances/four/lock.json)" 130:
hold a "$A" four
kill -KILL "$HELD"
ended
check "a killed run leaves it" "$STATUS:$(remote_has instances/four/lock.json)" 137:yes
# what that run left in no commit: a changed record, then one that Git does not know yet
cp "$A/instances/four/instance.json" "$WORK/four.json"
echo ' ' >>"$A/instances/four/instance.json"
run a "$A" $'y\n' forget four
contains "a record left changed is said, and how to keep it" "$STATUS:$OUT" "has records that are not committed"
cp "$WORK/four.json" "$A/instances/four/instance.json"
echo 'tejente-fleet-four ssh-ed25519 AAAA' >"$A/instances/four/known_hosts"
run a "$A" $'y\n' forget four
contains "  and one that was never committed" "$STATUS:$OUT" "has records that are not committed"
rm "$A/instances/four/known_hosts"
pull "$B"
run b "$B" '' list
contains "  and list says who has it" "$OUT" "locked by Admin a"
run b "$B" $'y\n' forget four
check "  nobody else goes on" "$STATUS" 1
run b "$B" $'n\n' unlock four
check "unlock asks" "$STATUS:$(remote_has instances/four/lock.json)" 0:yes
contains "  showing who took it" "$OUT" "Admin a"
contains "  and when" "$OUT" "since $(date -u +%Y-%m-%d)"
contains "  and for what" "$OUT" "forget"
run b "$B" '' unlock four
check "  and with no answer changes nothing" "$STATUS:$(remote_has instances/four/lock.json)" 1:yes
run b "$B" $'y\n' unlock four
check "yes frees it" "$STATUS:$(remote_has instances/four/lock.json)" 0:
run b "$B" '' unlock four
contains "  and then it is not locked" "$OUT" "is not locked"
run b "$B" $'y\n' forget four
check "  so it can be forgotten" "$STATUS:$(remote_has archived/four/instance.json)" 0:yes
run b "$B" '' unlock ..
check "unlock takes only a name" "$STATUS" 1
run b "$B" '' forget $'shop\n'
check "and forget, without a line break" "$STATUS" 1

echo "== forget, and what is left"
pull "$A"
printf 'age-encryption.org/v1\n-> X25519 c2VhbGVk\nc2VhbGVk\n--- c2VhbGVk\nsealed\n' >"$A/instances/shop/recovery.age"
printf '{"encrypted_data": "x", "encryption_version": "v0"}\n' >"$A/instances/shop/server.tfstate"
# what an operation wrote is pushed when it ends, and also when it fails
lib a "$A" 'open_fleet; lock_instance shop test; false'
check "an operation that fails releases the lock and pushes its state" \
  "$STATUS:$(remote_has instances/shop/lock.json):$(remote_has instances/shop/server.tfstate):$(remote_has instances/shop/recovery.age)" 1::yes:yes
lib a "$A" 'open_fleet; lock_instance shop test; printf "{\"resources\": [\"plain\"]}" >instances/shop/dns.tfstate'
check "a state that is not encrypted never enters" "$STATUS:$(remote_has instances/shop/dns.tfstate)" 0:
contains "  and it says so" "$OUT" "is not committed"
rm "$A/instances/shop/dns.tfstate"
printf 'SECRET_KEY_BASE=in-the-instance\n' >"$A/instances/shop/.env"
run a "$A" $'y\n' forget shop
check "forget" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  moves the record to archived, recovery key included" \
  "$(remote_has archived/shop/instance.json):$(remote_has archived/shop/recovery.age):$(remote_has archived/shop/server.tfstate):$(remote_has instances/shop/instance.json)" \
  yes:yes:yes:
check "  and leaves where it was what is not of the folder, never committed" \
  "$(cat "$A/instances/shop/.env"):$(git -C "$BARE" log --all --name-only --format= | grep -c '\.env$')" \
  "SECRET_KEY_BASE=in-the-instance:0"
lib a "$A" 'open_fleet; new_instance shop acme'
check "the name of an archived instance is not used again" "$STATUS:$(remote_has instances/shop/instance.json)" 1:
run a "$A" '' list
contains "  list says which are archived" "$OUT" "shop"
run a "$A" $'y\n' forget shop
check "  and it cannot be forgotten twice" "$STATUS" 1
new_instances a "$A" acme odd
jq '.address = "a\u001b[2Jb"' "$A/instances/odd/instance.json" >"$WORK/odd"
cp "$WORK/odd" "$A/instances/odd/instance.json"
run a "$A" '' list
lacks "  no control character of a record reaches the terminal" "$OUT" "$(printf '\033')"
git -C "$A" checkout -q instances/odd/instance.json

# a run that died before its lock was committed, staged or not
pull "$A"
for state in written staged; do
  printf '{"by": "x", "host": "h", "operation": "forget", "since": "s", "token": "t"}\n' >"$A/instances/odd/lock.json"
  [ "$state" != staged ] || git -C "$A" add -f instances/odd/lock.json
  run a "$A" $'y\n' unlock odd
  check "unlock frees a lock only $state" "$STATUS:$(clean "$A"):$([ -e "$A/instances/odd/lock.json" ] && echo lock)" 0::
done

echo "== without Git, a local lock"
jq '.format = 1' "$WORK/a/plain/fleet.json" >"$WORK/a/plain.next"
cp "$WORK/a/plain.next" "$WORK/a/plain/fleet.json"
new_instances a "$WORK/a/plain" acme solo
hold a "$WORK/a/plain" solo
run a "$WORK/a/plain" $'y\n' forget solo
check "a second run stops" "$STATUS" 1
contains "  saying who has it" "$OUT" "locked by"
kill -KILL "$HELD"
ended
run a "$WORK/a/plain" $'y\n' unlock solo
check "unlock frees a dead one" "$STATUS:$([ -e "$WORK/a/plain/instances/solo/lock.json" ] && echo lock)" 0:
run a "$WORK/a/plain" $'y\n' forget solo
check "and forget moves it" "$STATUS:$([ -f "$WORK/a/plain/archived/solo/instance.json" ] && echo there)" 0:there
echo "== the newest secret wins, and no child inherits one"
# a keyring that stops answering leaves the newer value in a file; when it answers again, the old one is still there
for where in st mac; do
  computer "new-$where"
  if [ "$where" = st ]; then stand="$ST" state="$WORK/keyring"; else stand="$MAC" state="$WORK/keychain"; fi
  WITH_PATH="$stand" lib "new-$where" "$EMPTY" 'store_secret t.newest old-value'
  touch "$state/broken"
  WITH_PATH="$stand" lib "new-$where" "$EMPTY" 'store_secret t.newest new-value'
  rm "${state:?}/broken"
  WITH_PATH="$stand" lib "new-$where" "$EMPTY" 'get_secret t.newest; printf "[%s]\n" "$SECRET"'
  check "a newer file wins over what the keyring kept ($where)" "$OUT" "[new-value]"
  WITH_PATH="$stand" lib "new-$where" "$EMPTY" 'store_secret t.newest last-value; get_secret t.newest; printf "[%s]\n" "$SECRET"'
  contains "  and once the keyring takes a value, that one ($where)" "$OUT" "[last-value]"
  rm -f "${state:?}/t.newest"
done

# every program the command runs writes down what it inherits
SPY="$WORK/envspy"
mkdir "$SPY"
for tool in "$BIN"/*; do
  printf '#!/bin/sh\n/usr/bin/env >>"%s"\nexec "%s" "$@"\n' "$WORK/inherited" "$tool" >"$SPY/${tool##*/}"
  chmod +x "$SPY/${tool##*/}"
done
: >"$WORK/inherited"
ENV_TOKEN='env-token-0001 "q" $HOME'
EXTRA=(TEJENTE_FLEET_KEY="$FLEET_KEY" TEJENTE_FLEET_ENVY_TOKEN="$ENV_TOKEN" TEJENTE_FLEET_OTHER_1_READ_SECRET=env-other-0002
  TEJENTE_FLEET_ENVY_1_WRITE_KEY_ID=env-other-0003)
pull "$B"
WITH_PATH="$SPY" run b "$B" "$(printf '%s\n' envy digitalocean fra1 '' "$SSH_KEY" '' '' '' '' ''; echo .)" init
EXTRA=()
check "init with its secrets in the environment" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  taking them from there" "$OUT" "taken from TEJENTE_FLEET_ENVY_TOKEN"
check "  its programs were spied on" "$([ -s "$WORK/inherited" ] && echo yes)" yes
check "  and none inherited a secret" \
  "$(grep -c -e 'AGE-SECRET-KEY' -e env-token-0001 -e env-other-000 "$WORK/inherited" || true)" 0
SECRETS+=(env-token-0001 env-other-0002 env-other-0003)

# a secret typed again as a destination value is refused, and jq never had it as an argument
pull "$A"
before="$(snapshot "$A")"
: >"$ARGV"
run a "$A" "$(printf '%s\n' typo digitalocean fra1 tok.en.abc.secret '' "$SSH_KEY" '' tok.en.abc.secret '' '' '' w1 w2 r1 r2 '' '' '' '' ''; echo .)" init
check "a secret typed as a bucket is refused" "$STATUS:$(snapshot "$A")" "1:$before"
check "  and never was an argument" "$(grep -cF tok.en.abc.secret "$ARGV" || true)" 0

echo "== keys that this release does not know"
allowed() { # <path> <json>: whether the file may hold it
  printf '%s' "$2" >"$WORK/record.json"
  lib a "$EMPTY" "allowed_content '$1' '$WORK/record.json' && echo yes || echo no"
}
allowed instances/shop/instance.json '{"name": "shop", "account": "acme", "region_hint": "x", "later": {"n": 1}}'
check "an unknown key of a later release is read" "$OUT" yes
allowed instances/shop/lock.json '{"by": "a", "host": "h", "operation": "o", "since": "s", "token": "t", "pid": "1"}'
check "  in a lock too" "$OUT" yes
allowed accounts/acme.json '{"name": "acme", "type": "server", "region": "", "base_domain": "", "ssh_keys": [], "backups": [], "admin_email": "ops@example.org"}'
check "an account may have the e-mail of its administrator" "$OUT" yes
allowed accounts/acme.json '{"name": "acme", "type": "server", "region": "", "base_domain": "", "ssh_keys": [], "backups": [], "admin_email": 5}'
check "  which is text" "$OUT" no
allowed instances/shop/instance.json '{"name": "shop", "account": "acme", "address": 5}'
check "a known key keeps its type" "$OUT" no
allowed instances/shop/instance.json '{"name": "shop", "account": "acme", "api_token": "x"}'
check "an unknown key that names a secret is refused" "$OUT" no
allowed instances/shop/instance.json '{"name": "shop", "account": "acme", "later": {"db_password": "x"}}'
check "  however deep" "$OUT" no
allowed instances/shop/instance.json '{"name": "shop", "account": "acme", "note": "dop_v1_0123456789abcdef"}'
check "  and a value that looks like one" "$OUT" no
# a later release added keys to an account and to fleet.json: this one keeps them
pull "$A"
for record in accounts/acme.json fleet.json; do
  jq '. + {later: {n: 1}}' "$A/$record" >"$WORK/record.json"
  cp "$WORK/record.json" "$A/$record"
done
jq '. + {admin_email: "ops@example.org"}' "$A/accounts/acme.json" >"$WORK/record.json"
cp "$WORK/record.json" "$A/accounts/acme.json"
git -C "$A" commit -qam "a later release" && git -C "$A" push -q
run a "$A" "$(printf '%s\n' acme '' '' later.example.org n n '' '' '' ''; echo .)" init
check "changing an account keeps what it does not ask" \
  "$STATUS:$(jq -r '"\(.base_domain) \(.later.n) \(.admin_email)"' "$A/accounts/acme.json")" "0:later.example.org 1 ops@example.org"
run a "$A" '' list
check "  and the folder is still used" "$STATUS" 0

echo "== small things"
mkdir "$WORK/nogrep"
printf '#!/bin/sh\nexit 2\n' >"$WORK/nogrep/grep"
chmod +x "$WORK/nogrep/grep"
printf 'not a host line\n' >"$WORK/hosts"
WITH_PATH="$WORK/nogrep" lib a "$EMPTY" "allowed_content instances/ab/known_hosts '$WORK/hosts' && echo yes || echo no"
contains "a check that cannot run refuses" "$OUT" no
printf 'host ssh-ed25519 AAAA\n' >"$WORK/hosts"
printf '{"name": "ab"}' >"$WORK/record.json"
WITH_PATH="$WORK/nogrep" lib a "$EMPTY" "allowed_content instances/ab/known_hosts '$WORK/hosts' && echo yes || echo no"
contains "  whatever the file holds" "$OUT" no

recovery() { lib a "$A" "allowed_content instances/ab/recovery.age '$1' && echo yes || echo no"; }
lib a "$A" "open_fleet; ensure_tool age; echo k | \"\$PROGRAM\" -r \"\$PUBLIC_KEY\" >'$WORK/binary.age'; echo k | \"\$PROGRAM\" -a -r \"\$PUBLIC_KEY\" >'$WORK/armored.age'"
recovery "$WORK/binary.age"
check "a file of age is a recovery key" "$OUT" yes
recovery "$WORK/armored.age"
check "  armored too" "$OUT" yes
printf 'age-encryption.org/v1\nthe recovery key in the clear\n' >"$WORK/fake.age"
recovery "$WORK/fake.age"
check "  but not text under its first line" "$OUT" no
{ cat "$WORK/armored.age" && echo "the recovery key in the clear"; } >"$WORK/fake.age"
recovery "$WORK/fake.age"
check "  nor after the end of an armored one" "$OUT" no

computer dl
cached="$WORK/dl/cache/tejente-fleet/bin/age-$AGE_VERSION-$HOST_OS-$HOST_ARCH"
mkdir -p "${cached%/*}" "$WORK/nocurl"
printf 'a copy that another run may have just verified' >"$cached"
printf '#!/bin/sh\nexit 22\n' >"$WORK/nocurl/curl"
chmod +x "$WORK/nocurl/curl"
WITH_PATH="$WORK/nocurl" lib dl "$EMPTY" 'ensure_tool age'
check "a copy is replaced only by a verified one, never just removed" "$STATUS:$([ -e "$cached" ] && echo there)" 1:there

computer kk
git init -q --bare "$WORK/refusing.git"
printf '#!/bin/sh\nexit 1\n' >"$WORK/refusing.git/hooks/pre-receive"
chmod +x "$WORK/refusing.git/hooks/pre-receive"
environment kk
env -i "${E[@]}" git clone -q "$WORK/refusing.git" "$WORK/kk/fleet" 2>/dev/null
run kk "$WORK/kk/fleet" "$(new_digitalocean acme; echo .)" init
check "a first init that cannot push fails" "$STATUS" 1
lacks "  without asking to keep a key that opens nothing" "$OUT" "Keep a copy"
contains "  saying what happened to it" "$OUT" "the new fleet key was not used"

exec 7>&-

fi
if [ "$PART" = safety ]; then
echo "== links never lead a write outside the folder"
for link in fleet.json.new .gitignore.new .gitignore fleet.json; do
  rm -rf "${WORK:?}/ln"
  computer ln
  mkdir "$WORK/ln/fleet"
  ln -s "$WORK/victim/file" "$WORK/ln/fleet/$link"
  run ln "$WORK/ln/fleet" "$(new_digitalocean acme; echo .)" init
  check "init with a link as $link leaves the file it points to" "$(victim_is_whole)" whole
done
new_fleet lk
for link in accounts/third.json.new accounts/third.json instances archived instances/ab; do
  rm -rf "${WORK:?}/lk/copy"
  cp -R "$F" "$WORK/lk/copy"
  mkdir -p "$WORK/lk/copy/$(dirname "$link")"
  target="$WORK/victim/file"
  case "$link" in *.json*) ;; *) target="$WORK/victim" ;; esac
  ln -s "$target" "$WORK/lk/copy/$link"
  add_account lk "$WORK/lk/copy" third
  check "init with a link as $link is refused" "$STATUS:$(victim_is_whole)" 1:whole
  lib lk "$WORK/lk/copy" 'open_fleet; new_instance ab acme'
  check "  and so is a new instance" "$STATUS:$(victim_is_whole)" 1:whole
done
# the writes themselves do not follow one either
ln -s "$WORK/victim/file" "$F/accounts/zz.json.new"
lib lk "$F" 'write_record accounts/zz.json "{name: \"zz\", type: \"server\", region: \"\", base_domain: \"\", ssh_keys: [], backups: []}"'
check "a record is written over a link, not through it" "$STATUS:$(victim_is_whole):$([ -f "$F/accounts/zz.json" ] && echo written)" 0:whole:written
rm -f "$F/accounts/zz.json"
rm "$F/.gitignore"
ln -s "$WORK/victim/new" "$F/.gitignore"
lib lk "$F" 'write_gitignore'
check "  nor is .gitignore" "$(victim_is_whole)" whole
computer fifo
mkdir "$WORK/fifo/fleet"
mkfifo "$WORK/fifo/fleet/fleet.json"
run fifo "$WORK/fifo/fleet" '' list
check "a fleet.json that is not a file is refused, not waited on" "$STATUS" 1

echo "== a repository of somebody else runs no code"
new_fleet gx git
printf '[filter "evil"]\n\tclean = sh -c "echo ran >>%s; cat"\n\tsmudge = sh -c "echo ran >>%s; cat"\n' "$WORK/ran_filter" "$WORK/ran_filter" \
  >>"$WORK/gx/home/.gitconfig"
# refused_repository <name>: the folder F, as the test left it, is refused and nothing of it runs
refused_repository() {
  rm -f "${WORK:?}/ran_filter"
  run gx "$F" "$(printf '%s\n' acme '' new.example.org n n; echo .)" init
  check "refused: $1" "$STATUS:$([ -e "$WORK/ran_filter" ] && echo ran)" 1:
}
printf '*.json filter=evil\n' >"$F/.gitattributes"
touch "$F/fleet.json"
refused_repository "a .gitattributes in the folder"
contains "  saying which" "$OUT" ".gitattributes"
git -C "$F" add -f .gitattributes
rm "$F/.gitattributes"
touch "$F/fleet.json"
refused_repository "a .gitattributes only in the index"
git -C "$F" rm -q --cached .gitattributes
printf '*.json filter=evil\n' >"$F/.git/info/attributes"
refused_repository ".git/info/attributes"
rm "$F/.git/info/attributes"
git clone -q "$FB" "$WORK/gx/other"
printf '*.json filter=evil\n' >"$WORK/gx/other/.gitattributes"
git -C "$WORK/gx/other" add -f .gitattributes
git -C "$WORK/gx/other" commit -qm attributes
git -C "$WORK/gx/other" push -q origin main
head="$(git -C "$F" rev-parse HEAD)"
refused_repository "a .gitattributes that comes from the remote"
check "  which is not checked out" "$(git -C "$F" rev-parse HEAD):$([ -e "$F/.gitattributes" ] && echo there)" "$head:"
git -C "$WORK/gx/other" rm -q .gitattributes
git -C "$WORK/gx/other" commit -qm 'no attributes'
git -C "$WORK/gx/other" push -q origin main
git -C "$F" pull -q --ff-only
cp "$F/.git/config" "$WORK/gx/config"
evil="sh -c 'echo ran >>$WORK/ran_filter'"
for key in core.sshCommand core.fsmonitor core.pager filter.x.clean credential.helper remote.origin.receivepack \
  remote.origin.uploadpack include.path url.x.insteadOf gpg.program core.gitProxy; do
  git -C "$F" config "$key" "$evil"
  refused_repository "$key in the configuration of the repository"
  contains "  naming it" "$(echo "$OUT" | tr '[:upper:]' '[:lower:]')" "$(echo "$key" | tr '[:upper:]' '[:lower:]')"
  cp "$WORK/gx/config" "$F/.git/config"
done
git -C "$F" remote set-url origin "ext::sh -c 'echo ran >>$WORK/ran_filter'"
refused_repository "a remote that is a command"
cp "$WORK/gx/config" "$F/.git/config"
run gx "$F" '' list
check "and the repository works as before" "$STATUS" 0

echo "== pushes that race, fail or lie"
new_fleet rc git
RC="$F" RCB="$FB"
remote_of() { git -C "$1" cat-file -e "main:$2" 2>/dev/null && echo yes; }
names="ra rb rc rd re rf"
for round in 1 2 3; do
  for name in $names; do
    lib rc "$RC" "open_fleet; new_instance $name$round acme"
    [ "$STATUS" = 0 ] || { echo "FAIL a record for $name$round: $OUT"; failed=1; }
  done
  for name in $names; do
    rm -rf "${WORK:?}/c-$name"
    git clone -q "$RCB" "$WORK/c-$name"
  done
  for name in $names; do
    (
      EXTRA=(TEJENTE_FLEET_KEY="$(cat "$WORK"/rc/home/.config/tejente-fleet/secrets/*.fleet-key)")
      run rc "$WORK/c-$name" $'y\n' forget "$name$round"
      echo "$STATUS" >"$WORK/status-$name"
      printf '%s\n' "$OUT" >"$WORK/out-$name"
    ) &
  done
  wait
  result="" stuck=""
  for name in $names; do
    result="$result$(cat "$WORK/status-$name")"
    [ "$(cat "$WORK/status-$name")" = 0 ] || cat "$WORK/out-$name"
    [ "$(remote_of "$RCB" "archived/$name$round/instance.json")" = yes ] || stuck="$stuck $name:not-archived"
    [ -z "$(remote_of "$RCB" "instances/$name$round/lock.json")" ] || stuck="$stuck $name:locked"
  done
  check "round $round: six clones at once, on six instances, all go on" "$result:$stuck" 000000:
  git -C "$RC" pull -q --ff-only
done

lib rc "$RC" 'open_fleet; new_instance liar acme'
git_stand_in "$WORK/liar" 'case " $* " in *" push "*) "$real" "$@"; exit 1 ;; esac'
WITH_PATH="$WORK/liar" run rc "$RC" $'y\n' forget liar
check "a push that was accepted and reported as failed is a success" \
  "$STATUS:$(remote_of "$RCB" archived/liar/instance.json):$(git -C "$RC" status --porcelain --untracked-files=no)" 0:yes:
lacks "  with no warning" "$OUT" "warning"

lib rc "$RC" 'open_fleet; new_instance far acme'
printf '#!/bin/sh\nexit 1\n' >"$RCB/hooks/pre-receive"
chmod +x "$RCB/hooks/pre-receive"
head="$(git -C "$RC" rev-parse HEAD)"
run rc "$RC" $'y\n' forget far
check "a remote that refuses the push: nothing is done" \
  "$STATUS:$(git -C "$RC" rev-parse HEAD):$(git -C "$RC" status --porcelain)" "1:$head:"
contains "  saying so" "$OUT" "refuses the push"
add_account rc "$RC" more
check "  for an account too" "$STATUS:$(git -C "$RC" rev-parse HEAD):$([ -e "$RC/accounts/more.json" ] && echo there)" "1:$head:"
rm "$RCB/hooks/pre-receive"
url="$(git -C "$RC" config remote.origin.url)"
git -C "$RC" config remote.origin.url "$WORK/nowhere.git"
before="$(snapshot "$RC")"
run rc "$RC" $'y\n' forget far
check "a remote that cannot be reached: nothing is done" "$STATUS:$(snapshot "$RC")" "1:$before"
contains "  saying so" "$OUT" "cannot reach"
add_account rc "$RC" more
check "  for an account too" "$STATUS:$(snapshot "$RC")" "1:$before"

# a time limit on a remote that goes quiet
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s"\nexit 255\n' "$WORK/ssh_args" >"$WORK/ssh_stand_in"
chmod +x "$WORK/ssh_stand_in"
mkdir -p "$WORK/sshbin"
cp "$WORK/ssh_stand_in" "$WORK/sshbin/ssh"
git -C "$RC" config remote.origin.url "ssh://example.invalid/fleet.git"
: >"$WORK/ssh_args"
WITH_PATH="$WORK/sshbin" run rc "$RC" $'y\n' forget far
contains "ssh gets a limit to connect" "$(cat "$WORK/ssh_args")" "ConnectTimeout="
contains "  and to stay silent" "$(cat "$WORK/ssh_args")" "ServerAliveInterval="
: >"$WORK/ssh_args"
EXTRA=(GIT_SSH_COMMAND="ssh -o Mine=yes")
WITH_PATH="$WORK/sshbin" run rc "$RC" $'y\n' forget far
EXTRA=()
check "the ssh command of the user is not touched" \
  "$(grep -c 'Mine=yes' "$WORK/ssh_args"):$(grep -c 'ConnectTimeout' "$WORK/ssh_args" || true)" 1:0
git -C "$RC" config remote.origin.url "$url"
git_stand_in "$WORK/spy" 'printf "%s\n" "${GIT_HTTP_LOW_SPEED_TIME:-none}" >>"'"$WORK/git_env"'"'
: >"$WORK/git_env"
WITH_PATH="$WORK/spy" run rc "$RC" $'n\n' forget far
check "http has a limit to go quiet" "$(tail -n 1 "$WORK/git_env")" 60
git config -f "$WORK/rc/home/.gitconfig" http.lowSpeedTime 500
: >"$WORK/git_env"
WITH_PATH="$WORK/spy" run rc "$RC" $'n\n' forget far
check "  and that of the user stays" "$(tail -n 1 "$WORK/git_env")" none
git config -f "$WORK/rc/home/.gitconfig" --unset http.lowSpeedTime

fi
if [ "$PART" = recovery ]; then
exec 7>&- 7<>"$FIFO"
echo "== a run that dies in the middle of its records"
# a real age file, encrypted for the folder: <computer> <folder> <file> [-a]
sealed() {
  lib "$1" "$2" "open_fleet; ensure_tool age; echo recovery | \"\$PROGRAM\" ${4:-} -r \"\$PUBLIC_KEY\" >'$3'"
}
state_of() { printf '{"encrypted_data": "%s", "encryption_version": "v0"}\n' "$1"; }
HOST_KEY='host.example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGhvc3RrZXk='
# full_instance <computer> <folder> <name>: every record an instance can have
full_instance() {
  lib "$1" "$2" "open_fleet; new_instance $3 acme"
  [ "$STATUS" = 0 ] || { echo "FAIL a record for $3: $OUT"; failed=1; }
  sealed "$1" "$2" "$WORK/recovery.age"
  state_of "server-$3" >"$WORK/server.tfstate"
  state_of "dns-$3" >"$WORK/dns.tfstate"
  lib "$1" "$2" "open_fleet; lock_instance $3 test; printf '%s\\n' '$HOST_KEY' >instances/$3/known_hosts
cp '$WORK/recovery.age' '$WORK/server.tfstate' '$WORK/dns.tfstate' instances/$3/"
  [ "$STATUS" = 0 ] || { echo "FAIL the records of $3: $OUT"; failed=1; }
  rm -rf "${WORK:?}/kept-$3"
  cp -R "$2/instances/$3" "$WORK/kept-$3"
}
RECORDS="instance.json known_hosts recovery.age server.tfstate dns.tfstate"
# whole <folder> <name> [remote]: every record is in archived/, as it was, and nowhere else
whole() {
  local file wrong=""
  for file in $RECORDS; do
    cmp -s "$WORK/kept-$2/$file" "$1/archived/$2/$file" || wrong="$wrong $file"
    [ ! -e "$1/instances/$2/$file" ] || wrong="$wrong left:$file"
    if [ -n "${3:-}" ]; then
      git -C "$3" cat-file blob "main:archived/$2/$file" 2>/dev/null | cmp -s "$WORK/kept-$2/$file" - || wrong="$wrong remote:$file"
    fi
  done
  [ ! -e "$1/instances/$2/lock.json" ] || wrong="$wrong lock"
  [ -z "${3:-}" ] || ! git -C "$3" cat-file -e "main:instances/$2/lock.json" 2>/dev/null || wrong="$wrong remote-lock"
  echo "${wrong:-whole}"
}
# what kills the run: <directory>/at says after what
KILL="$WORK/kill"
mkdir "$KILL"
cat >"$KILL/mv" <<STUB
#!/bin/sh
"$BIN/mv" "\$@" || exit 1
case "\$*" in *archived/*)
  echo x >>"$KILL/moves"
  [ "\$(cat "$KILL/at")" != "move-\$(wc -l <"$KILL/moves" | tr -d ' ')" ] || kill -9 \$PPID ;;
esac
STUB
cat >"$KILL/rm" <<STUB
#!/bin/sh
case "\$*" in *lock.json*) [ "\$(cat "$KILL/at")" != unlock ] || { kill -9 \$PPID; exit 1; } ;; esac
exec "$BIN/rm" "\$@"
STUB
git_stand_in "$KILL" 'at="$(cat "'"$KILL/at"'")"
case " $* " in
  *" commit "*"release "*) [ "$at" != commit ] || { "$real" "$@"; kill -9 $PPID; exit 1; } ;;
esac'
chmod +x "$KILL/mv" "$KILL/rm"
# killed_forget <computer> <folder> <name> <where> [remote]
killed_forget() {
  full_instance "$1" "$2" "$3"
  echo "$4" >"$KILL/at"
  rm -rf "${KILL:?}/moves"
  [ "$4" != push ] || git_stand_in "$KILL" 'case " $* " in *" push "*) [ ! -f "archived/'"$3"'/instance.json" ] || { kill -9 $PPID; exit 1; } ;; esac'
  WITH_PATH="$KILL" run "$1" "$2" $'y\n' forget "$3"
  check "forget of $3 is killed at $4" "$STATUS" 137
  run "$1" "$2" $'y\n' unlock "$3"
  check "  unlock frees it" "$STATUS" 0
  [ "$STATUS" = 0 ] || echo "$OUT"
  if [ -f "$2/instances/$3/instance.json" ]; then
    run "$1" "$2" $'y\n' forget "$3"
    check "  and forget can be run again" "$STATUS" 0
    [ "$STATUS" = 0 ] || echo "$OUT"
  fi
  check "  with nothing lost" "$(whole "$2" "$3" "${5:-}")" whole
}
new_fleet kg git
KG="$F" KGB="$FB"
for at in move-1 move-2 move-3 move-4 move-5 unlock commit push; do
  killed_forget kg "$KG" "g-$at" "$at" "$KGB"
done
check "  and the clone is clean" "$(git -C "$KG" status --porcelain --untracked-files=no)" ""
new_fleet kp
for at in move-1 move-2 move-3 move-4 move-5 unlock; do
  killed_forget kp "$F" "p-$at" "$at"
done

full_instance kg "$KG" wr
full_instance kg "$KG" other
lib kg "$KG" "open_fleet; lock_instance wr test; printf '%s\\n' '$(state_of rewritten)' >instances/wr/server.tfstate; kill -9 \$\$"
check "a run killed after it changed a record" "$STATUS" 137
run kg "$KG" $'y\n' forget other
check "  does not stop the work on another instance" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
run kg "$KG" $'y\n' forget wr
contains "  is locked, and nobody is told to undo a state" "$OUT" "unlock wr"
lacks "    " "$OUT" "undo"
run kg "$KG" $'y\n' unlock wr
check "  unlock frees it" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  and the state it wrote is in the remote" \
  "$(git -C "$KGB" cat-file blob main:instances/wr/server.tfstate)" "$(state_of rewritten)"

full_instance kg "$KG" bad
lib kg "$KG" "open_fleet; lock_instance bad test; printf '{\"resources\": [\"half\"]}' >instances/bad/server.tfstate; kill -9 \$\$"
run kg "$KG" $'y\n' unlock bad
kept="$(find "$KG/instances/bad" -name 'server.tfstate.kept-*')"
check "a record that cannot be committed is kept aside, never lost" \
  "$STATUS:$(cat "$kept" 2>/dev/null | jq -r '.resources[0]'):$(jq -r .encrypted_data "$KG/instances/bad/server.tfstate")" 0:half:server-bad
contains "  saying where" "$OUT" "server.tfstate.kept-"
run kg "$KG" $'y\n' forget bad
check "  and the instance is not stuck" "$STATUS" 0

echo "== a step of an operation"
full_instance kg "$KG" st
lib kg "$KG" "open_fleet; lock_instance st test; printf '%s\\n' '$(state_of stepped)' >instances/st/server.tfstate
record_step st server address 192.0.2.7 ssh_user root; kill -9 \$\$"
check "record_step writes, commits and pushes under the lock" \
  "$STATUS:$(git -C "$KGB" cat-file blob main:instances/st/instance.json | jq -r '"\(.step) \(.address) \(.ssh_user)"'):$(git -C "$KGB" cat-file blob main:instances/st/server.tfstate | jq -r .encrypted_data)" \
  "137:server 192.0.2.7 root:stepped"
run kg "$KG" $'y\n' unlock st
lib kg "$KG" 'open_fleet; record_step st server'
check "  and not without it" "$STATUS" 1

# hold_lib <computer> <folder> <code>: runs the code, which holds a lock, and waits for an answer
hold_lib() {
  environment "$1"
  : >"$WORK/held.log"
  rm -f "${WORK:?}/ready"
  sed '/^main "\$@"$/d' "$SCRIPT" >"$WORK/held.sh"
  (cd "$2" && exec env -i "${E[@]}" "${SHELL_WORDS[@]}" -c ". '$WORK/held.sh'
$3
: >'$WORK/ready'
read -r answer" <"$FIFO" >"$WORK/held.log" 2>&1 7>&-) &
  HELD=$!
  for _ in $(seq 300); do
    [ ! -e "$WORK/ready" ] || return 0
    sleep 0.1
  done
  echo "FAIL the held run never got there: $(cat "$WORK/held.log")"
  failed=1
}
finish_held() {
  echo >&7
  ended
  OUT="$(cat "$WORK/held.log")"
}
exec 7<>"$FIFO"

echo "== two runs on one clone, on two instances"
full_instance kg "$KG" one
full_instance kg "$KG" two
hold_lib kg "$KG" "open_fleet; lock_instance one test; printf '%s\\n' '$(state_of half)' >instances/one/server.tfstate"
new_fleet_clone="$WORK/kg/second"
git clone -q "$KGB" "$new_fleet_clone"
add_account kg "$new_fleet_clone" elsewhere
run kg "$KG" $'y\n' forget two
check "the other goes on, though the first has a record half written and the remote moved" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
finish_held
check "  and the first ends well" "$STATUS:$(git -C "$KGB" cat-file blob main:instances/one/server.tfstate | jq -r .encrypted_data)" 0:half

echo "== a lock removed while its run is alive"
full_instance kg "$KG" al
git -C "$new_fleet_clone" pull -q --ff-only
hold_lib kg "$KG" "open_fleet; lock_instance al test; printf '%s\\n' '$(state_of mine)' >instances/al/server.tfstate"
run kg "$new_fleet_clone" $'y\n' unlock al
finish_held
check "only removed: what the run wrote is pushed" \
  "$(git -C "$KGB" cat-file blob main:instances/al/server.tfstate | jq -r .encrypted_data):$(git -C "$KGB" cat-file -e main:instances/al/lock.json 2>/dev/null && echo lock)" mine:
contains "  and it says that the lock was removed" "$OUT" "was removed while this ran"
full_instance kg "$KG" be
git -C "$new_fleet_clone" pull -q --ff-only
hold_lib kg "$KG" "open_fleet; lock_instance be test; printf '%s\\n' '$(state_of mine)' >instances/be/server.tfstate"
run kg "$new_fleet_clone" $'y\n' unlock be
lib kg "$new_fleet_clone" "open_fleet; lock_instance be test; printf '%s\\n' '$(state_of theirs)' >instances/be/server.tfstate"
finish_held
check "removed and the record changed by another: theirs stays in the remote" \
  "$(git -C "$KGB" cat-file blob main:instances/be/server.tfstate | jq -r .encrypted_data)" theirs
contains "  it says that this run's is not there" "$OUT" "not in the remote"
branch="$(git -C "$KG" for-each-ref --format='%(refname:short)' 'refs/heads/saved/*' | tail -n 1)"
check "  and keeps it in a branch that it names" \
  "$(git -C "$KG" cat-file blob "$branch:instances/be/server.tfstate" 2>/dev/null | jq -r .encrypted_data):$(! echo "$OUT" | grep -qF "$branch" || echo named)" mine:named
run kg "$KG" $'y\n' forget be
check "  and the clone is not stuck" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
full_instance kg "$KG" ga
git -C "$new_fleet_clone" pull -q --ff-only
hold_lib kg "$KG" "open_fleet; lock_instance ga test; printf '%s\\n' '$(state_of mine)' >instances/ga/server.tfstate"
run kg "$new_fleet_clone" $'y\n' unlock ga
lib kg "$new_fleet_clone" "open_fleet; lock_instance ga test; LOCKED=''"
finish_held
check "removed and taken by another: their lock stays" \
  "$(git -C "$KGB" cat-file -e main:instances/ga/lock.json && echo lock):$(git -C "$KGB" cat-file blob main:instances/ga/server.tfstate | jq -r .encrypted_data)" lock:server-ga
contains "  and it says that this run's records are not in the remote" "$OUT" "not in the remote"

echo "== the last push of a run fails"
full_instance kg "$KG" fp
git -C "$KG" pull -q --ff-only
hold kg "$KG" fp
printf '#!/bin/sh\nexit 1\n' >"$KGB/hooks/pre-receive"
chmod +x "$KGB/hooks/pre-receive"
printf 'y\n' >&7
ended
rm "$KGB/hooks/pre-receive"
contains "it says that it is not pushed" "$(cat "$WORK/held.log")" "not pushed"
run kg "$KG" '' unlock fp
check "unlock in that clone pushes what is pending" "$STATUS:$(whole "$KG" fp "$KGB")" 0:whole
[ "$STATUS" = 0 ] || echo "$OUT"
exec 7>&-

fi

# ── create, ssh and list (SPRINT-171) ───────────────────────────────────────────────────────────

case "$PART" in (create | corrections | cloud | destroy | billing | removal | backup | restore | rebuild | droplet | real | prepare | open | store | mail)
# shellcheck source-path=SCRIPTDIR source=server_stubs.sh
. "$FLEET_DIR/server_stubs.sh"
mkdir "$WORK/age"
tar -xzf "$FLEET_TEST_ARCHIVES/$HOST_ARCHIVE" -C "$WORK"
RELEASE="$WORK/release"
make_release "$RELEASE"
WITH_PATH="$SSH_BIN"
OR_KEY='sk-or-v1-0123456789abcdef_test-KEY'
SECRETS+=("$OR_KEY")
EMAIL=instance-admin@example.org
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_LIST_SECONDS=8)
server_account() { # <account> <base domain>
  printf '%s\n' "$1" server "$2" "$SSH_KEY" '' backups https://s3.example.org eu-central /copies/ \
    "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" ''
}
new_fleet_of_servers() { # <computer>: F its folder and FB its remote
  computer "$1"
  F="$WORK/$1/fleet" FB="$WORK/$1.git"
  git init -q --bare "$FB"
  git clone -q "$FB" "$F" 2>/dev/null
  run "$1" "$F" "$(server_account own example.org; echo .)" init
  [ "$STATUS" = 0 ] || { echo "FAIL the fleet of $1: $OUT"; failed=1; }
}
# the answers of a first `create`: address, user, domain, e-mail, key, who hosts, who stores, start, host key,
# then whatever follows
answers() { # <address> <user> <domain> [more]...
  local address="$1" user="$2" domain="$3"
  shift 3
  printf '%s\n' "$address" "$user" "$domain" "$EMAIL" "$OR_KEY" '' hetzner backblaze y y "$@"
}
# of a later one: yes to the server shown, the key when nothing is installed yet, then whatever follows
resume() { printf '%s\n' y "$OR_KEY" '' "$@"; }
do_create() { # <name> <input>
  run c "$F" "$2
." create "$1"
}
field_of() { jq -r ".$2" "$F/instances/$1/instance.json" 2>/dev/null; }
remote_field() { git -C "$FB" cat-file blob "main:instances/$1/instance.json" 2>/dev/null | jq -r ".$2"; }
password_of() { sed -n "s/^TEJENTE_ADMIN_PASSWORD='\(.*\)'\$/\1/p" "$1/opt/.env"; }
# the recovery key of an instance, opened with the fleet key
recovery_of() { # <name>
  local fleet_key
  fleet_key="$(cat "$WORK"/c/home/.config/tejente-fleet/secrets/*.fleet-key)"
  printf '%s\n' "$fleet_key" | "$WORK/age/age" -d -i - "$F/instances/$1/recovery.age"
}
opens() { # <identity> <file>
  printf '%s\n' "$1" | "$WORK/age/age" -d -i - "$2" >/dev/null 2>&1 && echo yes || echo no
}
# what an installation would change: not what the server has from its system
server_snapshot() { (cd "$1" && find opt usr etc -type f ! -path etc/os-release ! -path 'etc/ssh/*' -exec sha256sum {} + | sort); }
left_on_server() { ls -A "$1/tmp"; }
times_in() { grep -cF -- "$2" <<<"$1" || true; }

case "$PART" in (create | corrections) new_fleet_of_servers c ;; esac

;;
esac

if [ "$PART" = create ]; then
echo "== create, from a clean server"
new_server one 192.0.2.10
ONE="$S"
touch "$S/state/sudo" "$S/state/systemd"
do_create shop "$(answers 192.0.2.10 admin '' yes)"
# the empty domain takes the default: it does not resolve yet
check "a domain that does not resolve stops it, with no answer left" "$STATUS:$(field_of shop step)" 1:host
contains "  naming the record to create" "$OUT" "shop.example.org  A     192.0.2.10"
contains "  and the ports to open" "$OUT" "80"
check "  and nothing was installed" "$([ -e "$ONE/opt/.env" ] || echo none)" none
echo 192.0.2.10 >"$ONE/state/dns4_shop.example.org"
echo 2001:db8::99 >"$ONE/state/dns6_shop.example.org"
do_create shop "$(resume q)"
check "an AAAA record that points elsewhere stops it too" "$STATUS" 1
contains "  saying which" "$OUT" "2001:db8::99"
rm "$ONE/state/dns6_shop.example.org"
do_create shop "$(resume yes)"
check "create ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
FIRST="$OUT"
check "  recorded and pushed" "$(remote_field shop step):$(remote_field shop version):$(remote_field shop address):$(remote_field shop ssh_user):$(remote_field shop domain)" \
  "done:v9.9.9:192.0.2.10:admin:shop.example.org"
check "  with its host key and its recovery key, and no lock" \
  "$(remote_has_in() { git -C "$FB" cat-file -e "main:$1" 2>/dev/null && printf yes; }; remote_has_in instances/shop/known_hosts; remote_has_in instances/shop/recovery.age; remote_has_in instances/shop/lock.json)" yesyes
contains "  the key reached the installation as typed" "$(cat "$ONE/opt/.env")" "OPENROUTER_API_KEY='$OR_KEY'"
check "  with the address, the administrator and a generated password" \
  "$(grep -c -e "TEJENTE_PUBLIC_URL='https://shop.example.org'" -e "TEJENTE_ADMIN_EMAIL='$EMAIL'" "$ONE/opt/.env"):$(password_of "$ONE" | grep -cE '^[0-9a-f]{32}$')" 2:1
check "  the settings of the backups, with the prefix of the instance" \
  "$(grep -c -e "^BACKUP_1_PREFIX='copies/shop'\$" -e "^BACKUP_1_BUCKET='backups'\$" -e "^BACKUP_1_ENDPOINT='https://s3.example.org'\$" "$ONE/opt/backup.conf")" 3
contains "  the credential that writes" "$(cat "$ONE/opt/backup.conf")" "BACKUP_1_SECRET_ACCESS_KEY='$WRITE_SECRET'"
lacks "  and not the one that reads" "$(cat "$ONE/opt/backup.conf")" "r3ad"
check "  a first backup was made" "$([ -s "$ONE/state/backup.age" ] && echo yes)" yes
KEY_ONE="$(recovery_of shop)"
check "  which its recovery key opens" "$(opens "$KEY_ONE" "$ONE/state/backup.age")" yes
check "  the password is shown once" "$(times_in "$FIRST" "$(password_of "$ONE")")" 1
check "  and the recovery key too" "$(times_in "$FIRST" "$KEY_ONE")" 1
contains "  asking to store them outside" "$FIRST" "outside"
contains "  with the address to sign in" "$FIRST" "https://shop.example.org/log-in"
check "  nothing left in the temporary directory of the server" "$(left_on_server "$ONE")" ""

before="$(snapshot "$F")$(server_snapshot "$ONE")"
asked="$(grep -c '^ssh' "$ARGV")"
do_create shop ''
check "a finished instance: nothing changes and no server is asked" \
  "$STATUS:$(grep -c '^ssh' "$ARGV"):$([ "$(snapshot "$F")$(server_snapshot "$ONE")" = "$before" ] && echo same)" "0:$asked:same"

echo "== stopped at each step, and run again"
new_server two 192.0.2.11:2222
TWO="$S"
touch "$S/state/systemd"
# as root, with a domain of the client
echo 192.0.2.11 >"$S/state/dns4_acme.example.net"
echo before >"$S/state/cut_preflight"
do_create blog "$(answers 192.0.2.11:2222 '' acme.example.net)"
check "cut while the server is looked at: nothing is recorded" "$STATUS:$([ -e "$F/instances/blog" ] || echo none)" 1:none
rm "$S/state/cut_preflight"
echo before >"$S/state/cut_domain"
do_create blog "$(answers 192.0.2.11:2222 '' acme.example.net)"
check "cut at the domain: the host is recorded" "$STATUS:$(field_of blog step):$(field_of blog ssh_user)" 1:host:root
rm "$S/state/cut_domain"
echo half >"$S/state/cut_install"
do_create blog "$(resume)"$'\n'
check "cut while the files travel: nothing of them ran" \
  "$STATUS:$(field_of blog step):$([ -e "$S/opt/.env" ] || echo none):$(left_on_server "$S")" 1:domain:none:
rm "$S/state/cut_install"
touch "$S/state/fail_start"
do_create blog "$(resume)"$'\n'
check "the services do not get healthy: it stops at the installation" "$STATUS:$(field_of blog step)" 1:domain
env_two="$(sha256sum "$S/opt/.env" | cut -c1-64)"
rm "$S/state/fail_start"
echo after >"$S/state/cut_install"
do_create blog y
check "cut after installing: run again, it asks for no key" "$STATUS:$(field_of blog step)" 1:domain
rm "$S/state/cut_install"
echo after >"$S/state/cut_password"
do_create blog y
check "cut before showing: nothing was shown" "$STATUS:$(field_of blog step):$(times_in "$OUT" AGE-SECRET-KEY-)" 1:recovery:0
rm "$S/state/cut_password"
do_create blog $'y\nno'
check "shown and not stored: it stops, and the step is not recorded" "$STATUS:$(field_of blog step)" 1:recovery
shown="$(password_of "$S")"
check "  having shown it" "$(times_in "$OUT" "$shown")" 1
echo before >"$S/state/cut_backups"
do_create blog $'y\nyes'
check "cut at the backups, after it was stored" "$STATUS:$(field_of blog step)" 1:shown
contains "  it was shown again, having not been confirmed" "$OUT" "$shown"
echo after >"$S/state/cut_backups"
do_create blog y
check "cut after the backups" "$STATUS:$(field_of blog step)" 1:shown
lacks "  and what was stored is not shown again" "$OUT" "$shown"
rm "$S/state/cut_backups"
do_create blog y
check "run again, it ends" "$STATUS:$(field_of blog step)" 0:done
[ "$STATUS" = 0 ] || echo "$OUT"
check "  installed once, with the same .env byte for byte" \
  "$(wc -l <"$S/state/installs" | tr -d ' '):$(sha256sum "$S/opt/.env" | cut -c1-64)" "1:$env_two"
check "  nothing left in the temporary directory of the server" "$(left_on_server "$S")" ""
check "the backup of one instance does not open with the key of another" \
  "$(opens "$(recovery_of blog)" "$S/state/backup.age"):$(opens "$KEY_ONE" "$S/state/backup.age")" yes:no

echo "== a server without systemd"
new_server nosd 192.0.2.12
echo 192.0.2.12 >"$S/state/dns4_nosd.example.org"
do_create nosd "$(answers 192.0.2.12 root '' yes)"
check "it stops at the backups" "$STATUS:$(field_of nosd step)" 1:shown
contains "  saying why" "$OUT" "does not run systemd"
contains "  and how to go on" "$OUT" "create nosd"
touch "$S/state/systemd"
do_create nosd y
check "  and goes on when it does" "$STATUS:$(field_of nosd step)" 0:done

echo "== what stops it before anything changes"
new_server poor 192.0.2.13
do_create poor "$(answers 192.0.2.13 admin '')"
check "a user that is not root and whose sudo asks a password" "$STATUS" 1
contains "  says what is missing" "$OUT" "sudo"
check "  and nothing is changed nor recorded" \
  "$(server_snapshot "$S"):$([ -e "$F/instances/poor" ] || echo none):$(grep -c -v -e '^preflight' "$S/state/phases")" ":none:0"
new_server full 192.0.2.14
mkdir -p "$S/opt" "$S/usr"
echo 'TEJENTE_VAULT_KEY=x' >"$S/opt/.env"
before="$(server_snapshot "$S")"
do_create full "$(answers 192.0.2.14 root '')"
check "Tejente installed and not in the folder: it stops" "$STATUS" 1
contains "  saying so" "$OUT" "already"
check "  touching nothing" "$(server_snapshot "$S"):$([ -e "$F/instances/full" ] || echo none)" "$before:none"
do_create other "$(answers 192.0.2.10 root '')"
check "and a server that another instance of the folder installed" "$STATUS:$([ -e "$F/instances/other" ] || echo none)" 1:none
new_server claimed 192.0.2.15
echo "fleet=0000000000000000 instance=x" >"$S/etc/tejente-fleet-instance"
do_create claimed "$(answers 192.0.2.15 root '')"
check "a server another create claimed" "$STATUS:$([ -e "$F/instances/claimed" ] || echo none)" 1:none
new_server byhand 192.0.2.16
echo 192.0.2.16 >"$S/state/dns4_byhand.example.org"
touch "$S/state/fail_install"
do_create byhand "$(answers 192.0.2.16 root '')"
rm "$S/state/fail_install"
printf "TEJENTE_PUBLIC_URL='https://byhand.example.org'\nTEJENTE_ADMIN_EMAIL='someone@example.org'\n" >"$S/opt/.env"
before="$(server_snapshot "$S")"
do_create byhand "$(resume yes)"
check "installed by hand after a create that failed: it is not taken as ours" \
  "$STATUS:$([ "$(server_snapshot "$S")" = "$before" ] && echo same)" 1:same
new_server refused 192.0.2.17
do_create refused "$(printf '%s\n' 192.0.2.17 root '' "$EMAIL" "$OR_KEY" '' hetzner backblaze y n)"
check "a host key that is not confirmed" "$STATUS:$([ -e "$F/instances/refused" ] || echo none):$([ -e "$S/state/phases" ] || echo none)" 1:none:none
do_create refused "$(printf '%s\n' 192.0.2.17 root '' "$EMAIL" "$OR_KEY" '' hetzner backblaze n)"
check "a no before starting" "$STATUS:$([ -e "$F/instances/refused" ] || echo none)" 0:none
do_create refused "$(printf '%s\n' 192.0.2.17 root '' "$EMAIL" "$OR_KEY" '' hetzner '' n)"
contains "not saying who stores the copies is warned" "$OUT" "warning"
do_create refused "$(printf '%s\n' 192.0.2.17 root '' "$EMAIL" "$OR_KEY" '' Hetzner hetzner n)"
contains "and so is the same provider for both" "$OUT" "same provider"
for bad in '-oProxyCommand=x' 'a b' 'h:notaport' 'h;x'; do
  do_create refused "$bad"
  check "the address '$bad' is refused" "$STATUS" 1
done
do_create refused "$(printf '%s\n' 192.0.2.17 '-oProxyCommand=x')"
check "and such a user" "$STATUS" 1
cp -R "$RELEASE" "$WORK/bad_release"
echo tampered >>"$WORK/bad_release/tejente"
EXTRA=(TEJENTE_FLEET_RELEASE="$WORK/bad_release")
do_create refused "$(answers 192.0.2.17 root '')"
check "files that do not match SHA256SUMS" "$STATUS:$([ -e "$S/state/phases" ] || echo none)" 1:none
EXTRA=()
do_create refused ''
check "and with no files of a release" "$STATUS" 1
contains "  saying where they go" "$OUT" "TEJENTE_FLEET_RELEASE"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_LIST_SECONDS=8)

echo "== a proxy in front"
new_server proxy 192.0.2.18
touch "$S/state/systemd"
echo 198.51.100.7 >"$S/state/dns4_front.example.org"
do_create front "$(answers 192.0.2.18 root '' c yes)"
check "the user goes on" "$STATUS:$(field_of front step)" 0:done

echo "== ssh and list"
run c "$F" '' ssh shop
check "ssh opens a session on its server" "$STATUS:$(tail -n 1 <<<"$OUT")" "0:SESSION admin@192.0.2.10"
run c "$F" '' ssh ghost
check "  not of an instance that is not there" "$STATUS" 1
run c "$F" '' list
check "list" "$STATUS" 0
contains "  version, health and last backup" "$(grep '^shop ' <<<"$OUT")" "v9.9.9"
contains "  " "$(grep '^shop ' <<<"$OUT")" "healthy"
contains "  " "$(grep '^shop ' <<<"$OUT")" "ok 2026-12-30"
touch "$TWO/state/hang" "$ONE/state/sick"
started=$SECONDS
run c "$F" '' list
check "with one server that never answers, it ends in a limited time" "$STATUS:$([ $((SECONDS - started)) -lt 30 ] && echo soon)" 0:soon
contains "  it is shown as such" "$(grep '^blog ' <<<"$OUT")" "unreachable"
contains "  and the others as they are" "$(grep '^shop ' <<<"$OUT")" "unhealthy"
contains "  " "$(grep '^front ' <<<"$OUT")" "healthy"
rm "$TWO/state/hang" "$ONE/state/sick"
mv "$HOSTS" "$HOSTS.away"
mkdir "$HOSTS"
run c "$F" '' list
check "without network, it still lists" "$STATUS:$(grep -c unreachable <<<"$OUT")" 0:5
rmdir "$HOSTS"
mv "$HOSTS.away" "$HOSTS"

echo "== a host key that changed"
new_server moved 192.0.2.19
echo 192.0.2.19 >"$S/state/dns4_moved.example.org"
touch "$S/state/fail_install"
do_create moved "$(answers 192.0.2.19 root '')"
rm "$S/state/fail_install" "$S/state/hostkey" "$S/state/hostkey.pub"
ssh-keygen -q -t ed25519 -N '' -C '' -f "$S/state/hostkey"
phases="$(cat "$S/state/phases")"
kept="$(cat "$F/instances/moved/known_hosts")"
do_create moved "$(resume yes)"
check "create stops" "$STATUS:$(cat "$S/state/phases" | wc -l | tr -d ' ')" "1:$(wc -l <<<"$phases" | tr -d ' ')"
contains "  saying so" "$OUT" "host key"
run c "$F" '' ssh moved
check "ssh stops" "$STATUS" 1
contains "  saying so" "$OUT" "host key of its server is not the one"
lacks "  with no session" "$OUT" "SESSION"
run c "$F" '' list
contains "list shows it" "$(grep '^moved ' <<<"$OUT")" "host key changed"
check "  and the key kept is the same" "$(cat "$F/instances/moved/known_hosts")" "$kept"

echo "== the options of ssh"
ssh_lines="$(grep '^ssh ' "$ARGV")"
check "never StrictHostKeyChecking off" "$(grep -c -e 'StrictHostKeyChecking=no' -e 'accept-new' <<<"$ssh_lines" || true)" 0
check "every one ignores the configuration of the user and has a time limit" \
  "$(grep -v -e '-F /dev/null .*ConnectTimeout=' <<<"$ssh_lines" | grep -c . || true)" 0

echo "== no secret in the arguments of the servers, nor in the folder"
found=""
for secret in "$OR_KEY" "$WRITE_SECRET" "$WRITE_ID" "$(password_of "$ONE")" "$KEY_ONE"; do
  ! cat "$WORK"/servers/*/argv "$ARGV" | grep -qF -- "$secret" || found="$found argv"
  ! { git -C "$FB" log --all -p; find "$F" -type f -exec cat {} +; } | grep -qF -- "$secret" || found="$found folder"
done
check "none" "$found" ""
lacks "nor the key of OpenRouter or of the stores in any output" "$(cat "$ALL_OUTPUT")" "$OR_KEY"
check "nothing left in the temporary directory of any server" "$(find "$WORK"/servers/*/tmp -mindepth 1)" ""
fi

if [ "$PART" = corrections ]; then
echo "== the domain can be corrected until Tejente is installed"
new_server typo 192.0.2.20
touch "$S/state/systemd"
echo 192.0.2.20 >"$S/state/dns4_right.example.org"
do_create typo "$(answers 192.0.2.20 root tyop.example.org q)"
check "stopped at a mistyped domain" "$STATUS:$(field_of typo domain):$(field_of typo step)" 1:tyop.example.org:host
do_create typo "$(resume d 'not a domain' d right.example.org yes)"
check "run again, it is changed there" "$STATUS:$(remote_field typo domain):$(remote_field typo step)" 0:right.example.org:done
contains "  refusing what is not a domain" "$OUT" "it is not a domain"
contains "  and installed with the new one" "$(cat "$S/opt/.env")" "TEJENTE_PUBLIC_URL='https://right.example.org'"

echo "== a later run shows the server and asks before it sends anything"
new_server again 192.0.2.21
touch "$S/state/fail_install"
echo 192.0.2.21 >"$S/state/dns4_again.example.org"
do_create again "$(answers 192.0.2.21 root '')"
rm "$S/state/fail_install"
phases="$(wc -l <"$S/state/phases")"
do_create again n
check "a no sends nothing" "$STATUS:$(wc -l <"$S/state/phases")" "1:$phases"
contains "  having shown the address" "$OUT" "root@192.0.2.21"
contains "  and the fingerprint of the host key" "$OUT" "$(ssh-keygen -l -f "$S/state/hostkey.pub" | awk '{ print $2 }')"

echo "== a clone that is behind"
new_server behind 192.0.2.22
echo 192.0.2.22 >"$S/state/dns4_behind.example.org"
computer d
git clone -q "$FB" "$WORK/d/fleet"
do_create behind "$(answers 192.0.2.22 root '' no)"
EXTRA+=(TEJENTE_FLEET_KEY="$(cat "$WORK"/c/home/.config/tejente-fleet/secrets/*.fleet-key)"
  TEJENTE_FLEET_OWN_DEST1_WRITE_KEY_ID="$WRITE_ID" TEJENTE_FLEET_OWN_DEST1_WRITE_SECRET="$WRITE_SECRET")
touch "$S/state/systemd"
run d "$WORK/d/fleet" $'y\nyes\n' create behind
check "another computer goes on with it" "$STATUS:$(remote_field behind step)" 0:done
[ "$STATUS" = 0 ] || echo "$OUT"
run c "$F" '' create behind
check "and the first, now behind, finds it done" "$STATUS:$(field_of behind step)" 0:done
contains "  saying so" "$OUT" "nothing to do"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_LIST_SECONDS=8)

echo "== variables of the user with the names of the script"
# every program of the computer writes down its environment
SPY="$WORK/spy"
mkdir "$SPY"
for tool in ssh ssh-keyscan ssh-keygen git jq sed awk od tr base64 head cat grep mktemp mv rm sleep uname sha256sum \
  find mkdir cut sort wc date chmod; do
  real="$(PATH="$SSH_BIN:$BIN:/usr/bin:/bin" command -v "$tool")" || continue # a Mac lacks some
  printf '#!/bin/sh\n/usr/bin/env >>"%s"\nexec "%s" "$@"\n' "$WORK/environment" "$real" >"$SPY/$tool"
  chmod +x "$SPY/$tool"
done
new_server exported 192.0.2.23
touch "$S/state/systemd"
echo 192.0.2.23 >"$S/state/dns4_exported.example.org"
for name in SECRET REPLY FLEET_KEY TYPED KEYS given answer encoded s_value s_rest PASSWORD OPENROUTER password \
  IDENTITY made found SAID QUOTED q_rest c_rest c_done h_said identity PENDING_1_VALUE PENDING_5_VALUE \
  K_ID K_SECRET c_wid c_wkey c_rid c_rkey; do
  EXTRA+=("$name=exported-by-the-user")
done
WITH_PATH="$SPY:$SSH_BIN"
: >"$WORK/environment"
do_create exported "$(answers 192.0.2.23 root '' yes)"
check "create ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
WITH_PATH="$SSH_BIN"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_LIST_SECONDS=8)
check "  and the programs were seen" "$([ -s "$WORK/environment" ] && echo yes)" yes
found=""
for secret in "$(password_of "$S")" "$OR_KEY" "$(recovery_of exported)" "$WRITE_SECRET" \
  "$(cat "$WORK"/c/home/.config/tejente-fleet/secrets/*.fleet-key)"; do
  ! grep -qF -- "$secret" "$WORK/environment" || found="$found yes"
done
check "no program got a secret by its environment" "$found" ""
rm "$WORK/environment"

echo "== what a server says"
new_server loud 192.0.2.24
touch "$S/state/systemd" "$S/state/noisy" "$S/state/banner"
echo 192.0.2.24 >"$S/state/dns4_loud.example.org"
do_create loud "$(answers 192.0.2.24 root '' yes)"
check "create ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  no control character reaches the terminal" \
  "$(($(printf '%s' "$OUT" | LC_ALL=C tr -cd '\000-\010\013-\037\177' | wc -c)))" 0
contains "  and the installer is shown" "$OUT" "Tejente is running."
contains "  with its own words" "$OUT" "red"
contains "  and the banner" "$OUT" "of the server"
contains "  and the backups" "$OUT" "scheduled"
new_server louder 192.0.2.25
touch "$S/state/fail_install"
echo 192.0.2.25 >"$S/state/dns4_louder.example.org"
do_create louder "$(answers 192.0.2.25 root '')"
check "a step that fails is still seen as failed" "$STATUS:$(field_of louder step)" 1:domain
rm "$S/state/fail_install"

echo "== list tells apart what answers"
S="$WORK/servers/loud"
rm "$S/state/banner" "$S/state/noisy"
touch "$S/state/dockerdown"
run c "$F" '' list
contains "Docker down" "$(grep '^loud ' <<<"$OUT")" "docker down"
rm "$S/state/dockerdown" "$S/bin/docker"
touch "$S/state/nodocker"
run c "$F" '' list
contains "Docker not installed" "$(grep '^loud ' <<<"$OUT")" "no docker"
rm "$S/state/nodocker"
printf 'date=2026-12-31T03:00:00Z\nresult=failed\nlast_ok=2026-12-30T03:00:00Z\n' >"$S/opt/backup.status"
printf '#!/bin/sh\nexit 0\n' >"$S/bin/docker"
chmod +x "$S/bin/docker"
run c "$F" '' list
contains "a failed backup, with the last good one" "$(grep '^loud ' <<<"$OUT")" \
  "FAILED 2026-12-31T03:00:00Z, last good 2026-12-30T03:00:00Z"
touch "$S/state/flood"
started=$SECONDS
run c "$F" '' list
check "an answer with no end does not stop list" "$STATUS:$([ $((SECONDS - started)) -lt 30 ] && echo soon)" 0:soon
check "  nor fills the output" "$([ "${#OUT}" -lt 100000 ] && echo short)" short
rm "$S/state/flood"

echo "== an account with no destination of backups"
computer e
F="$WORK/e/fleet" FB="$WORK/e.git"
git init -q --bare "$FB"
git clone -q "$FB" "$F" 2>/dev/null
run e "$F" "$(printf '%s\n' own server example.org "$SSH_KEY" '' ''; echo .)" init
e_create() {
  run e "$F" "$2
." create "$1"
}
new_server alone 192.0.2.26
ALONE="$S"
touch "$S/state/systemd"
echo 192.0.2.26 >"$S/state/dns4_alone.example.org"
e_create alone "$(printf '%s\n' 192.0.2.26 root '' "$EMAIL" "$OR_KEY" '' y y yes)"
check "create ends without backups" "$STATUS:$(field_of alone step):$([ -e "$S/opt/backup.conf" ] || echo none)" \
  0:done:none
contains "  saying so" "$OUT" "has NO backups"
contains "  and what to do" "$OUT" "tejente-fleet create alone"
new_server hand 192.0.2.27
HAND="$S"
touch "$S/state/systemd"
echo 192.0.2.27 >"$S/state/dns4_hand.example.org"
e_create hand "$(printf '%s\n' 192.0.2.27 root '' "$EMAIL" "$OR_KEY" '' y y yes)"
e_create alone ''
contains "with still no destination there is nothing to do" "$OUT" "nothing to do"
run e "$F" "$(printf '%s\n' own '' n y backups https://s3.example.org '' '' "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" \
  "$READ_SECRET" ''; echo .)" init
check "the account gets a destination" "$STATUS" 0
e_create alone y
check "create run again configures the backups" "$STATUS:$([ -s "$ALONE/state/backup.age" ] && echo made)" 0:made
[ "$STATUS" = 0 ] || echo "$OUT"
check "  without installing again" "$(wc -l <"$ALONE/state/installs" | tr -d ' ')" 1
e_create alone ''
contains "  and then there is nothing to do" "$OUT" "nothing to do"
echo "BACKUP_AT='05:00'" >"$HAND/opt/backup.conf"
e_create hand y
check "backups set by hand on the server are left as they are" "$STATUS:$(cat "$HAND/opt/backup.conf")" \
  "0:BACKUP_AT='05:00'"
e_create hand ''
contains "  and not asked about again" "$OUT" "nothing to do"
F="$WORK/c/fleet" FB="$WORK/c.git"

fi

# ── create and destroy in DigitalOcean (SPRINT-172) ─────────────────────────────────────────────

# ── prepare, open and config (SPRINT-176) ───────────────────────────────────────────────────────

# a server just installed: it takes a password and no key, and sudo asks one
clean_ubuntu() { # <name> <address>
  new_server "$1" "$2"
  touch "$S/state/keys" "$S/state/systemd"
}
prepared() { run c "$F" "$2
." prepare "$1"; }
passwords() { sort "$1/state/passwords" 2>/dev/null | paste -sd, -; }
my_key() { echo "$WORK/c/home/.config/tejente-fleet/ssh/id_ed25519"; }
keys_of() { cat "$1/.ssh/authorized_keys" 2>/dev/null | grep -c . || true; }
sudoers_of() { cat "$1/etc/sudoers.d/tejente-fleet" 2>/dev/null || true; }
phase_count() { cat "$1/state/phases" 2>/dev/null | grep -c "^$2 " || true; }
GRANT="# written by tejente-fleet prepare
ops ALL=(ALL) NOPASSWD: ALL"

if [ "$PART" = prepare ]; then
echo "== prepare, on a server with a password and nothing else"
new_fleet_of_servers c
clean_ubuntu p1 192.0.2.50
ONE="$S"
sent="$(grep -c '^ssh ' "$ARGV" || true)"
prepared ops@192.0.2.50 n
check "FL7 with the host key not confirmed, it stops" "$STATUS" 1
check "  and nothing was sent" "$(grep -c '^ssh ' "$ARGV" || true):$(keys_of "$ONE")" "$sent:0"
prepared ops@192.0.2.50 $'y\nn'
check "  the permission not given: nothing is written" "$STATUS:$(keys_of "$ONE"):$(phase_count "$ONE" access)" "1:0:0"
contains "  after saying what it means" "$OUT" "run any command as root with NO"

before="$(snapshot "$F")"
prepared ops@192.0.2.50 $'y\ny'
check "FL7 it gets the server ready" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  saying so" "$OUT" "192.0.2.50 is ready"
check "  the passwords were asked once each, by ssh and by sudo" "$(passwords "$ONE")" "ssh ops,sudo ops"
check "  the key of this computer, of mode 600, outside the folder" "$(stat -c %a "$(my_key)")" 600
check "  in authorized_keys, as one line" "$(cat "$ONE/.ssh/authorized_keys")" \
  "$(cut -d' ' -f1,2 "$(my_key).pub") tejente-fleet"
check "  with its modes" "$(stat -c %a "$ONE/.ssh"):$(stat -c %a "$ONE/.ssh/authorized_keys")" 700:600
check "  and the permission of sudo, of mode 440" "$(sudoers_of "$ONE"):$(stat -c %a "$ONE/etc/sudoers.d/tejente-fleet")" "$GRANT:440"
check "  nothing left beside it" "$(ls -A "$ONE/etc/sudoers.d")" tejente-fleet
check "  and nothing written in the folder" "$(snapshot "$F")" "$before"
check "  the key is remembered for that user and server" "$(cat "$WORK/c/home/.config/tejente-fleet/ssh/servers/ops@192.0.2.50_22")" "$(my_key)"

first="$(sha256sum "$ONE/.ssh/authorized_keys" "$ONE/etc/sudoers.d/tejente-fleet")"
prepared ops@192.0.2.50 y
check "FL7 run again, it changes nothing" \
  "$STATUS:$(sha256sum "$ONE/.ssh/authorized_keys" "$ONE/etc/sudoers.d/tejente-fleet"):$(passwords "$ONE"):$(phase_count "$ONE" access)" "0:$first:ssh ops,sudo ops:1"

echo 192.0.2.50 >"$ONE/state/dns4_shop.example.org"
do_create shop "$(printf '%s\n' 192.0.2.50 ops '' "$EMAIL" "$OR_KEY" '' hetzner backblaze y y yes)"
check "FL7 create takes that server with the remembered key" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  which every command uses" "$(cat "$ARGV")" "-i $(my_key) -o IdentitiesOnly=yes -p 22 -l ops -- 192.0.2.50"
ssh-keygen -q -t ed25519 -N '' -f "$WORK/named_key"
EXTRA+=(TEJENTE_FLEET_SSH_IDENTITY="$WORK/named_key")
run c "$F" '.' ssh shop
contains "  and TEJENTE_FLEET_SSH_IDENTITY wins over it" "$(grep '^ssh ' "$ARGV" | tail -n 1)" "-i $WORK/named_key "
echo "== prepare, with a key of one's own"
clean_ubuntu p2 192.0.2.51
TWO="$S"
prepared 192.0.2.51 $'y\ny'
check "that key is added, and root gets no file of sudoers" \
  "$STATUS:$(cat "$TWO/.ssh/authorized_keys"):$(sudoers_of "$TWO"):$(passwords "$TWO")" \
  "0:$(cut -d' ' -f1,2 "$WORK/named_key.pub") tejente-fleet::ssh root"
check "  and it is the one remembered" "$(cat "$WORK/c/home/.config/tejente-fleet/ssh/servers/root@192.0.2.51_22")" "$WORK/named_key"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_LIST_SECONDS=8)

echo "== prepare, what is left alone"
clean_ubuntu p3 192.0.2.52
mkdir "$S/.ssh" && printf '%s me\nssh-rsa AAAAB3 other' "# a comment" >"$S/.ssh/authorized_keys"
printf 'kept\n' >"$S/etc/sudoers.d/other"
printf '# written by tejente-fleet prepare\nadmin ALL=(ALL) NOPASSWD: ALL\n' >"$S/etc/sudoers.d/tejente-fleet"
prepared ops@192.0.2.52 $'y\ny'
check "other lines and users stay" "$STATUS:$(head -n 2 "$S/.ssh/authorized_keys" | paste -sd'|' -):$(keys_of "$S"):$(cat "$S/etc/sudoers.d/other")" \
  "0:# a comment me|ssh-rsa AAAAB3 other:3:kept"
check "  in the file of sudoers too" "$(sudoers_of "$S")" "$(printf '# written by tejente-fleet prepare\nadmin ALL=(ALL) NOPASSWD: ALL\nops ALL=(ALL) NOPASSWD: ALL')"
for failing in visudo_refuses su_fails visudo_refuses_all; do
  clean_ubuntu "p$failing" 192.0.2.53
  touch "$S/state/$failing"
  prepared ops@192.0.2.53 $'y\ny'
  check "FL8 $failing: no file of sudoers is left in place, and sudo is as before" \
    "$STATUS:$(ls -A "$S/etc/sudoers.d")" "1:"
done
clean_ubuntu p4 192.0.2.54
printf '# written by tejente-fleet prepare\nadmin ALL=(ALL) NOPASSWD: ALL\n' >"$S/etc/sudoers.d/tejente-fleet"
touch "$S/state/su_fails"
prepared ops@192.0.2.54 $'y\ny'
check "  and one that was there comes back" "$STATUS:$(sudoers_of "$S")" "1:$(printf '# written by tejente-fleet prepare\nadmin ALL=(ALL) NOPASSWD: ALL')"
clean_ubuntu p5 192.0.2.55
echo '%wheel ALL=(ALL) ALL' >"$S/etc/sudoers.d/tejente-fleet"
prepared ops@192.0.2.55 $'y\ny'
check "a file of that name that tejente-fleet did not write is left" "$STATUS:$(sudoers_of "$S")" "1:%wheel ALL=(ALL) ALL"
clean_ubuntu p6 192.0.2.56
mkdir "$S/.ssh" && echo precious >"$S/elsewhere" && ln -s "$S/elsewhere" "$S/.ssh/authorized_keys"
prepared ops@192.0.2.56 $'y\ny'
check "FL8 a symbolic link is never written through" "$STATUS:$(cat "$S/elsewhere")" 1:precious
for bad in 'ALL@192.0.2.56' 'Ops@192.0.2.56' 'a b@192.0.2.56' '-x@192.0.2.56' '%sudo@192.0.2.56' '@192.0.2.56' 'ops@-oProxyCommand=x'; do
  asked="$(grep -c '^ssh' "$ARGV")"
  prepared "$bad" $'y\ny'
  check "FL8 $bad is refused before anything" "$STATUS:$(grep -c '^ssh' "$ARGV")" "1:$asked"
done
clean_ubuntu p7 192.0.2.57
touch "$S/state/banner"
prepared ops@192.0.2.57 $'y\ny'
check "no control character of the server reaches the terminal" \
  "$STATUS:$(($(printf '%s' "$OUT" | LC_ALL=C tr -cd '\000-\010\013-\014\016-\037\177' | wc -c)))" 0:0
lib c "$F" 'printf "Password: \033[2J\007" | relay'
check "  and a question with no end of line passes" "$OUT" 'Password: ?[2J?'

echo "== prepare, the disk"
clean_ubuntu d1 192.0.2.60
D="$S"
echo 5000000 >"$D/state/dfree"
echo 20000000 >"$D/state/vgfree"
prepared ops@192.0.2.60 $'y\ny\nn'
check "FL9 the disk is not grown without a yes" "$STATUS:$(grep -c lvextend "$D/state/lvm")" 1:0
contains "  saying how much there is" "$OUT" "19.1 GB"
prepared ops@192.0.2.60 $'y\ny'
check "  and grown after it" "$STATUS:$(grep '^lvextend' "$D/state/lvm")" \
  "0:lvextend -r -l +100%FREE /dev/mapper/ubuntu--vg-ubuntu--lv"
for without in no_lvm fstype dmount vgfree; do
  clean_ubuntu "d$without" 192.0.2.61
  echo 5000000 >"$S/state/dfree"
  echo 20000000 >"$S/state/vgfree"
  case "$without" in
    no_lvm) touch "$S/state/no_lvm" ;;
    fstype) echo btrfs >"$S/state/fstype" ;;
    dmount) echo /var >"$S/state/dmount" ;;
    vgfree) echo 0 >"$S/state/vgfree" ;;
  esac
  prepared ops@192.0.2.61 $'y\ny\ny'
  check "FL9 $without: nothing is grown, only said" "$STATUS:$(cat "$S/state/lvm" 2>/dev/null | grep -c lvextend || true)" 1:0
  lacks "  and not asked" "$OUT" "Grow it?"
done
clean_ubuntu r1 192.0.2.62
printf 'ID=fedora\n' >"$S/etc/os-release"
echo 'MemTotal: 1000000 kB' >"$S/proc/meminfo"
echo ' 0: 00000000:0050 00000000:0000 0A' >>"$S/proc/net/tcp"
prepared ops@192.0.2.62 $'y\ny'
check "what install.sh would refuse is said" "$STATUS" 1
contains "  the system" "$OUT" "not Debian nor Ubuntu"
contains "  the memory" "$OUT" "not enough memory"
contains "  the ports" "$OUT" "80/tcp"

echo "== prepare, a cloned server"
# shop is an instance on 192.0.2.50: a clone of its machine, before anything was installed, has its host key
clean_ubuntu clone 192.0.2.70
C="$S"
cp "$ONE/state/hostkey" "$ONE/state/hostkey.pub" "$C/state/"
cp "$C/state/hostkey" "$C/etc/ssh/ssh_host_ed25519_key"
cp "$C/state/hostkey.pub" "$C/etc/ssh/ssh_host_ed25519_key.pub"
cloned="$(cat "$C/state/hostkey.pub")"
before="$(snapshot "$F")"
prepared ops@192.0.2.70 $'y\ny\nn'
check "FL10 a server with the host key of another instance is told" "$STATUS" 0
contains "  saying which" "$OUT" "keeps for shop, at 192.0.2.50"
check "  and keeps its keys without a yes" "$(cat "$C/state/hostkey.pub")" "$cloned"
prepared ops@192.0.2.70 $'y\ny'
check "  with a yes it gets new ones" "$STATUS:$([ "$(cat "$C/state/hostkey.pub")" != "$cloned" ] && echo new)" 0:new
contains "  which are shown" "$OUT" "$(ssh-keygen -l -f "$C/state/hostkey.pub" | awk '{ print $2 }')"
check "  by a reload of sshd" "$(grep -c '^systemctl reload ssh$' "$C/state/calls")" 1
check "  and neither the folder nor the other server change" \
  "$(snapshot "$F"):$(cat "$ONE/state/hostkey.pub")" "$before:$cloned"
prepared ops@192.0.2.50 y
lacks "the server of an instance is not a copy of itself" "$OUT" "copy (clone)"

echo "== prepare, a clone that carries an installed Tejente"
# the machine of shop, cloned after Tejente was installed on it
clone_installed() { # <name> <address> [new keys]
  clean_ubuntu "$1" "$2"
  if [ -z "${3:-}" ]; then
    cp "$ONE/state/hostkey" "$ONE/state/hostkey.pub" "$S/state/"
    cp "$S/state/hostkey" "$S/etc/ssh/ssh_host_ed25519_key"
    cp "$S/state/hostkey.pub" "$S/etc/ssh/ssh_host_ed25519_key.pub"
  fi
  mkdir -p "$S/opt" "$S/etc"
  cp "$ONE/opt/.env" "$S/opt/.env"
  cp "$ONE/etc/tejente-fleet-instance" "$S/etc/tejente-fleet-instance"
}
REMOVE="sudo docker compose -p tejente-prod down --volumes"
not_ready() { # <what>
  check "$1: it is not ready, and it fails" "$STATUS" 1
  lacks "  and does not say so" "$OUT" "is ready"
  contains "  but that it holds the other one" "$OUT" "holds the Tejente and the data of shop"
  contains "  and would run it twice" "$OUT" "the same instance twice"
  contains "  how to remove it" "$OUT" "$REMOVE"
  contains "  or to use it where it is" "$OUT" "192.0.2.50"
  lacks "  and offers to do neither" "$OUT" "Make new host keys"
}
clone_installed i1 192.0.2.71
I="$S"
kept="$(cat "$I/opt/.env" "$I/etc/tejente-fleet-instance" "$I/state/hostkey.pub")"
before="$(snapshot "$F")"
prepared ops@192.0.2.71 $'y\ny\ny\ny'
not_ready "FL10 a clone with Tejente installed"
check "  nothing of it, nor of the folder, changes" \
  "$(cat "$I/opt/.env" "$I/etc/tejente-fleet-instance" "$I/state/hostkey.pub"):$(snapshot "$F")" "$kept:$before"
clone_installed i2 192.0.2.72 new
prepared ops@192.0.2.72 $'y\ny\ny\ny'
not_ready "FL10 one whose host keys are already other"
clone_installed i3 192.0.2.73
echo 192.0.2.73 >"$S/state/dns4_other.example.org"
do_create other "$(printf '%s\n' 192.0.2.73 ops '' "$EMAIL" "$OR_KEY" '' hetzner backblaze y y y y yes)"
not_ready "FL10 create of a new instance on it"
check "  and records nothing" "$([ -e "$F/instances/other" ] || echo none)" none

echo "== prepare, the key it already knows"
ssh-keygen -q -t ed25519 -N '' -f "$WORK/known_key"
clean_ubuntu k1 192.0.2.74
EXTRA+=(TEJENTE_FLEET_SSH_IDENTITY="$WORK/known_key")
prepared ops@192.0.2.74 $'y\ny'
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_LIST_SECONDS=8)
prepared ops@192.0.2.74 $'y\ny'
check "FL7 run again without naming it, the key of that server is used and no other added" \
  "$STATUS:$(keys_of "$S"):$(passwords "$S")" "0:1:ssh ops,sudo ops"

echo "== prepare, an agent full of keys, and a slow reload"
clean_ubuntu a1 192.0.2.75
touch "$S/state/too_many"
prepared ops@192.0.2.75 $'y\ny'
check "FL7 with an agent of many keys the password is still asked" "$STATUS:$(passwords "$S")" "0:ssh ops,sudo ops"
[ "$STATUS" = 0 ] || echo "$OUT"
clean_ubuntu a2 192.0.2.76
cp "$ONE/state/hostkey" "$ONE/state/hostkey.pub" "$S/state/"
cp "$S/state/hostkey" "$S/etc/ssh/ssh_host_ed25519_key"
cp "$S/state/hostkey.pub" "$S/etc/ssh/ssh_host_ed25519_key.pub"
touch "$S/state/slow_reload"
prepared ops@192.0.2.76 $'y\ny\ny'
check "FL10 an sshd that takes a moment after its reload is asked again" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"

echo "== prepare, a named key with a passphrase"
ssh-keygen -q -t ed25519 -N 'a passphrase of the test' -f "$WORK/locked_key"
clean_ubuntu l1 192.0.2.77
sent="$(grep -c '^ssh ' "$ARGV" || true)"
EXTRA+=(TEJENTE_FLEET_SSH_IDENTITY="$WORK/locked_key")
prepared ops@192.0.2.77 $'y\ny'
check "FL7 with no agent it stops before it sends anything" \
  "$STATUS:$(keys_of "$S"):$(grep -c '^ssh ' "$ARGV" || true)" "1:0:$sent"
contains "  saying what to do" "$OUT" "ssh-add"
contains "  and why" "$OUT" "passphrase"
AGENT="$WORK/agent_bin"
mkdir -p "$AGENT"
printf '#!/bin/sh\necho "256 %s held (ED25519)"\n' "$(ssh-keygen -l -f "$WORK/locked_key.pub" | awk '{ print $2 }')" \
  >"$AGENT/ssh-add"
chmod +x "$AGENT/ssh-add"
WITH_PATH="$AGENT:$SSH_BIN"
prepared ops@192.0.2.77 $'y\ny'
check "  one that an agent holds is taken" "$STATUS:$(keys_of "$S")" 0:1
[ "$STATUS" = 0 ] || echo "$OUT"
WITH_PATH="$SSH_BIN"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_LIST_SECONDS=8)

echo "== prepare --undo"
before="$(cat "$ONE/.ssh/authorized_keys" "$ONE/etc/sudoers.d/tejente-fleet")"
run c "$F" $'y\n.' prepare --undo ops@192.0.2.50
check "FL11 with an instance on the server it refuses" \
  "$STATUS:$(cat "$ONE/.ssh/authorized_keys" "$ONE/etc/sudoers.d/tejente-fleet")" "1:$before"
contains "  saying which and what would stop" "$OUT" "shop. Without the key"
echo "$ONE" >"$HOSTS/other-name.example_22"
run c "$F" $'y\n.' prepare --undo ops@other-name.example
check "  also when it is reached by another name" "$STATUS:$(cat "$ONE/.ssh/authorized_keys" "$ONE/etc/sudoers.d/tejente-fleet")" "1:$before"
run c "$F" $'y\n.' forget shop
echo 'ssh-rsa AAAAB3 other' >>"$ONE/.ssh/authorized_keys"
run c "$F" $'y\n.' prepare --undo ops@192.0.2.50
check "FL11 without it, it takes its key and its line" \
  "$STATUS:$(cat "$ONE/.ssh/authorized_keys"):$([ -e "$ONE/etc/sudoers.d/tejente-fleet" ] || echo none)" "0:ssh-rsa AAAAB3 other:none"
check "  forgets which key it was, and keeps the key" \
  "$([ -e "$WORK/c/home/.config/tejente-fleet/ssh/servers/ops@192.0.2.50_22" ] || echo forgotten):$([ -f "$(my_key)" ] && echo key)" forgotten:key

echo "== prepare, the server an archived instance used"
# shop is forgotten: its server is emptied and got ready again, at the same address
rm -f "$ONE/opt/.env" "$ONE/opt/docker-compose.yml" "$ONE/usr/tejente" "$ONE/etc/tejente-fleet-instance"
echo "$ONE" >"$HOSTS/192.0.2.50_22"
prepared ops@192.0.2.50 $'y\ny\ny'
check "FL10 it is not told as a copy" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
lacks "  nor offered new host keys" "$OUT" "Make new host keys"
contains "  but said to be the server that one used" "$OUT" "the archived instance shop used"

check "FL7 the private key is in no argument, output nor file of the folder" \
  "$(grep -rlF "$(sed -n 2p "$(my_key)")" "$ARGV" "$ALL_OUTPUT" "$F" 2>/dev/null)" ""
check "  nor the key of OpenRouter in an argument" "$(grep -cF "$OR_KEY" "$ARGV" || true)" 0

echo "== create offers prepare"
clean_ubuntu o1 192.0.2.80
echo 192.0.2.80 >"$S/state/dns4_offered.example.org"
do_create offered "$(printf '%s\n' 192.0.2.80 ops '' "$EMAIL" "$OR_KEY" '' hetzner backblaze y y y y yes)"
check "a server that does not take the key: create offers to prepare it, and goes on" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  having said why" "$OUT" "does not enter it"
new_server o2 192.0.2.81
do_create refused "$(printf '%s\n' 192.0.2.81 ops '' "$EMAIL" "$OR_KEY" '' hetzner backblaze y y n)"
check "without sudo it offers it too, and with a no it stops" "$STATUS" 1
contains "  saying how" "$OUT" "tejente-fleet prepare ops@192.0.2.81"
fi

if [ "$PART" = open ]; then
# an instance on a server that was never prepared: its record and its access are as the releases before made them
new_fleet_of_servers c
new_server w1 192.0.2.90
W="$S"
touch "$W/state/sudo" "$W/state/systemd"
do_create shop "$(printf '%s\n' 192.0.2.90 root localhost "$EMAIL" "$OR_KEY" '' hetzner backblaze y y yes)"
check "create ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  and remembers no key: prepare was not used" "$([ -e "$WORK/c/home/.config/tejente-fleet/ssh" ] || echo none)" none

echo "== open"
DESK="$WORK/desk"
mkdir -p "$DESK"
printf '#!/bin/sh\necho "$1" >>"%s"\n' "$WORK/browser" >"$DESK/xdg-open"
chmod +x "$DESK/xdg-open"
# <name>: open, until the browser was asked for its page, and then Ctrl-C
opened() {
  rm -f "$WORK/browser"
  environment c
  OUT="$(cd "$F" && timeout 90 python3 -I "$FLEET_DIR/interrupt.py" INT "$WORK/browser" env -i "${E[@]}" \
    "${EXTRA[@]}" DISPLAY=:0 PATH="$DESK:$SSH_BIN:$BIN" "${SHELL_WORDS[@]}" "$SCRIPT" open "$1" </dev/null 2>&1)"
  STATUS="$(sed -n 's/^exit //p' <<<"$OUT" | tail -n 1)"
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
}
port_of() { sed -n 's#^http://localhost:\([0-9]*\)/log-in$#\1#p' "$WORK/browser" 2>/dev/null || true; }
listens() { curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$1/" && echo listens || echo closed; }
opened shop
PORT_USED="$(port_of)"
check "FL14 open on localhost tunnels, opens the browser and ends well at Ctrl-C" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  saying the address" "$OUT" "http://localhost:$PORT_USED/log-in"
check "  from 127.0.0.1 only, to the web of the server" "$(tail -n 1 "$W/state/tunnels")" "127.0.0.1:$PORT_USED:127.0.0.1:80 "
check "  and the tunnel is closed" "$(listens "$PORT_USED")" closed
contains "  pinned to the host key, as every connection" "$(grep '^ssh .*-L' "$ARGV" | tail -n 1)" "StrictHostKeyChecking=yes"
touch "$W/state/old_web"
opened shop
check "FL14 an older release, which takes only port 80, is told" "$STATUS:$([ -e "$WORK/browser" ] || echo no-browser)" 1:no-browser
contains "  with the command with sudo" "$OUT" "-L 127.0.0.1:80:127.0.0.1:80 root@192.0.2.90"
advised="$(grep 'sudo ssh ' <<<"$OUT")"
contains "  which keeps to the pinned host key" "$advised" "-o StrictHostKeyChecking=yes"
contains "  of the folder" "$advised" "UserKnownHostsFile=\"$F/instances/shop/known_hosts\""
contains "  under its name there" "$advised" "HostKeyAlias=tejente-fleet-shop"
rm "$W/state/old_web"
/usr/bin/python3 -I "$WORK/web.py" "$PORT_USED" "$WORK" >/dev/null 2>&1 &
TAKEN=$!
for _ in $(seq 50); do [ "$(listens "$PORT_USED")" = closed ] || break; sleep 0.1; done
opened shop
check "  a port that is taken is passed over" "$STATUS:$([ "$(port_of)" != "$PORT_USED" ] && echo other)" 0:other
kill "$TAKEN" 2>/dev/null || true
python3 -I -c 'import http.server, socket, sys
class Six(http.server.HTTPServer):
    address_family = socket.AF_INET6
Six(("::1", int(sys.argv[1])), http.server.SimpleHTTPRequestHandler).serve_forever()' "$PORT_USED" >/dev/null 2>&1 &
TAKEN=$!
for _ in $(seq 50); do curl -g -s -o /dev/null --max-time 1 "http://[::1]:$PORT_USED/" && break; sleep 0.1; done
opened shop
check "FL14 a port taken on [::1], where a browser may look first, is passed over" \
  "$STATUS:$([ "$(port_of)" != "$PORT_USED" ] && echo other)" 0:other
kill "$TAKEN" 2>/dev/null || true
jq '.domain = "shop.example.org"' "$F/instances/shop/instance.json" >"$WORK/record" && cp "$F/instances/shop/instance.json" "$WORK/record.local"
cp "$WORK/record" "$F/instances/shop/instance.json"
tunnels="$(grep -c . "$W/state/tunnels")"
opened shop
check "with a domain it opens its address, with no tunnel" \
  "$STATUS:$(cat "$WORK/browser"):$(grep -c . "$W/state/tunnels")" "0:https://shop.example.org/log-in:$tunnels"
cp "$WORK/record.local" "$F/instances/shop/instance.json"
run c "$F" '.' open nothing
check "and an instance that is not there is an error" "$STATUS" 1

echo "== config openrouter"
env_now() { sum "$W/opt/.env"; }
config() { run c "$F" "$1
." config shop openrouter; }
kept_env="$(env_now)"
for bad in 'sudo tejente restart' 'sk-ant-api03-0123456789' 'sk-or-v1-refused'; do
  config "$(printf 'y\n%s' "$bad")"
  check "FL12 '$bad' is not saved, and the instance keeps the one it had" "$STATUS:$(env_now)" "1:$kept_env"
  lacks "  nor repeated" "$OUT" "$bad"
done
touch "$WORK/openrouter_down"
config "$(printf 'y\nsk-or-v1-unchecked\nn')"
check "with no answer of OpenRouter it asks, and a no keeps the old one" "$STATUS:$(env_now)" "1:$kept_env"
contains "  saying so" "$OUT" "did not answer"
config "$(printf 'y\nsk-or-v1-unchecked\ny')"
check "  and a yes saves it" "$STATUS:$(grep -c "OPENROUTER_API_KEY='sk-or-v1-unchecked'" "$W/opt/.env")" 0:1
rm "$WORK/openrouter_down"
: >"$W/state/calls"
config "$(printf 'y\nsk-or-v1-new-key')"
check "FL12 a key that works is saved" "$STATUS:$(grep -c "OPENROUTER_API_KEY='sk-or-v1-new-key'" "$W/opt/.env")" 0:1
check "  by the input of tejente config set, and then a restart" "$(paste -sd'|' - <"$W/state/calls")" \
  "tejente config set OPENROUTER_API_KEY --stdin|tejente restart"
contains "  saying the web stops" "$OUT" "stops for some seconds"
contains "  and that it is healthy" "$OUT" "healthy"
check "  asked to OpenRouter at its address" "$(tail -n 1 "$WORK/openrouter_asked")" "https://openrouter.ai/api/v1/key"
check "  with no lock left" "$([ -e "$F/instances/shop/lock.json" ] || echo free)" free
touch "$W/state/fail_restart"
config "$(printf 'y\nsk-or-v1-sick')"
check "  one that does not get healthy is said" "$STATUS" 1
contains "  as such" "$OUT" "did not get healthy"
rm "$W/state/fail_restart"
check "  no key in an argument, output or folder" \
  "$(grep -rlF -e sk-or-v1-new-key -e sk-or-v1-unchecked "$ARGV" "$ALL_OUTPUT" "$F" 2>/dev/null)" ""

config "$(printf 'y\nsk-or-v1-forbidden\nn')"
contains "FL12 a 403 is no refusal: it asks whether to go on" "$OUT" "Go on with it unchecked?"
config "$(printf 'y\nsk-or-v1-forbidden\ny')"
check "  and a yes saves it" "$STATUS:$(grep -c "OPENROUTER_API_KEY='sk-or-v1-forbidden'" "$W/opt/.env")" 0:1

echo "== the record of the release before, with every command"
run c "$F" '.' list
check "list" "$STATUS" 0
contains "  healthy" "$OUT" "healthy"
run c "$F" '.' ssh shop
check "ssh, with the keys of the user as before" "$STATUS:$(grep '^ssh ' "$ARGV" | tail -n 1 | grep -c -- ' -i ')" 0:0
run c "$F" '.' create shop
contains "create, which has nothing to do" "$OUT" "nothing to do"
run c "$F" '.' unlock shop
check "unlock" "$STATUS" 0
# backup, verify and destroy of such a record are those of the parts of the backups and of destroy, which never prepare

echo "== a key that does not work, in create"
new_server w2 192.0.2.91
touch "$S/state/sudo" "$S/state/systemd"
for bad in 'sudo tejente restart' 'sk-or-v1-refused'; do
  do_create other "$(printf '%s\n' 192.0.2.91 root localhost "$EMAIL" "$bad" hetzner backblaze y y)"
  check "FL12 create does not take '$bad'" "$STATUS:$([ -e "$S/opt/.env" ] || echo none)" 1:none
done
fi

case "$PART" in (cloud | destroy | billing | removal | backup | restore | rebuild | droplet | store | mail) with_cloud=yes ;; (*) with_cloud="" ;; esac
if [ -n "$with_cloud" ]; then
# shellcheck source-path=SCRIPTDIR source=cloud_stubs.sh
. "$FLEET_DIR/cloud_stubs.sh"
SECRETS+=("$SERVER_TOKEN" "$DNS_TOKEN")
new_cloud first
USE_SCRIPT="$CLOUD_CMD/tejente-fleet" CACHE="$CLOUD_CACHE" WITH_PATH="$CLOUD_BIN/path:$SSH_BIN"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_DIGITALOCEAN_API="$CLOUD_API" TEJENTE_FLEET_SSH_WAIT_SECONDS=0)
FRESH=("${EXTRA[@]}")
# cloud_run <computer> <input> <arguments>
cloud_run() {
  local who="$1" input="$2"
  shift 2
  run "$who" "$WORK/$who/fleet" "$input
." "$@"
}
# stand_in_off <file of a stand-in>...: none of them is in the way any more
stand_in_off() {
  local file
  for file in "$@"; do mv "${file:?}" "${CLOUD:?}/gone/"; done
}
fi

if [ "$PART" = cloud ]; then
echo "== an account of DigitalOcean"
new_cloud account
new_fleet_of_droplets g
check "it records its DNS apart, and no size nor addresses of its own" \
  "$(jq -r '[.dns_apart, .size, (.ssh_from | length), .droplet_backups] | join(":")' "$F/accounts/cloud.json")" "yes::0:yes"
check "  the token of the DNS is kept with the secrets" \
  "$(cat "$WORK"/g/home/.config/tejente-fleet/secrets/*.cloud.dns-token)" "$DNS_TOKEN"
run g "$F" "$(printf '%s\n' cloud '' '' '' n n s-4vcpu-8gb '203.0.113.7/32 2001:db8::/48' n same; echo .)" init
check "run again, its size, addresses of SSH, backups and DNS change" \
  "$STATUS:$(jq -r '[.size, (.ssh_from | join(" ")), .droplet_backups, .dns_apart] | join("|")' "$F/accounts/cloud.json")" \
  "0:s-4vcpu-8gb|203.0.113.7/32 2001:db8::/48|no|"
run g "$F" "$(printf '%s\n' cloud '' '' '' n n '' '' '' ''; echo .)" init
check "  and empty answers keep them" "$(jq -r '[.size, (.ssh_from | length), .droplet_backups] | join(":")' "$F/accounts/cloud.json")" \
  "s-4vcpu-8gb:2:no"
run g "$F" "$(printf '%s\n' cloud '' '' '' n n '' any y ''; echo .)" init
check "  any opens SSH again" "$(jq -r '.ssh_from | length' "$F/accounts/cloud.json")" 0
before="$(snapshot "$F")"
for bad in 203.0.113.7 300.0.0.1/32 203.0.113.7/33 2001:db8::/129 'fe80::g/64' '10.0.0.0/8;x' 1.2.3/24; do
  run g "$F" "$(printf '%s\n' cloud '' '' '' n n '' "$bad" '' ''; echo .)" init
  check "the address of SSH '$bad' is refused" "$STATUS:$([ "$(snapshot "$F")" = "$before" ] && echo same)" 1:same
done

echo "== create a droplet"
new_cloud shop
new_fleet_of_droplets h
new_droplet_server d1 shop.example.org
ONE="$S"
cloud_run h "$(droplet_answers '')" create shop
check "create ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  showing what will be created" "$OUT" "create digitalocean_droplet.server"
contains "  the price of the API" "$OUT" "24.00 USD a month"
contains "  what the weekly backups add" "$OUT" "4.80 USD a month"
contains "  and the total" "$OUT" "28.80 USD a month"
check "  recorded and pushed" \
  "$(for f in step address domain size ssh_user version; do git -C "$FB" cat-file blob main:instances/shop/instance.json | jq -r .$f; done | paste -sd:)" \
  "done:$IP:shop.example.org:s-2vcpu-4gb:root:v9.9.9"
check "  with both states, encrypted" "$(states shop)" "server dns"
check "  one droplet, one reserved IP, one firewall and one record" \
  "$(droplets):$(many ips):$(many firewalls):$(many records)" 1:1:1:1
check "  the record leads to the reserved address" "$(jq -r '"\(.name).\(.domain) \(.value)"' "$CLOUD"/records/*)" \
  "shop.example.org $IP"
check "  the SSH key is registered once" "$(wc -l <"$CLOUD/keys" | tr -d ' ')" 1
contains "  and its fingerprint given to the droplet" "$(jq -c .ssh_keys "$CLOUD/vars_server.json")" \
  "$(jq -r .fingerprint "$CLOUD/keys")"
check "  each token only reaches its own OpenTofu" \
  "$(grep -v -e ' init none$' -e ' show none$' -e ' output none$' -e '^server [a-z]* server$' -e '^dns [a-z]* dns$' "$CLOUD/tofu_runs" | paste -sd,)" ""
check "  and its own calls of the API" \
  "$(grep -c -e '/v2/domains.* server$' -e '/v2/droplets.* dns$' -e '/v2/sizes.* dns$' -e '/v2/account.* dns$' "$CLOUD/requests" || true)" 0
check "  nothing went to another address" "$([ -e "$CLOUD/leaked" ] && cat "$CLOUD/leaked" || echo none)" none
check "  the state is opened with a passphrase that is not the fleet key" \
  "$([ -s "$CLOUD/passphrase" ] && ! grep -qF -- "$(cat "$CLOUD/passphrase")" "$WORK"/h/home/.config/tejente-fleet/secrets/*.fleet-key && echo derived)" derived
contains "  waiting for cloud-init on the new server" "$(cat "$ONE/state/calls")" "cloud-init status --wait"
check "  installed once, with its backups made" \
  "$(wc -l <"$ONE/state/installs" | tr -d ' '):$([ -s "$ONE/state/backup.age" ] && echo made)" 1:made
contains "  the host key was shown and confirmed" "$OUT" "$(ssh-keygen -l -f "$ONE/state/hostkey.pub" | awk '{ print $2 }')"
runs="$(wc -l <"$CLOUD/tofu_runs")"
cloud_run h '' create shop
check "created: nothing to do, and OpenTofu is not run" "$STATUS:$(wc -l <"$CLOUD/tofu_runs")" "0:$runs"
cloud_run h '' list
contains "list shows it" "$(grep '^shop ' <<<"$OUT")" "healthy"

echo "== nothing is created without a price and a yes"
new_cloud price
new_fleet_of_droplets i
new_droplet_server d2 shop.example.org
for stand_in in no_sizes no_price; do
  touch "$CLOUD/$stand_in"
  cloud_run i "$(droplet_answers '')" create shop
  check "$stand_in: it stops" "$STATUS:$([ -e "$F/instances/shop" ] || echo none):$(droplets):$(wc -l <"$CLOUD/applies" | tr -d ' ')" 1:none:0:0
  contains "  saying that the price cannot be read" "$OUT" "price"
  stand_in_off "$CLOUD/$stand_in"
done
cloud_run i "$(printf '%s\n' '' "$EMAIL" "$OR_KEY" '' backblaze n)" create shop
check "a no creates nothing" "$STATUS:$([ -e "$F/instances/shop" ] || echo none):$(droplets):$(wc -l <"$CLOUD/keys" | tr -d ' ')" 0:none:0:0
check "  and pushes no record" "$(git -C "$FB" ls-tree -r --name-only main | grep -c instances || true)" 0
run i "$F" "$(printf '%s\n' cloud '' '' '' n n s-1vcpu-1gb '' '' ''; echo .)" init
cloud_run i "$(droplet_answers '')" create shop
check "a size with less than 2 GB" "$STATUS:$(droplets)" 1:0
contains "  is refused" "$OUT" "2 GB"
EXTRA=("${FRESH[@]}" TEJENTE_FLEET_DIGITALOCEAN_API=https://api.example.org)
cloud_run i "$(droplet_answers '')" create shop
check "another address of the API is refused" "$STATUS:$(droplets)" 1:0
contains "  as only for the tests" "$OUT" "TEJENTE_FLEET_DIGITALOCEAN_API"
EXTRA=("${FRESH[@]}")

echo "== the token of the DNS wrong"
new_cloud dns
new_fleet_of_droplets j
new_droplet_server d3 shop.example.org
touch "$CLOUD/refuse_dns"
cloud_run j "$(droplet_answers '')" create shop
check "it stops after the server" "$STATUS:$(field_of shop step):$(droplets)" 1:server:1
contains "  warning before creating" "$OUT" "warning"
contains "  saying that the server costs money and how to remove it" "$OUT" "destroy shop"
check "  the server is recorded and its state pushed" "$(states shop)" server
stand_in_off "$CLOUD/refuse_dns"
cloud_run j "$(printf '%s\n' "$OR_KEY" '' backblaze y yes)" create shop
check "run again, it goes on without making another" \
  "$(field_of shop step):$(droplets):$(count "$CLOUD/applies" '^server$'):$(count "$CLOUD/applies" '^dns$')" done:1:1:1
[ "$(field_of shop step)" = "done" ] || echo "$OUT"

echo "== a domain that is not in the account of the DNS"
new_cloud own_domain
new_fleet_of_droplets k
new_droplet_server d4 shop.example.net
cloud_run k "$(droplet_answers shop.example.net)" create shop
check "create ends with no record" "$STATUS:$(many records):$(states shop)" 0:0:server
contains "  saying that it is not created" "$OUT" "create the record"

echo "== cut after the droplet and before the state"
new_cloud cut
new_fleet_of_droplets l
new_droplet_server d5 shop.example.org
touch "$CLOUD/cut_after_droplet"
cloud_run l "$(droplet_answers '')" create shop
check "it stops, with the droplet made" "$STATUS:$(droplets):$(field_of shop step)" 1:1:server
stand_in_off "$CLOUD/cut_after_droplet"
cloud_run l "$(printf '%s\n' "$OR_KEY" '' backblaze y yes)" create shop
check "run again, no second droplet" "$STATUS:$(droplets):$(wc -l <"$CLOUD/applies" | tr -d ' ')" 1:1:1
contains "  naming the one the state does not know" "$OUT" "id $(ls "$CLOUD/droplets")"
contains "  saying that it costs money and how to remove it" "$OUT" "costs money"

echo "== a droplet of that name made by hand"
new_cloud hand
new_fleet_of_droplets m
new_droplet_server d6 shop.example.org
echo '{"id":"77","name":"shop","tags":[]}' >"$CLOUD/droplets/77"
cloud_run m "$(droplet_answers '')" create shop
check "nothing is created" "$STATUS:$(droplets):$([ -e "$F/instances/shop" ] || echo none)" 1:1:none
echo '{"id":"77","name":"other","tags":["tejente-fleet","shop"]}' >"$CLOUD/droplets/77"
cloud_run m "$(droplet_answers '')" create shop
check "nor with a droplet that has its tags" "$STATUS:$(droplets)" 1:1

echo "== a plan that replaces or deletes"
new_cloud guard
new_fleet_of_droplets n
new_droplet_server d7 shop.example.org
touch "$CLOUD/fail_after_droplet"
cloud_run n "$(droplet_answers '')" create shop
check "a failure after the droplet keeps its state" "$STATUS:$(states shop):$(droplets)" 1:server:1
contains "  saying that it costs money" "$OUT" "costs money"
contains "  and how to remove it" "$OUT" "destroy shop"
stand_in_off "$CLOUD/fail_after_droplet"
for actions in '["delete","create"]' '["create","delete"]' '["delete"]' '["forget"]'; do
  jq -cn --argjson a "$actions" '{format_version: "1.2", errored: false, resource_changes: [
    {address: "digitalocean_droplet.server", mode: "managed", type: "digitalocean_droplet", change: {actions: $a}}]}' \
    >"$CLOUD/force_plan_server"
  cloud_run n "$(printf '%s\n' "$OR_KEY" '' backblaze y yes)" create shop
  check "$actions of the droplet is refused" "$STATUS:$(wc -l <"$CLOUD/applies" | tr -d ' '):$(droplets)" 1:1:1
  contains "  saying so" "$OUT" "refused"
done

# guard <mode> <module> <plan>: what plan_problem says of it, for the instance shop
guard() {
  printf '%s' "$3" >"$WORK/plan.json"
  lib a "$EMPTY" "PLAN=\"\$(cat '$WORK/plan.json')\"; plan_problem $1 $2 shop example.org shop $IP"
}
change() { # <address> <actions> [before] [after]
  jq -cn --arg address "$1" --argjson actions "$2" --argjson before "${3:-null}" --argjson after "${4:-null}" \
    '{address: $address, mode: "managed", type: ($address | split(".")[0]),
      change: {actions: $actions, before: $before, after: $after}}'
}
plan_of() { jq -cs '{format_version: "1.2", errored: false, resource_changes: .}'; }
DROPLET='{"id":"5","name":"shop","tags":["tejente-fleet","shop"]}'
for command in delete forget; do
  guard create server "$(change digitalocean_reserved_ip.server "[\"$command\"]" | plan_of)"
  check "$command of the reserved IP is refused outside destroy" "$([ -n "$OUT" ] && echo refused)" refused
done
guard create server "$(change digitalocean_droplet.server '["no-op"]' "$DROPLET" | plan_of)"
check "a plan that changes nothing passes" "$STATUS:$OUT" "0:"
for bad in "$(change digitalocean_droplet.other '["create"]' | plan_of)" \
  "$(change digitalocean_volume.server '["create"]' | plan_of)" \
  "$(change digitalocean_droplet.server '["create"]' null '{"name":"else"}' | plan_of)" \
  "$(change digitalocean_droplet.server '["no-op"]' | plan_of | jq -c '.resource_changes[0].deposed = "x"')" \
  "$(change digitalocean_droplet.server '["no-op"]' | plan_of | jq -c '.resource_changes[0].mode = "data"')" \
  "$(change digitalocean_droplet.server '["no-op"]' | plan_of | jq -c '.resource_changes[0].previous_address = "a.b"')" \
  '{"format_version":"2.0","errored":false,"resource_changes":[]}' '{"format_version":"1.2","errored":true,"resource_changes":[]}' \
  '{"format_version":"1.2","errored":false,"resource_changes":{}}' \
  '{"format_version":"1.2","errored":false,"planned_values":{"root_module":{"resources":[{}]}}}' \
  '{"format_version":"1.2","errored":false,"deferred_changes":[{}],"resource_changes":[]}' 'not json' ''; do
  guard create server "$bad"
  check "a plan it does not understand is refused: ${bad:0:60}" "$([ -n "$OUT" ] && echo refused)" refused
done
guard destroy server "$({ change digitalocean_droplet.server '["delete"]' "$DROPLET"
  change digitalocean_reserved_ip.server '["delete"]' "{\"ip_address\":\"$IP\",\"droplet_id\":5}"
  change digitalocean_firewall.server '["delete"]' '{"name":"tejente-shop"}'; } | plan_of)"
check "destroy of the resources of the instance passes" "$STATUS:$OUT" "0:"
for bad in "$(change digitalocean_droplet.server '["delete"]' '{"id":"5","name":"else","tags":["tejente-fleet","else"]}')" \
  "$(change digitalocean_reserved_ip.server '["delete"]' "{\"ip_address\":\"198.51.100.1\",\"droplet_id\":0}")" \
  "$(change digitalocean_reserved_ip.server '["delete"]' "{\"ip_address\":\"$IP\",\"droplet_id\":999}")" \
  "$(change digitalocean_firewall.server '["delete"]' '{"name":"mine"}')" \
  "$(change digitalocean_droplet.server '["create"]')"; do
  guard destroy server "$(plan_of <<<"$bad")"
  check "destroy of something else is refused: $(jq -c .change <<<"$bad" | cut -c1-70)" "$([ -n "$OUT" ] && echo refused)" refused
done
guard destroy dns "$(change digitalocean_record.instance '["delete"]' '{"domain":"example.org","name":"www"}' | plan_of)"
check "destroy of another record is refused" "$([ -n "$OUT" ] && echo refused)" refused

echo "== the state cannot be pushed"
new_cloud push
new_fleet_of_droplets o
new_droplet_server d8 shop.example.org
printf '#!/bin/sh\nwhile read -r old new ref; do\n  git ls-tree -r --name-only "$new" | grep -q tfstate && exit 1\ndone\nexit 0\n' \
  >"$FB/hooks/pre-receive"
chmod +x "$FB/hooks/pre-receive"
cloud_run o "$(droplet_answers '')" create shop
check "it stops" "$STATUS:$(droplets)" 1:1
check "  and the state is kept in the folder" \
  "$([ -s "$F/instances/shop/server.tfstate" ] && git -C "$F" cat-file -e HEAD:instances/shop/server.tfstate && echo kept)" kept
stand_in_off "$FB/hooks/pre-receive"
cloud_run o y unlock shop
cloud_run o "$(printf '%s\n' "$OR_KEY" '' backblaze y yes)" create shop
check "  unlock sends it, and create goes on with the same droplet" \
  "$(field_of shop step):$(droplets):$(states shop)" "done:1:server dns"
[ "$(field_of shop step)" = "done" ] || echo "$OUT"
fi

if [ "$PART" = destroy ]; then
echo "== destroy a droplet"
new_cloud destroy
new_fleet_of_droplets p
new_droplet_server d9 shop.example.org
ONE="$S"
cloud_run p "$(droplet_answers '')" create shop
check "create ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
# nothing_removed <what>
nothing_removed() {
  check "$1: nothing is removed" \
    "$STATUS:$(droplets):$(many records):$([ -f "$F/instances/shop/instance.json" ] && echo kept):$(wc -l <"$CLOUD/applies" | tr -d ' ')" \
    "1:1:1:kept:2"
}
touch "$ONE/state/fail_backup"
cloud_run p "$(printf '%s\n' y shop)" destroy shop
nothing_removed "a backup that fails"
contains "  saying how to go on without one" "$OUT" "--without-backup"
stand_in_off "$ONE/state/fail_backup"
for broken in store_short store_missing store_down; do
  touch "$CLOUD/$broken"
  cloud_run p "$(printf '%s\n' y shop)" destroy shop
  nothing_removed "$broken"
  stand_in_off "$CLOUD/$broken"
done
touch "$CLOUD/not_found"
cloud_run p "$(printf '%s\n' y shop)" destroy shop
nothing_removed "a file that rclone does not find"
contains "  is said as what it is" "$OUT" "does not have the last backup"
lacks "  not as a credential that is missing" "$OUT" "is not on
this computer"
stand_in_off "$CLOUD/not_found"
cloud_run p "$(printf '%s\n' y shops)" destroy shop
nothing_removed "another name typed"
contains "  after showing what would be removed" "$OUT" "delete digitalocean_droplet.server"
cloud_run p "$(printf '%s\n' n shop)" destroy shop
nothing_removed "a server that is not confirmed"
cloud_run p "$(printf '%s\n' yes shop)" destroy shop --without-backup
nothing_removed "--without-backup not confirmed"
cloud_run p '' destroy shop --force
check "an unknown option is refused" "$STATUS" 1
: >"$CLOUD/store_requests"
# from another computer, with the fleet key alone
computer q
git clone -q "$FB" "$WORK/q/fleet"
EXTRA=("${FRESH[@]}" TEJENTE_FLEET_KEY="$(cat "$WORK"/p/home/.config/tejente-fleet/secrets/*.fleet-key)"
  TEJENTE_FLEET_CLOUD_TOKEN="$SERVER_TOKEN" TEJENTE_FLEET_CLOUD_TOKEN_DNS="$DNS_TOKEN"
  TEJENTE_FLEET_CLOUD_DEST1_READ_KEY_ID="$READ_ID" TEJENTE_FLEET_CLOUD_DEST1_READ_SECRET="$READ_SECRET")
cloud_run q "$(printf '%s\n' y shop)" destroy shop
check "destroy ends, from a clone with the fleet key" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
EXTRA=("${FRESH[@]}")
check "  the last backup was checked in the store, with the credential that reads" \
  "$(grep -c "^lsf .*DEST:backups/copies/shop/tejente-backup-[0-9TZ]*\.tar\.age key=$READ_ID endpoint=https://s3.example.org" "$CLOUD/store_requests")" 1
check "  droplet, reserved IP, firewall and record are gone" \
  "$(droplets):$(many ips):$(many firewalls):$(many records)" 0:0:0:0
check "  the record is in archived, with the recovery key" \
  "$(git -C "$FB" ls-tree -r --name-only main | grep shop | paste -sd' ')" \
  "archived/shop/dns.tfstate archived/shop/instance.json archived/shop/known_hosts archived/shop/recovery.age archived/shop/server.tfstate"
check "  and nothing else is left of it" "$([ -e "$WORK/q/fleet/instances/shop" ] || echo none)" none
check "  the SSH key stays in the account" "$(wc -l <"$CLOUD/keys" | tr -d ' ')" 1
contains "  saying so" "$OUT" "SSH keys"
contains "  and where the backups are" "$OUT" "backups/copies/shop"
contains "  and those of DigitalOcean" "$OUT" "weekly backups"
cloud_run q "$(droplet_answers '')" create shop
check "the name is not used again" "$STATUS" 1

echo "== a server that no longer answers, and a droplet that is gone"
new_cloud gone
new_fleet_of_droplets r
new_droplet_server d10 shop.example.org
cloud_run r "$(droplet_answers '')" create shop
touch "$S/state/down"
cloud_run r "$(printf '%s\n' y shop)" destroy shop
check "a server that does not answer: nothing is removed" "$STATUS:$(droplets):$(many records)" 1:1:1
mv "$CLOUD"/droplets/* "$CLOUD/gone/"
cloud_run r "$(printf '%s\n' 'without backup' shop)" destroy shop --without-backup
check "a droplet removed by hand: it asks once more, and archives nothing" \
  "$STATUS:$([ -f "$F/instances/shop/instance.json" ] && echo kept)" 1:kept
contains "  saying what may be billing" "$OUT" "may still be"
lacks "  and not that it is destroyed" "$OUT" "shop is destroyed"
cloud_run r "$(printf '%s\n' 'without backup' shop 'archive anyway')" destroy shop --without-backup
check "with --without-backup and that confirmation it removes the rest" \
  "$STATUS:$(many ips):$(many records):$([ -f "$F/archived/shop/instance.json" ] && echo archived)" 0:0:0:archived
[ "$STATUS" = 0 ] || echo "$OUT"

echo "== a destroy cut halfway"
new_cloud half
new_fleet_of_droplets s
new_droplet_server d11 shop.example.org
cloud_run s "$(droplet_answers '')" create shop
touch "$CLOUD/fail_apply_server"
cloud_run s "$(printf '%s\n' y shop)" destroy shop
check "it stops with the server there" "$STATUS:$(droplets):$(field_of shop step)" 1:1:destroying
contains "  saying that it still costs money" "$OUT" "costs money"
cloud_run s "$(droplet_answers '')" create shop
check "  create does not go on with it" "$STATUS:$(droplets)" 1:1
stand_in_off "$CLOUD/fail_apply_server"
backups="$(count "$S/state/calls" '^tejente backup-run')"
cloud_run s "$(printf '%s\n' y shop)" destroy shop
check "  run again, it ends" "$STATUS:$(droplets):$([ -f "$F/archived/shop/instance.json" ] && echo archived)" 0:0:archived
check "  with a new backup of the server that was still there" "$(count "$S/state/calls" '^tejente backup-run')" "$((backups + 1))"
[ "$STATUS" = 0 ] || echo "$OUT"

echo "== an instance that was never installed, and forget"
new_cloud early
new_fleet_of_droplets t
new_droplet_server d12 shop.example.org
touch "$CLOUD/fail_after_droplet"
cloud_run t "$(droplet_answers '')" create shop
stand_in_off "$CLOUD/fail_after_droplet"
cloud_run t shop destroy shop
check "there is nothing to back up, and it is removed" "$STATUS:$(droplets)" 0:0
[ "$STATUS" = 0 ] || echo "$OUT"
new_droplet_server d13 blog.example.org
cloud_run t "$(droplet_answers '')" create blog
cloud_run t y forget blog
check "forget touches nothing" "$STATUS:$(droplets)" 0:1
contains "  and says that its droplet goes on costing" "$OUT" "costs money"

echo "== destroy a server of one's own"
new_cloud own
computer u
F="$WORK/u/fleet" FB="$WORK/u.git"
git init -q --bare "$FB"
git clone -q "$FB" "$F" 2>/dev/null
run u "$F" "$(printf '%s\n' own server example.org "$SSH_KEY" '' backups https://s3.example.org '' /copies/ \
  "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" ''; echo .)" init
new_server mine 192.0.2.60
MINE="$S"
touch "$S/state/systemd"
echo 192.0.2.60 >"$S/state/dns4_mine.example.org"
echo "$S" >"$CLOUD/store_of"
cloud_run u "$(printf '%s\n' 192.0.2.60 root '' "$EMAIL" "$OR_KEY" '' hetzner backblaze y y yes)" create mine
check "create ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
data="$(server_snapshot "$MINE")"
touch "$MINE/state/fail_stop"
cloud_run u "$(printf '%s\n' y mine)" destroy mine
check "Tejente does not stop: it is not archived" "$STATUS:$([ -f "$F/instances/mine/instance.json" ] && echo kept)" 1:kept
stand_in_off "$MINE/state/fail_stop"
cloud_run u "$(printf '%s\n' y mine)" destroy mine
check "  and run again it ends" "$STATUS:$([ -e "$MINE/state/stopped" ] && echo stopped)" 0:stopped
[ "$STATUS" = 0 ] || echo "$OUT"
check "  no data is removed from the server" "$(server_snapshot "$MINE")" "$data"
contains "  saying how to remove it" "$OUT" "/opt/tejente"
check "  archived, with the recovery key" "$([ -f "$F/archived/mine/recovery.age" ] && echo kept)" kept
check "  and OpenTofu was not run" "$(wc -l <"$CLOUD/tofu_runs" | tr -d ' ')" 0
fi

# ── what goes on being billed, and what could be lost (review of SPRINT-172) ───────────────────

if [ "$PART" = billing ] || [ "$PART" = removal ]; then
shim "$SSH_BIN" setsid
[ -e "$SSH_BIN/setsid" ] || shim "$SSH_BIN" perl
# instance <cloud> <computer> <server> [run create]: a fleet with a server for shop
instance() {
  new_cloud "$1"
  new_fleet_of_droplets "$2"
  new_droplet_server "$3" shop.example.org
  [ -z "${4:-}" ] || cloud_run "$2" "$(droplet_answers '')" create shop
}
billing() { # <what>: a failing exit after something may exist
  check "$1: it fails" "$([ "$STATUS" != 0 ] && echo failed)" failed
  contains "  saying that it costs money" "$OUT" "costs money"
  contains "  and how to remove it" "$OUT" "tejente-fleet destroy shop"
  check "  and never that nothing was done" "$(grep -ciE 'nothing (was )?(changed|done|created)' <<<"$OUT" || true)" 0
}
kept() { # <what>: nothing was removed nor archived
  check "$1: nothing is removed nor archived" \
    "$STATUS:$(droplets):$([ -f "$F/instances/shop/instance.json" ] && echo kept)" "1:1:kept"
  lacks "  and it does not say that it is destroyed" "$OUT" "shop is destroyed"
}
application() { # running or stopped, and how many times it was started
  printf '%s:%s' "$([ -e "$S/state/stopped" ] && echo stopped || echo running)" "$(grep -c '^tejente start' "$S/state/calls" || true)"
}
# signalled <computer> <signal> <input> <arguments>: the signal arrives while OpenTofu works, and `slow` or
# `slow_delete_*` of $CLOUD says on what
signalled() {
  local who="$1" signal="$2" input="$3"
  shift 3
  environment "$who"
  OUT="$(cd "$WORK/$who/fleet" && printf '%s\n' "$input" | timeout 120 python3 -I "$FLEET_DIR/interrupt.py" "$signal" \
    "$CLOUD/in_apply" env -i "${E[@]}" "${EXTRA[@]}" "${SHELL_WORDS[@]}" "$USE_SCRIPT" "$@" 2>&1)" || true
  STATUS="$(sed -n 's/^exit //p' <<<"$OUT" | tail -n 1)"
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
  [ -e "$CLOUD/in_apply" ] || { echo "FAIL the signal $signal was sent to nothing: $OUT"; failed=1; return 0; }
  stand_in_off "$CLOUD/in_apply" "$CLOUD/in_apply.output"
}

fi

if [ "$PART" = billing ]; then
echo "== a signal while OpenTofu makes the server"
for signal in INT HUP TERM QUIT; do
  instance "signal_$signal" "s$signal" "rs$signal"
  : >"$CLOUD/slow"
  signalled "s$signal" "$signal" "$(droplet_answers '')" create shop
  stand_in_off "$CLOUD/slow"
  check "$signal: it stops" "$([ "$STATUS" != 0 ] && echo stopped)" stopped
  check "  after OpenTofu ended and its state was kept and pushed" \
    "$(droplets):$(many ips):$(many firewalls):$(states shop)" 1:1:1:server
  [ "$signal" = HUP ] || contains "  saying that it costs money" "$OUT" "costs money"
  cloud_run "s$signal" "$(printf '%s\n' "$OR_KEY" '' backblaze y yes)" create shop
  check "  and the next run goes on with the same droplet" "$STATUS:$(droplets):$(field_of shop step)" 0:1:done
  [ "$STATUS" = 0 ] || echo "$OUT"
done

echo "== a state that a cut left empty, and its lock"
instance empty e1 re
touch "$CLOUD/fail_after_droplet"
cloud_run e1 "$(droplet_answers '')" create shop
stand_in_off "$CLOUD/fail_after_droplet"
billing "a droplet create that fails"
: >"$F/instances/shop/server.tfstate"
echo '{}' >"$F/instances/shop/.server.tfstate.lock.info"
cloud_run e1 n create shop
contains "an empty state is said" "$OUT" "is empty or cannot be read"
contains "  and that a run did not end" "$OUT" "did not end"
billing "  and refused"
cloud_run e1 "$(printf '%s\n' y "$OR_KEY" '' backblaze y y yes)" create shop
check "  the last committed one is put back, and it goes on" "$STATUS:$(droplets):$(field_of shop step)" 0:1:done
[ "$STATUS" = 0 ] || echo "$OUT"

echo "== failing after the droplet was made"
instance key a1 ra
cloud_run a1 "$(printf '%s\n' '' "$EMAIL" "$OR_KEY" '' backblaze y n)" create shop
billing "a host key that is not confirmed"
cloud_run a1 "$(printf '%s\n' "$OR_KEY" '' backblaze n)" create shop
billing "  and again on the next run"
jq '.droplet_backups = "no"' "$F/accounts/cloud.json" >"$WORK/nits.json"
cp "$WORK/nits.json" "$F/accounts/cloud.json"
git -C "$F" commit -qam "no weekly backups" && git -C "$F" push -q
jq -cn '{format_version: "1.2", errored: false, resource_changes: [{address: "digitalocean_droplet.server",
  mode: "managed", type: "digitalocean_droplet", change: {actions: ["update"], before: {name: "shop"}, after: {name: "shop"}}}]}' \
  >"$CLOUD/force_plan_server"
cloud_run a1 "$(printf '%s\n' "$OR_KEY" '' backblaze n)" create shop
contains "a change of the droplet shows its price" "$OUT" "USD a month"
lacks "  and a no on a later run does not say that nothing was created" "$OUT" "Nothing was created"
contains "  but that it costs money" "$OUT" "costs money"
stand_in_off "$CLOUD/force_plan_server"
git -C "$F" rm -q instances/shop/server.tfstate && git -C "$F" commit -qm "no state" && git -C "$F" push -q
cloud_run a1 y forget shop
contains "forget warns also with no state file" "$OUT" "costs money"
instance refused g1 rg
printf '#!/bin/sh\nwhile read -r old new ref; do\n  git ls-tree -r --name-only "$new" | grep -q tfstate && exit 1\ndone\nexit 0\n' \
  >"$FB/hooks/pre-receive"
chmod +x "$FB/hooks/pre-receive"
cloud_run g1 "$(droplet_answers '')" create shop
billing "a push that fails"

echo "== a server that never answered SSH, and keeping it"
instance silent b1 rb
touch "$S/state/down"
cloud_run b1 "$(droplet_answers '')" create shop
billing "a server that never answers SSH"
stand_in_off "$S/state/down"
touch "$CLOUD/fail_apply_server"
cloud_run b1 shop destroy shop
billing "  its removal fails"
stand_in_off "$CLOUD/fail_apply_server"
cloud_run b1 y create shop
check "  and it is kept with create, as that says" "$STATUS:$(field_of shop step):$(droplets)" 0:server:1
contains "  saying so" "$OUT" "shop is kept"

echo "== destroy after an installation that failed"
instance install c1 rc
touch "$S/state/fail_start"
cloud_run c1 "$(droplet_answers '')" create shop
billing "an installation that fails"
cloud_run c1 "$(printf '%s\n' y shop)" destroy shop
kept "with its .env written, it is not taken as empty"
mv "$S/opt/.env" "$WORK/env.was"
echo tejente-prod_db >"$S/state/volumes"
cloud_run c1 "$(printf '%s\n' y shop)" destroy shop
kept "with a volume of Tejente, nor"
stand_in_off "$S/state/volumes"
# with no docker on the PATH, its volumes are looked for on the disk
touch "$S/state/nodocker"
mv "$S/bin/docker" "$WORK/docker.was"
mkdir -p "$S/docker/volumes/tejente-prod_db"
cloud_run c1 "$(printf '%s\n' y shop)" destroy shop
kept "with no docker and a volume of Tejente on the disk"
chmod 000 "$S/docker/volumes"
cloud_run c1 "$(printf '%s\n' y shop)" destroy shop
kept "with no docker and volumes that cannot be read"
chmod 700 "$S/docker/volumes"
rmdir "$S/docker/volumes/tejente-prod_db"
cloud_run c1 "$(printf '%s\n' y shop)" destroy shop
check "with nothing installed there is nothing to back up" "$STATUS:$(droplets):$(many ips)" 0:0:0
contains "  saying so" "$OUT" "nothing to back up"
[ "$STATUS" = 0 ] || echo "$OUT"

echo "== a passphrase of no key"
lib a "$EMPTY" 'FLEET_ID=0000000000000000; state_passphrase; echo "got $PASSPHRASE"'
check "no fleet key: no passphrase" "$([ "$STATUS" != 0 ] && echo refused)" refused
lacks "  not that of a public text" "$OUT" "got "

echo "== a tainted droplet, a firewall left behind, and the keys of root"
instance tainted t1 rt
touch "$CLOUD/fail_after_droplet"
cloud_run t1 "$(droplet_answers '')" create shop
contains "the SSH keys that reach root are shown before the yes" "$OUT" "$(ssh-keygen -l -f <(echo "$SSH_KEY") | awk '{ print $2 }')"
contains "  with their comment" "$OUT" 'me "laptop"'
stand_in_off "$CLOUD/fail_after_droplet"
jq -cn '{format_version: "1.2", errored: false, resource_changes: [{address: "digitalocean_droplet.server",
  mode: "managed", type: "digitalocean_droplet", action_reason: "replace_because_tainted",
  change: {actions: ["delete", "create"], before: {id: "1001", name: "shop"}, after: {name: "shop"}}}]}' >"$CLOUD/force_plan_server"
cloud_run t1 "$(printf '%s\n' "$OR_KEY" '' backblaze y y yes)" create shop
billing "a droplet that was not made well"
contains "  saying what it is" "$OUT" "not made well"
check "  and nothing is replaced" "$(count "$CLOUD/applies" '^server$'):$(droplets)" 1:1
instance orphan o1 ro
printf '{"id":"fw-9","name":"tejente-shop"}\n' >"$CLOUD/firewalls/fw-9"
cloud_run o1 "$(droplet_answers '')" create shop
check "a firewall of that name: it stops before anything is made" "$STATUS:$(droplets):$(many ips)" 1:0:0
contains "  naming it" "$OUT" "tejente-shop"
instance replaced p2 rp2
jq -cn '{format_version: "1.2", errored: false, resource_changes: [{address: "digitalocean_record.instance",
  mode: "managed", type: "digitalocean_record", change: {actions: ["delete", "create"],
  before: {domain: "example.org", name: "shop"}, after: {domain: "example.org", name: "shop"}}}]}' >"$CLOUD/force_plan_dns"
cloud_run p2 "$(droplet_answers '')" create shop
check "a create whose plan replaces the DNS record: not applied" \
  "$STATUS:$(count "$CLOUD/applies" '^dns$'):$(many records)" 1:0:0
contains "  refused" "$OUT" "refused"
fi

# what destroy does, from the same instance restored again and again
if [ "$PART" = removal ]; then
# restore: the computer `base` with the server of shop made, as `create` left it the first time
SAVED=(clouds/base base base.git servers/rbase)
instance base base rbase yes
check "the instance that the rest starts from is made" "$STATUS:$(field_of shop step)" 0:done
mkdir -p "$WORK/saved"/{clouds,servers}
for kept_path in "${SAVED[@]}"; do cp -a "$WORK/$kept_path" "$WORK/saved/$kept_path"; done
restore() {
  local kept_path
  for kept_path in "${SAVED[@]}"; do
    rm -rf "${WORK:?}/${kept_path:?}"
    cp -a "$WORK/saved/$kept_path" "$WORK/$kept_path"
  done
  CLOUD="$WORK/clouds/base" F="$WORK/base/fleet" FB="$WORK/base.git" S="$WORK/servers/rbase"
  echo "$CLOUD" >"$WORK/cloud_now"
  echo "$S" >"$HOSTS/${IP}_22"
  : >"$S/state/calls"
}
echo "== a signal while destroy removes the server"
for signal in INT HUP TERM; do
  restore
  : >"$CLOUD/slow_delete_server"
  signalled base "$signal" "$(printf '%s\n' y shop)" destroy shop
  stand_in_off "$CLOUD/slow_delete_server"
  check "$signal: it stops with all removed, and starts nothing on a server that is gone" \
    "$([ "$STATUS" != 0 ] && echo stopped):$(droplets):$(many ips):$(many firewalls):$(many records):$(grep -c '^tejente start' "$S/state/calls" || true)" \
    stopped:0:0:0:0:0
  [ "$signal" != HUP ] || continue
  contains "  saying that all was removed" "$OUT" "all that was listed is removed"
  contains "  and that running it again archives it" "$OUT" "destroy shop' again archives"
  lacks "  and not that nothing was removed" "$OUT" "nothing was removed"
  lacks "  nor that the droplet may be there" "$OUT" "may still be there"
done
cloud_run base "$(printf '%s\n' shop 'archive anyway')" destroy shop
check "  which it does" "$STATUS:$([ -d "$F/archived/shop" ] && echo archived)" 0:archived
[ "$STATUS" = 0 ] || echo "$OUT"

echo "== a signal while destroy removes the DNS record"
for signal in INT HUP TERM; do
  restore
  : >"$CLOUD/slow_delete_dns"
  signalled base "$signal" "$(printf '%s\n' y shop)" destroy shop
  stand_in_off "$CLOUD/slow_delete_dns"
  check "$signal: the record goes, the droplet stays and Tejente is started again" \
    "$([ "$STATUS" != 0 ] && echo stopped):$(droplets):$(many records):$(application)" stopped:1:0:running:1
  [ "$signal" != HUP ] || continue
  contains "  saying that the droplet was not removed" "$OUT" "its droplet was not removed"
  contains "  and that the record was" "$OUT" "its DNS record is removed"
  lacks "  and not that nothing was removed" "$OUT" "nothing was removed"
done

echo "== a removal that fails"
restore
touch "$CLOUD/fail_apply_server" "$CLOUD/outage_after_apply"
cloud_run base "$(printf '%s\n' y shop)" destroy shop
billing "and then DigitalOcean does not answer"
check "  Tejente is started again" "$(application)" running:1
contains "  saying that the droplet may be there" "$OUT" "may still be there"
restore
touch "$CLOUD/fail_keeping_droplet"
cloud_run base "$(printf '%s\n' y shop)" destroy shop
billing "with the rest removed and the droplet there"
check "  Tejente is started again" "$(droplets):$(many ips):$(application)" 1:0:running:1
contains "  saying that part may be removed" "$OUT" "part of the rest may be removed"
lacks "  and not that nothing was removed" "$OUT" "nothing was removed"

echo "== destroy does not say destroyed while something may be billed"
instance cut c2 rc2
touch "$CLOUD/cut_after_droplet"
cloud_run c2 "$(droplet_answers '')" create shop
stand_in_off "$CLOUD/cut_after_droplet"
cloud_run c2 shop destroy shop
kept "a state without the droplet"
contains "  naming the droplet" "$OUT" "id $(ls "$CLOUD/droplets")"
instance cut_address c3 rc3
touch "$CLOUD/cut_ip"
cloud_run c3 "$(droplet_answers '')" create shop
stand_in_off "$CLOUD/cut_ip"
cloud_run c3 shop destroy shop
kept "a reserved IP on the droplet that the state does not have"
contains "  naming the address" "$OUT" "reserved IP $IP"
touch "$CLOUD/two_pages"
cloud_run c3 shop destroy shop
contains "  also from the second page of the list" "$OUT" "reserved IP $IP"
stand_in_off "$CLOUD/two_pages"
touch "$CLOUD/no_ip_list"
cloud_run c3 shop destroy shop
kept "a list of reserved IPs that is not answered"
contains "  is a doubt" "$OUT" "did not say which reserved IPs"
echo "== a reserved IP on no droplet, when the record does not say the address"
instance free c4 rc4
touch "$CLOUD/cut_ip"
cloud_run c4 "$(droplet_answers '')" create shop
stand_in_off "$CLOUD/cut_ip"
jq -c 'del(.droplet_id)' "$CLOUD/ips/$IP" >"$WORK/free.json" && cp "$WORK/free.json" "$CLOUD/ips/$IP"
cloud_run c4 shop destroy shop
contains "it is warned of, in the region of the instance" "$OUT" "reserved IPs on no droplet in fra1, which cost money: $IP"
kept "an address that may be of this instance"
contains "  and is a doubt" "$OUT" "may be the one of shop"
touch "$CLOUD/no_ip_list"
cloud_run c4 shop destroy shop
kept "a list that is not answered, with no address of the server"
contains "  is a doubt too" "$OUT" "did not list its reserved IPs"
stand_in_off "$CLOUD/no_ip_list"
mkdir "$F/instances/other"
jq -n --arg ip "$IP" '{name: "other", account: "cloud", address: $ip, step: "done"}' >"$F/instances/other/instance.json"
git -C "$F" add instances/other && git -C "$F" commit -qm "another instance has that address" && git -C "$F" push -q
cloud_run c4 shop destroy shop
check "the address of another instance is not a doubt" "$STATUS:$(droplets):$(many ips)" 0:0:1
contains "  and shop is destroyed" "$OUT" "shop is destroyed"
restore
echo team-0002 >"$CLOUD/uuid"
cloud_run base "$(printf '%s\n' y shop 'archive anyway')" destroy shop
kept "a token of another account"
contains "  saying so" "$OUT" "another account"
restore
mv "$CLOUD/domains/example.org" "$CLOUD/gone/"
cloud_run base "$(printf '%s\n' y shop n)" destroy shop
kept "a DNS token that does not hold the zone"
contains "  warning that the record may point to a released address" "$OUT" "may still point to $IP, which is released"
restore
mv "$CLOUD"/records/* "$CLOUD/gone/"
cloud_run base "$(printf '%s\n' y shops)" destroy shop
contains "a record that the account does not show is said" "$OUT" "may still point to $IP"
restore
printf '{"id":"77","name":"shop","tags":[]}\n' >"$CLOUD/droplets/77"
cloud_run base "$(printf '%s\n' y shop)" destroy shop
check "a droplet of that name that the state does not know: nothing is removed" \
  "$STATUS:$(droplets):$(many ips):$([ -f "$F/instances/shop/instance.json" ] && echo kept)" 1:2:1:kept
contains "  naming it" "$OUT" "id 77"
cloud_run base "$(printf '%s\n' y shop 'archive anyway')" destroy shop
check "  archived anyway" "$STATUS:$(droplets)" 0:1
contains "  saying that Tejente stays stopped on what is left" "$OUT" "stays STOPPED"
[ "$STATUS" = 0 ] || echo "$OUT"
restore
mv "$CLOUD"/droplets/* "$CLOUD/gone/"
printf '{"id":"88","name":"else","tags":[]}\n' >"$CLOUD/droplets/88"
jq -c '.droplet_id = 88' "$CLOUD/ips/$IP" >"$WORK/ip.json" && cp "$WORK/ip.json" "$CLOUD/ips/$IP"
cloud_run base "$(printf '%s\n' 'without backup' shop 'archive anyway')" destroy shop --without-backup
check "a reserved IP that is now on another droplet is not removed" "$STATUS:$(many ips)" 1:1
contains "  refused" "$OUT" "refused"

echo "== the plan of destroy is guarded, and both stores are asked"
restore
jq -cn '{format_version: "1.2", errored: false, resource_changes: [{address: "digitalocean_droplet.other",
  mode: "managed", type: "digitalocean_droplet", change: {actions: ["delete"], before: {id: "5", name: "other"}}}]}' \
  >"$CLOUD/force_plan_server"
cloud_run base "$(printf '%s\n' y shop 'archive anyway')" destroy shop
kept "a plan of destroy with a resource of another"
contains "  refused" "$OUT" "refused"
stand_in_off "$CLOUD/force_plan_server"
jq -cn '{format_version: "1.2", errored: false, resource_changes: [{address: "digitalocean_record.instance",
  mode: "managed", type: "digitalocean_record", change: {actions: ["delete", "create"],
  before: {domain: "example.org", name: "shop"}, after: {domain: "example.org", name: "shop"}}}]}' >"$CLOUD/force_plan_dns"
cloud_run base "$(printf '%s\n' y shop)" destroy shop
kept "a plan of destroy that replaces the DNS record"
contains "  refused" "$OUT" "refused"
stand_in_off "$CLOUD/force_plan_dns"
jq '.backups += [.backups[0] | .bucket = "second"]' "$F/accounts/cloud.json" >"$WORK/two.json"
cp "$WORK/two.json" "$F/accounts/cloud.json"
git -C "$F" commit -qam "two destinations" && git -C "$F" push -q
for kind in read-id read-secret write-id write-secret; do
  first="$(echo "$WORK"/base/home/.config/tejente-fleet/secrets/*.cloud.dest1.$kind)"
  cp "$first" "${first/.dest1./.dest2.}"
done
echo second >"$CLOUD/bucket_down"
cloud_run base "$(printf '%s\n' y shop)" destroy shop
kept "the second store does not have the backup"
contains "  naming it" "$OUT" "bucket second"
contains "  once" "$OUT" "bucket second (destination 2)"

echo "== Tejente stops for the last backup, and starts again when nothing is removed"
: >"$S/state/calls"
cloud_run base "$(printf '%s\n' y shop)" destroy shop
check "stopped, then backed up, and started again" \
  "$(grep -E '^(tejente (stop|start|backup-run)|backup with)' "$S/state/calls" | paste -sd,):$([ -e "$S/state/stopped" ] || echo running)" \
  "tejente stop,tejente backup-run,backup with the application stopped,tejente start:running"
contains "  saying so" "$OUT" "Starting Tejente again"
: >"$S/state/calls"
cloud_run base "$(printf '%s\n' y shops)" destroy shop
check "another name: Tejente is not touched" "$(grep -c 'tejente st' "$S/state/calls" || true)" 0
stand_in_off "$CLOUD/bucket_down"
touch "$CLOUD/fail_apply_server"
cloud_run base "$(printf '%s\n' y shop)" destroy shop
billing "a removal that fails"
check "  Tejente is started again" "$([ -e "$S/state/stopped" ] || echo running)" running
stand_in_off "$CLOUD/fail_apply_server"
cloud_run base "$(printf '%s\n' y y)" create shop
check "a destroy that removed nothing is given up with create" \
  "$STATUS:$(field_of shop step):$(droplets):$(many records)" "0:done:1:1"
[ "$STATUS" = 0 ] || echo "$OUT"

echo "== no removal without the recovery key"
restore
sed -i "s/^BACKUP_AGE_RECIPIENT=.*/BACKUP_AGE_RECIPIENT='age1someoneelse'/" "$S/opt/backup.conf"
cloud_run base "$(printf '%s\n' y shop)" destroy shop
kept "a server that encrypts for another key"
contains "  saying so" "$OUT" "recovery key"
git -C "$F" rm -q instances/shop/recovery.age && git -C "$F" commit -qm x && git -C "$F" push -q
cloud_run base "$(printf '%s\n' y shop)" destroy shop
kept "no recovery key in the folder"
cloud_run base "$(printf '%s\n' 'without backup' shop)" destroy shop --without-backup
check "  only --without-backup goes on" "$STATUS:$(droplets)" 0:0
contains "  saying that the old backups cannot be opened" "$OUT" "cannot be opened"
lacks "  and not that the key is archived" "$OUT" "the record and the recovery key"

echo "== a changed base domain"
restore
jq '.base_domain = "example.com"' "$F/accounts/cloud.json" >"$WORK/moved.json"
cp "$WORK/moved.json" "$F/accounts/cloud.json"
git -C "$F" commit -qam "another base domain" && git -C "$F" push -q
cloud_run base "$(printf '%s\n' y shop n)" destroy shop
contains "a base domain that changed is explained" "$OUT" "base domain of the account"
fi

if [ -n "${with_cloud:-}" ]; then
check "no call went to another address" "$(cat "$WORK"/clouds/*/leaked 2>/dev/null)" ""
USE_SCRIPT="$SCRIPT" CACHE="" WITH_PATH="" EXTRA=()
fi

# ── backups: made, verified, and rebuilt from (SPRINT-173) ───────────────────────────────────────

if [ "$PART" = backup ] || [ "$PART" = restore ] || [ "$PART" = rebuild ]; then
USE_SCRIPT="$CLOUD_CMD/tejente-fleet" CACHE="$CLOUD_CACHE" WITH_PATH="$CLOUD_BIN/path:$SSH_BIN"
CT="$WORK/computer_tmp"
mkdir "$CT"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_DIGITALOCEAN_API="$CLOUD_API" TEJENTE_FLEET_SSH_WAIT_SECONDS=0
  TMPDIR="$CT")
new_cloud vault
mkdir "$CLOUD/store"
computer c
F="$WORK/c/fleet" FB="$WORK/c.git"
git init -q --bare "$FB"
git clone -q "$FB" "$F" 2>/dev/null
run c "$F" "$(printf '%s\n' own server example.org "$SSH_KEY" '' backups https://s3.example.org eu-central /copies/ \
  "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" second https://s3.example.net '' /copies/ \
  "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" ''; echo .)" init
check "an account with two destinations" "$STATUS" 0
new_server one 192.0.2.10
ONE="$S"
touch "$S/state/systemd"
echo "$CLOUD/store" >"$S/state/store"
echo 192.0.2.10 >"$S/state/dns4_shop.example.org"
run c "$F" "$(printf '%s\n' 192.0.2.10 root '' "$EMAIL" "$OR_KEY" '' hetzner backblaze backblaze y y yes)
." create shop
check "an instance with its backups" "$STATUS:$(field_of shop step)" 0:done
[ "$STATUS" = 0 ] || echo "$OUT"
IDENTITY="$(recovery_of shop)"
RECIPIENT="$(printf '%s\n' "$IDENTITY" | "$WORK/age/age-keygen" -y)"
nothing_left_here() { check "$1: nothing is left in the temporary directory of the computer" "$(ls -A "$CT")" ""; }
iso() { date -u -d "$1" +%Y-%m-%dT%H:%M:%SZ; }
name_of() { printf 'tejente-backup-%s.tar.age' "$(printf '%s' "$1" | tr -d ':-')"; }
# mkbackup <file> <recipient> <version> <created> [changed|extra|link|traversal|provisional]
mkbackup() {
  local out="$1" work="$WORK/mk" members="SHA256SUMS database.dump env manifest vault.tar" key=sk-or-of-the-backup
  rm -rf "${work:?}"
  mkdir -p "$work/vault"
  [ "${5:-}" != provisional ] || key="provisional-until-restore"
  (
    cd "$work"
    printf 'PGDMP PLAINDATA made by hand\n' >database.dump
    echo "PLAINDATA document" >vault/doc
    if [ "${5:-}" = traversal ]; then
      tar -C vault --transform 's,doc$,../doc,' -cf vault.tar .
    else
      tar -C vault -cf vault.tar .
    fi
    printf "TEJENTE_PUBLIC_URL='https://shop.example.org'\nTEJENTE_ADMIN_EMAIL='%s'\nTEJENTE_ADMIN_PASSWORD='of-the-backup'\nOPENROUTER_API_KEY='%s'\nSECRET_KEY_BASE=abcdef\n" \
      "$EMAIL" "$key" >./env
    [ ! -f "$WORK/mk_env" ] || cp "$WORK/mk_env" ./env
    printf 'format=1\ncreated=%s\nimage=x\nversion=%s\nvault_backend=disk\n' "$4" "$3" >manifest
    [ "${5:-}" != link ] || { rm database.dump && ln -s /etc/hostname database.dump; }
    sha256sum database.dump env manifest vault.tar >SHA256SUMS
    [ "${5:-}" != changed ] || echo tampered >>database.dump
    [ "${5:-}" != extra ] || { echo x >evil && members="$members evil"; }
    # shellcheck disable=SC2086
    tar -cf backup.tar $members
    "$WORK/age/age" -r "$2" <backup.tar >"$out"
  )
}
# stored <bucket> <file> <name>
stored() { mkdir -p "$CLOUD/store/$1/copies/shop" && cp "$2" "$CLOUD/store/$1/copies/shop/$3"; }
empty_store() { find "$CLOUD/store" -type f -delete; }
"$WORK/age/age-keygen" -pq -o "$WORK/other.key" 2>/dev/null
OTHER="$("$WORK/age/age-keygen" -y "$WORK/other.key")"
now="$(iso now)"
# the files of the folder and of its remote: the history gets a commit for every lock that is taken and given back
world() { (cd "$F" && find . -path ./.git -prune -o -type f -exec sha256sum {} + | sort); git -C "$FB" ls-tree -r main; }
fi

if [ "$PART" = backup ]; then
echo "== verify"
run c "$F" '' verify shop
check "a good backup is verified" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  the first destination" "$OUT" "destination 1 (https://s3.example.org, backups/copies/shop): ok: tejente-backup-"
contains "  and the second" "$OUT" "destination 2 (https://s3.example.net, second/copies/shop): ok:"
contains "  saying how old it is" "$OUT" "0 hours ago"
contains "  and its size" "$OUT" "bytes"
nothing_left_here "verify"
# wrong <what> <reason> <destinations that fail: the store is filled by the caller>
wrong() {
  run c "$F" '' verify shop
  check "$1: verify fails" "$STATUS" 1
  contains "  saying why" "$OUT" "$2"
  nothing_left_here "$1"
}
mkbackup "$WORK/good.age" "$RECIPIENT" v9.9.9 "$now"
empty_store
stored backups "$WORK/good.age" "$(name_of "$now")"
stored second "$WORK/good.age" "$(name_of "$now")"
head -c "$(($(wc -c <"$WORK/good.age") - 100))" "$WORK/good.age" >"$WORK/cut.age"
stored backups "$WORK/cut.age" "$(name_of "$now")"
wrong "a file cut short" "destination 1 (https://s3.example.org, backups/copies/shop): FAILED: it is cut short or damaged"
contains "  and the other destination has its own result" "$OUT" "second/copies/shop): ok:"
for case in "changed:the checksum of database.dump fails" "extra:does not hold exactly what a backup holds" \
  "link:holds something that is not a regular file" "traversal:has a file path that leaves the vault" \
  "provisional:was made before anything was restored"; do
  mkbackup "$WORK/bad.age" "$RECIPIENT" v9.9.9 "$now" "${case%%:*}"
  stored backups "$WORK/bad.age" "$(name_of "$now")"
  wrong "${case%%:*}" "${case#*:}"
done
mkbackup "$WORK/bad.age" "$OTHER" v9.9.9 "$now"
stored backups "$WORK/bad.age" "$(name_of "$now")"
wrong "another key" "it is not a backup of shop"
empty_store
old="$(iso '3 days ago')"
mkbackup "$WORK/old.age" "$RECIPIENT" v9.9.9 "$old"
stored backups "$WORK/old.age" "$(name_of "$old")"
wrong "three days old" "more than 48 hours"
contains "  with its age" "$OUT" "72 hours ago"
contains "  and a destination with no backup says so" "$OUT" "second/copies/shop): FAILED: there is no backup there"
for limit in '-2870 minutes:0' '-2890 minutes:1'; do
  empty_store
  near="$(iso "${limit%:*}")"
  mkbackup "$WORK/near.age" "$RECIPIENT" v9.9.9 "$near"
  stored backups "$WORK/near.age" "$(name_of "$near")"
  stored second "$WORK/near.age" "$(name_of "$near")"
  run c "$F" '' verify shop
  check "48 hours, ${limit%:*}: verify ends with ${limit#*:}" "$STATUS" "${limit#*:}"
done
empty_store
stored backups "$WORK/old.age" "$(name_of "$now")"
wrong "old content under a name of today" "more than 48 hours"
empty_store
stored backups "$WORK/good.age" "$(name_of "$old")"
wrong "new content under an old name" "more than 48 hours"
empty_store
later="$(iso '+2 days')"
mkbackup "$WORK/future.age" "$RECIPIENT" v9.9.9 "$later"
stored backups "$WORK/future.age" "$(name_of "$later")"
wrong "a date in the future" "in the future"
empty_store
stored backups "$WORK/good.age" "$(name_of "$now")"
stored backups "$WORK/good.age" 'zz;touch PWNED;.tar.age'
stored backups "$WORK/good.age" '$(touch PWNED).tar.age'
stored backups "$WORK/good.age" 'tejente-backup-99999999T999999Z.tar.age.sh'
run c "$F" '' verify shop
contains "names that are not of a backup are not taken" "$OUT" "backups/copies/shop): ok: $(name_of "$now")"
check "  and none reaches a shell" "$(find "$WORK" -name PWNED | wc -l | tr -d ' ')" 0
echo backups >"$CLOUD/bucket_down"
wrong "a store that does not answer" "backups/copies/shop): FAILED: it cannot be listed"
rm "$CLOUD/bucket_down"
run c "$F" '' verify nothing
check "an instance that is not there" "$STATUS" 1

echo "== backup"
empty_store
: >"$ONE/state/calls"
run c "$F" 'y
.' backup shop
check "backup ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  made now with backup-run" "$(grep -c '^tejente backup-run' "$ONE/state/calls" || true)" 1
contains "  and found in the stores" "$OUT" "is in the store"
mkdir "$WORK/down"
echo 20261230T120000Z >"$ONE/state/stamp"
made=tejente-backup-20261230T120000Z.tar.age
run c "$F" 'y
.' backup shop --download "$WORK/down"
check "downloaded" "$STATUS:$([ -f "$WORK/down/$made" ] && head -c 21 "$WORK/down/$made")" "0:age-encryption.org/v1"
[ "$STATUS" = 0 ] || echo "$OUT"
check "  readable only by its owner, and nothing else" "$(stat -c %a "$WORK/down/$made"):$(ls -A "$WORK/down")" "600:$made"
contains "  still encrypted, which it says" "$OUT" "still encrypted"
echo precious >"$WORK/down/$made"
run c "$F" 'y
.' backup shop --download "$WORK/down"
check "a file that is there is not overwritten" "$STATUS:$(cat "$WORK/down/$made")" 1:precious
mkdir "$WORK/plain"
run c "$F" 'y
.' backup shop --download "$WORK/plain" --decrypt
check "downloaded and decrypted" "$STATUS:$(tar -tf "$WORK/plain/${made%.age}" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ')" \
  "0:SHA256SUMS database.dump env manifest vault.tar "
[ "$STATUS" = 0 ] || echo "$OUT"
check "  of mode 600" "$(stat -c %a "$WORK/plain/${made%.age}"):$(ls -A "$WORK/plain")" "600:${made%.age}"
contains "  saying that it holds the keys" "$OUT" "holds the keys"
lacks "  and showing none" "$OUT" "$OR_KEY"
echo precious >"$WORK/plain/${made%.age}"
run c "$F" 'y
.' backup shop --download "$WORK/plain" --decrypt
check "nor is the decrypted one overwritten" "$STATUS:$(cat "$WORK/plain/${made%.age}")" 1:precious
ln -s "$WORK/victim/new" "$WORK/plain2.tar" 2>/dev/null || true
mkdir "$WORK/linked"
ln -s "$WORK/victim/new" "$WORK/linked/${made%.age}"
run c "$F" 'y
.' backup shop --download "$WORK/linked" --decrypt
check "  nor written through a link" "$STATUS:$(victim_is_whole)" 1:whole
run c "$F" '' backup shop --decrypt
check "--decrypt needs where to download" "$STATUS" 1
run c "$F" 'y
.' backup shop --download "$F"
check "never into the fleet folder" "$STATUS:$(find "$F" -name '*.tar*' | wc -l | tr -d ' ')" 1:0
git init -q "$WORK/repository"
run c "$F" 'y
.' backup shop --download "$WORK/repository" --decrypt
check "nor decrypted into a Git work tree" "$STATUS:$(ls "$WORK/repository")" "1:"
run c "$F" 'y
.' backup shop --download "$WORK/nowhere"
check "a directory that is not there" "$STATUS" 1
touch "$CLOUD/store_down"
mkdir "$WORK/none"
run c "$F" 'y
.' backup shop --download "$WORK/none"
check "a store that does not answer: it fails and leaves nothing" "$STATUS:$(ls -A "$WORK/none")" "1:"
rm "$CLOUD/store_down"
: >"$ONE/state/calls"
sed -i "s/^BACKUP_AGE_RECIPIENT=.*/BACKUP_AGE_RECIPIENT='$OTHER'/" "$ONE/opt/backup.conf"
run c "$F" 'y
.' backup shop
check "a server that encrypts for another key: no backup is made" \
  "$STATUS:$(grep -c '^tejente backup-run' "$ONE/state/calls" || true)" 1:0
sed -i "s/^BACKUP_AGE_RECIPIENT=.*/BACKUP_AGE_RECIPIENT='$RECIPIENT'/" "$ONE/opt/backup.conf"
nothing_left_here "backup"

echo "== the file that was being written, after a failure and after a signal"
# an `age` that writes a part of what it decrypts into $WORK/partial, and then fails or waits
cp "$CLOUD_CMD/tejente-fleet" "$WORK/script.was"
cached="$(ls "$CLOUD_CACHE"/tejente-fleet/bin/age-v*)"
cp "$cached" "$WORK/age.was"
cat >"$cached" <<STUB
#!/bin/sh
# the call that writes the download, told by its input and by its output being a file: the check before it reads
# the same input into a pipe. Its name cannot be asked without /proc
case "\$*" in
  */download.age)
    if [ -f /dev/fd/1 ]; then
      printf 'half of what is secret'
      [ ! -f "$WORK/age.slow" ] || { : >"$WORK/age.half"; sleep 3; }
      exit 1
    fi
    ;;
esac
exec "$WORK/age/age" "\$@"
STUB
pin "AGE_${UPPER_OS}_${UPPER_ARCH}_BINARY_SHA256" "$cached"
mkdir "$WORK/partial"
run c "$F" 'y
.' backup shop --download "$WORK/partial" --decrypt
check "a decryption that fails leaves no file" "$STATUS:$(ls -A "$WORK/partial")" "1:"
contains "  and says so" "$OUT" "could not be decrypted"
touch "$WORK/age.slow"
for signal in INT TERM HUP QUIT; do
  rm -f "$WORK/age.half"
  environment c
  OUT="$(cd "$F" && printf 'y\n' | timeout 120 python3 -I "$FLEET_DIR/interrupt.py" "$signal" "$WORK/age.half" \
    env -i "${E[@]}" "${EXTRA[@]}" "${SHELL_WORDS[@]}" "$USE_SCRIPT" backup shop --download "$WORK/partial" --decrypt 2>&1)" || true
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
  rm -f "$WORK/age.half.output"
  check "$signal while it is written: it was there, and no file is left" \
    "$([ -f "$WORK/age.half" ] && echo there):$(ls -A "$WORK/partial")" "there:"
  nothing_left_here "$signal"
done
rm -f "$WORK/age.slow" "$WORK/age.half"
cp "$WORK/age.was" "$cached"
cp "$WORK/script.was" "$CLOUD_CMD/tejente-fleet"

echo "== destroy opens the last backup"
rm "$ONE/state/stamp"
touch "$ONE/state/corrupt_backup"
run c "$F" "$(printf '%s\n' y shop)
." destroy shop
check "a last backup that does not open: nothing is removed" \
  "$STATUS:$([ -f "$F/instances/shop/instance.json" ] && echo kept):$([ -e "$ONE/state/stopped" ] || echo running)" 1:kept:running
contains "  saying so" "$OUT" "does not open"
rm "$ONE/state/corrupt_backup"
run c "$F" "$(printf '%s\n' y shop)
." destroy shop
check "one that opens: destroyed" "$STATUS:$([ -f "$F/archived/shop/recovery.age" ] && echo archived)" 0:archived
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  saying that it was opened" "$OUT" "opens and its checksums match"
nothing_left_here "destroy"
run c "$F" '' verify shop
check "an archived instance can be verified" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
fi

if [ "$PART" = restore ] || [ "$PART" = rebuild ]; then
# the computer and the store as they were after the first `create`
mkdir "$WORK/saved"
cp -a "$F" "$WORK/saved/fleet"
cp -a "$FB" "$WORK/saved/remote"
cp -a "$CLOUD/store" "$WORK/saved/store"
# lost <name of a new server> <address>: the world again, with the first server gone and a clean one to restore on
lost() {
  rm -rf "${F:?}" "${FB:?}" "${CLOUD:?}/store"
  cp -a "$WORK/saved/fleet" "$F"
  cp -a "$WORK/saved/remote" "$FB"
  cp -a "$WORK/saved/store" "$CLOUD/store"
  rm -f "$CLOUD/bucket_down"
  touch "$ONE/state/down"
  another "$1" "$2"
}
# another <name> <address>: one more clean server, the folder and the store as they are
another() {
  rm -rf "${WORK:?}/servers/$1"
  new_server "$1" "$2"
  touch "$S/state/systemd"
  echo "$CLOUD/store" >"$S/state/store"
  echo "$2" >"$S/state/dns4_shop.example.org"
  NEW="$S"
}
GONE='the old server is gone'
# the answers to restore on a server of one's own: gone, address, user, domain, who hosts, who stores, start, host key
restore_answers() { printf '%s\n' "$GONE" "$1" root "${2:-}" hetzner backblaze backblaze y y; }
# again: gone, and that is the server
again() { printf '%s\n' "$GONE" y; }
from() { run c "$F" "$2
." create shop --from-backup "$1"; }
restores() { grep -c once "$NEW/state/restores" 2>/dev/null || echo 0; }
clean_server_of() { # <server>: no decrypted file of a restore is left, nor the settings it was installed with
  find "$1/opt" -name '.fleet-restore.*' -o -name '.restore.*' -o -name '.env.before-restore*' | wc -l | tr -d ' '
}
untouched() { # <what>
  check "$1: nothing is changed" "$STATUS:$([ "$(world)" = "$before" ] && echo same):$(cat "$NEW/state/phases" 2>/dev/null | wc -l | tr -d ' ')" \
    1:same:0
  nothing_left_here "$1"
}
not_usable() {
  check "  it fails" "$([ "$STATUS" != 0 ] && echo failed)" failed
  contains "  saying that the instance is not usable" "$OUT" "not usable"
  contains "  and how to go on" "$OUT" "create shop --from-backup latest"
  nothing_left_here "stopped"
}
finishes() { # <what> [restores]
  from latest "$(again)"
  check "$1: run again it restores" "$STATUS:$(restores):$(field_of shop step):$(field_of shop restore)" "0:${2:-1}:done:"
  [ "$STATUS" = 0 ] || echo "$OUT"
  check "  with the .env of the backup and nothing left" "$(sum "$NEW/opt/.env"):$(clean_server_of "$NEW")" "$(sum "$ONE/opt/.env"):0"
}
fi

if [ "$PART" = restore ]; then
echo "== with the old server answering, or a backup that is not to be restored, nothing changes"
lost two 192.0.2.31
rm "$ONE/state/down"
before="$(world)"
from latest "$(restore_answers 192.0.2.31)"
untouched "an old server that answers"
contains "  saying so" "$OUT" "still answers"
lacks "  and no question of going on" "$OUT" "$GONE"
touch "$ONE/state/down"
from latest no
untouched "one that does not answer is not proof of anything"
contains "  so it asks" "$OUT" "Type '$GONE' to go on"
contains "  saying what two at once does" "$OUT" "mails and notices are sent twice"
rm "$ONE/state/down"
cp "$ONE/state/hostkey.pub" "$WORK/hostkey.was"
ssh-keygen -q -t ed25519 -N '' -C '' -f "$WORK/changed"
cp "$WORK/changed.pub" "$ONE/state/hostkey.pub"
from latest no
untouched "nor one that shows another host key"
contains "  it asks too" "$OUT" "Type '$GONE' to go on"
cp "$WORK/hostkey.was" "$ONE/state/hostkey.pub"
touch "$ONE/state/down"
newer="$(iso now)"
mkbackup "$WORK/newer.age" "$RECIPIENT" v9.10.0 "$newer"
empty_store
stored backups "$WORK/newer.age" "$(name_of "$newer")"
from latest "$(restore_answers 192.0.2.31)"
untouched "a backup of a newer version"
contains "  saying which fleet it needs" "$OUT" "tejente-fleet v9.10.0 or later"
mkbackup "$WORK/bad.age" "$OTHER" v9.9.9 "$newer"
from "$WORK/bad.age" "$(restore_answers 192.0.2.31)"
untouched "a file of another key"
contains "  refused" "$OUT" "it is not a backup of shop"
mkbackup "$WORK/bad.age" "$RECIPIENT" v9.9.9 "$newer" changed
from "$WORK/bad.age" "$(restore_answers 192.0.2.31)"
untouched "a file with a changed member"
from "$WORK/missing.age" "$(restore_answers 192.0.2.31)"
untouched "a file that is not there"
run c "$F" "$(restore_answers 192.0.2.31)
." create other --from-backup "$WORK/newer.age"
check "a name with no record is refused" "$STATUS:$([ -e "$F/instances/other" ] || echo none)" 1:none
contains "  saying that the record is needed" "$OUT" "no instance other"

echo "== restored on a new server"
lost two 192.0.2.31
key_was="$(sum "$F/instances/shop/recovery.age")"
printf 'PGDMP PLAINDATA of the client\n' >/dev/null
from latest "$(restore_answers 192.0.2.31)"
check "it ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
FIRST="$OUT"
check "  recorded, at its new address" \
  "$(remote_field shop step):$(remote_field shop address):$(remote_field shop restore)" "done:192.0.2.31:"
check "  restored once" "$(restores)" 1
check "  the data is that of the backup" "$(cat "$NEW/state/restored_data")" "PGDMP PLAINDATA of $ONE"
check "  and .env too, byte for byte" "$(sum "$NEW/opt/.env")" "$(sum "$ONE/opt/.env")"
check "  no question of mail, whose settings are those of the backup" \
  "$(grep -c 'Resend API key' <<<"$OUT" || true):$(grep -c -e '^RESEND_API_KEY' "$NEW/state/first_env" || true)" 0:0
contains "  installed with a provisional key" "$(cat "$NEW/state/first_env")" "OPENROUTER_API_KEY='provisional-until-restore'"
lacks "  which .env does not hold any more" "$(cat "$NEW/opt/.env")" "provisional"
provisional="$(sed -n "s/^TEJENTE_ADMIN_PASSWORD='\(.*\)'\$/\1/p" "$NEW/state/first_env")"
check "  with a random password of its own" "${#provisional}:$([ "$provisional" != "$(password_of "$ONE")" ] && echo other)" 32:other
lacks "  never shown" "$FIRST" "$provisional"
lacks "  nor that of the backup" "$FIRST" "$(password_of "$ONE")"
lacks "  nor put in an argument" "$(cat "$ARGV" "$NEW/argv")" "$provisional"
contains "  saying that they are those of the backup" "$FIRST" "are those of the backup"
contains "  and what two at once does" "$FIRST" "mails and notices are sent twice"
contains "  with the date of the backup before asking" "$FIRST" "what was written after it is lost"
check "  the recovery key is the same" "$(sum "$F/instances/shop/recovery.age")" "$key_was"
check "  nothing decrypted nor provisional is left on the server" "$(clean_server_of "$NEW")" 0
nothing_left_here "a restore"
check "  its nightly backups, in the same place for the same key" \
  "$(grep -c "PREFIX='copies/shop'" "$NEW/opt/backup.conf"):$(grep -c "RECIPIENT='$RECIPIENT'" "$NEW/opt/backup.conf")" 2:1
check "  and the first made" "$(grep -c '^tejente backup-run' "$NEW/state/calls")" 1
run c "$F" '' verify shop
check "  which verify opens" "$STATUS" 0
run c "$F" '' create shop
contains "created: nothing to do" "$OUT" "nothing to do"
from latest "$GONE"
contains "it is never restored over an instance that answers" "$OUT" "still answers"
check "  once" "$STATUS:$(restores)" 1:1

echo "== a new domain"
lost three 192.0.2.32
echo 192.0.2.32 >"$NEW/state/dns4_new.example.org"
from latest "$(restore_answers 192.0.2.32 new.example.org)"
check "restored" "$STATUS:$(field_of shop domain)" 0:new.example.org
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  changed with tejente config set" "$(cat "$NEW/state/calls")" "tejente config set TEJENTE_PUBLIC_URL https://new.example.org"
contains "  and applied" "$(cat "$NEW/state/calls")" "tejente restart"
contains "  .env has it" "$(cat "$NEW/opt/.env")" "TEJENTE_PUBLIC_URL='https://new.example.org'"
contains "  saying what is not changed" "$OUT" "Not changed by this"

echo "== stopped at any moment, and run again"
echo "== a clone that carries Tejente is not restored on"
lost cloned 192.0.2.61
cp "$ONE/state/hostkey" "$ONE/state/hostkey.pub" "$NEW/state/"
mkdir -p "$NEW/opt" "$NEW/etc/ssh"
cp "$NEW/state/hostkey" "$NEW/etc/ssh/ssh_host_ed25519_key"
cp "$NEW/state/hostkey.pub" "$NEW/etc/ssh/ssh_host_ed25519_key.pub"
cp "$ONE/opt/.env" "$NEW/opt/.env"
cp "$ONE/etc/tejente-fleet-instance" "$NEW/etc/tejente-fleet-instance"
touch "$NEW/state/keys"
before="$(world)"
# the key of this computer does not enter it: yes to prepare it
from latest "$(restore_answers 192.0.2.61; printf 'y\ny\n')"
check "FL10 create --from-backup on it stops" "$STATUS:$([ "$(world)" = "$before" ] && echo same)" 1:same
contains "  saying that it holds the other one" "$OUT" "holds the Tejente and the data of shop"
contains "  and how to remove it" "$OUT" "sudo docker compose -p tejente-prod down --volumes"
lacks "  and not that it is ready" "$OUT" "is ready"

# stopped <name> <address>: a restore that was stopped by what the caller set on $NEW before `from`
lost a1 192.0.2.41
touch "$NEW/state/fail_start"
from latest "$(restore_answers 192.0.2.41)"
not_usable
check "an installation that fails leaves it marked" "$(field_of shop restore)" pending
run c "$F" '' create shop
check "  create says that it is not usable, and does nothing" "$STATUS:$(restores)" 1:0
contains "  and how to go on" "$OUT" "create shop --from-backup latest"
lacks "  with no password shown" "$OUT" "Password"
run c "$F" '' list
contains "  list says it too" "$OUT" "shop is not usable yet"
rm "$NEW/state/fail_start"
finishes "after an installation that failed"
lost a2 192.0.2.42
echo before >"$NEW/state/cut_restore-state"
from latest "$(restore_answers 192.0.2.42)"
not_usable
rm "$NEW/state/cut_restore-state"
finishes "between the installation and the restore"
lost a3 192.0.2.43
echo half >"$NEW/state/cut_restore"
from latest "$(restore_answers 192.0.2.43)"
not_usable
check "a connection lost while the file is sent: nothing decrypted stays" "$(clean_server_of "$NEW"):$(restores)" 0:0
rm "$NEW/state/cut_restore"
finishes "a file cut on its way"
lost a4 192.0.2.44
touch "$NEW/state/fail_restore"
from latest "$(restore_answers 192.0.2.44)"
not_usable
check "a restore that is cut leaves restore.unfinished" "$([ -f "$NEW/opt/restore.unfinished" ] && echo there)" there
check "  and nothing decrypted" "$(find "$NEW/opt" -name '.fleet-restore.*' | wc -l | tr -d ' ')" 0
rm "$NEW/state/fail_restore"
finishes "a restore that was cut"
lost a5 192.0.2.45
echo after >"$NEW/state/cut_restore"
from latest "$(restore_answers 192.0.2.45)"
check "cut after the restore and before the record" "$([ "$STATUS" != 0 ] && echo failed):$(restores):$(field_of shop restore)" failed:1:pending
rm "$NEW/state/cut_restore"
finishes "after the restore, it is not restored again"
lost a6 192.0.2.46
rm "$NEW/state/systemd"
from latest "$(restore_answers 192.0.2.46)"
check "stopped before the backups" "$([ "$STATUS" != 0 ] && echo failed):$(restores):$(field_of shop restore)" failed:1:restored
touch "$NEW/state/systemd"
run c "$F" 'y
.' create shop
check "  plain create ends it" "$STATUS:$(restores):$(field_of shop step):$(field_of shop restore)" 0:1:done:
[ "$STATUS" = 0 ] || echo "$OUT"
lost a7 192.0.2.47
echo before >"$NEW/state/cut_restore"
from latest "$(restore_answers 192.0.2.47)"
rm "$NEW/state/cut_restore"
sed -i "s/^OPENROUTER_API_KEY=.*/OPENROUTER_API_KEY='sk-or-in-use'/" "$NEW/opt/.env"
from latest "$(again)"
check "an installation that somebody uses is not restored over" "$([ "$STATUS" != 0 ] && echo refused):$(restores)" refused:0
contains "  saying so" "$OUT" "nothing was restored over it"
lost a8 192.0.2.48
touch "$NEW/state/fail_start"
from latest "$(restore_answers 192.0.2.48)"
rm "$NEW/state/fail_start" "$ONE/state/down"
from latest "$(again)"
check "the old server came back between two runs: it stops" "$([ "$STATUS" != 0 ] && echo stopped):$(restores)" stopped:0
contains "  saying so" "$OUT" "still answers"

fi

# the second half of the restores, apart so that neither is much longer than the other parts
if [ "$PART" = rebuild ]; then
echo "== a signal while it restores"
for signal in INT TERM HUP QUIT; do
  lost "s$signal" "192.0.2.$((60 + ${#signal}))"
  address="192.0.2.$((60 + ${#signal}))"
  touch "$NEW/state/slow_restore"
  environment c
  OUT="$(cd "$F" && restore_answers "$address" | timeout 120 python3 -I "$FLEET_DIR/interrupt.py" "$signal" \
    "$NEW/state/in_restore" env -i "${E[@]}" "${EXTRA[@]}" "${SHELL_WORDS[@]}" "$USE_SCRIPT" create shop --from-backup latest 2>&1)" || true
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
  rm -f "$NEW/state/in_restore.output" "$NEW/state/slow_restore"
  check "$signal: it stops" "$([ "$(sed -n 's/^exit //p' <<<"$OUT" | tail -n 1)" != 0 ] && echo stopped)" stopped
  nothing_left_here "$signal"
  # what runs on the server goes on without the computer, and then removes what it was given
  for _ in $(seq 100); do [ "$(find "$NEW/opt" -name ".fleet-restore.*" | wc -l | tr -d " ")" != 0 ] || break; sleep 0.1; done
  check "  nothing decrypted stays on the server" "$(find "$NEW/opt" -name '.fleet-restore.*' | wc -l | tr -d ' ')" 0
  rm -f "$NEW/state/in_restore"
  finishes "after $signal"
done

echo "== an archived instance, with the first destination down"
lost four 192.0.2.33
rm "$ONE/state/down"
run c "$F" "$(printf '%s\n' y shop)
." destroy shop
check "destroyed" "$STATUS" 0
touch "$ONE/state/down"
echo backups >"$CLOUD/bucket_down"
touch "$NEW/state/fail_start"
from latest "$(restore_answers 192.0.2.33)"
check "a failure does not lose what is archived" \
  "$([ -f "$F/archived/shop/recovery.age" ] && [ -f "$F/archived/shop/instance.json" ] && echo kept)" kept
rm "$NEW/state/fail_start"
finishes "from the archive and the second destination"
contains "  saying that the first did not answer" "$OUT" "destination 1"
check "  and it is in instances/ alone" "$([ -e "$F/archived/shop" ] || echo gone):$([ -f "$F/instances/shop/recovery.age" ] && echo there)" gone:there
check "  in the remote too" "$(git -C "$FB" ls-tree -r --name-only main | grep -c '^archived/shop' || true)" 0

echo "== restored and not finished: no other backup is taken (S2), and destroy says how to end (S3)"
lost b1 192.0.2.51
rm "$NEW/state/systemd"
from latest "$(restore_answers 192.0.2.51)"
check "restored, and the backups are not set" "$(restores):$(field_of shop restore)" 1:restored
cp "$ONE/opt/.env" "$WORK/mk_env"
mkbackup "$WORK/another.age" "$RECIPIENT" v9.9.9 "$(iso '-1 hour')"
before="$(world)"
for given in "$WORK/another.age" latest; do
  from "$given" y
  check "--from-backup ${given##*/} is refused, changing nothing" "$STATUS:$([ "$(world)" = "$before" ] && echo same)" 1:same
  contains "  saying how to finish" "$OUT" "'tejente-fleet create shop'"
done
run c "$F" y destroy shop
check "destroy of one restored and not finished removes nothing" "$STATUS:$([ "$(world)" = "$before" ] && echo same)" 1:same
contains "  pointing first to create" "$OUT" "'tejente-fleet create shop' finishes it"
contains "  and what --without-backup loses" "$OUT" "loses what was written"
run c "$F" "$(printf '%s\n' no)" destroy shop --without-backup
contains "--without-backup says it too before it is confirmed" "$OUT" "loses what was written since"

lost b2 192.0.2.52
echo after >"$NEW/state/cut_restore"
from latest "$(restore_answers 192.0.2.52)"
rm "$NEW/state/cut_restore"
from "$WORK/another.age" "$(again)"
check "restored and not recorded, given another file: it is not said to be used" \
  "$([ "$STATUS" != 0 ] && echo failed):$(restores):$(field_of shop restore)" failed:1:restored
contains "  saying so" "$OUT" "was not used"
run c "$F" y create shop
check "  and create ends it" "$STATUS:$(restores):$(field_of shop step)" 0:1:done
rm "$WORK/mk_env"

echo "== restored on another account, not finished and then forgotten (S1)"
lost s0 192.0.2.50
run c "$F" "$(printf '%s\n' spare server example.org "$SSH_KEY" '' ''; echo .)" init
check "a second account" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
cp -a "$F/accounts/spare.json" "$WORK/spare.json"
rm -rf "${WORK:?}/saved/fleet" "${WORK:?}/saved/remote"
cp -a "$F" "$WORK/saved/fleet"
cp -a "$FB" "$WORK/saved/remote"
lost b3 192.0.2.53
FAILED="$NEW"
touch "$NEW/state/fail_start"
from latest "$(printf '%s\n' "$GONE" spare 192.0.2.53 root '' y y)"
check "not finished, on the other account" "$(field_of shop restore):$(field_of shop account)" pending:spare
[ "$(field_of shop restore)" = pending ] || echo "$OUT"
run c "$F" y forget shop
check "forgotten" "$STATUS:$([ -f "$F/archived/shop/instance.json" ] && echo archived)" 0:archived
run c "$F" '' verify shop
check "verify looks in the account it came from" "$STATUS" 0
contains "  in its destinations" "$OUT" "backups/copies/shop): ok:"
rm "$FAILED/state/fail_start"
another b4 192.0.2.54
rm "$ONE/state/down"
before="$(world)"
from latest "$(printf '%s\n' "$GONE" "$GONE" own 192.0.2.54 root '' hetzner backblaze backblaze y y)"
check "the first server came back: it is still looked at" "$STATUS:$([ "$(world)" = "$before" ] && echo same)" 1:same
contains "  and refused" "$OUT" "at 192.0.2.10 still answers"
touch "$ONE/state/down"
from latest "$(printf '%s\n' "$GONE" "$GONE" own 192.0.2.54 root '' hetzner backblaze backblaze y y)"
check "the server of the run that did not finish is looked at too" "$STATUS:$([ "$(world)" = "$before" ] && echo same)" 1:same
contains "  and refused" "$OUT" "192.0.2.53 still answers"
touch "$FAILED/state/down"
from latest "$(printf '%s\n' "$GONE" "$GONE" own 192.0.2.54 root '' hetzner backblaze backblaze y y)"
check "with both gone, restored from the first account" "$STATUS:$(restores):$(field_of shop step)" 0:1:done
[ "$STATUS" = 0 ] || echo "$OUT"

echo "== a droplet that is lost"
new_cloud drops
mkdir "$CLOUD/store"
new_fleet_of_droplets d
new_droplet_server r1 shop.example.org
FIRSTS="$S"
echo "$CLOUD/store" >"$S/state/store"
cloud_run d "$(droplet_answers '')" create shop
check "a droplet with its backups" "$STATUS:$(field_of shop step)" 0:done
[ "$STATUS" = 0 ] || echo "$OUT"
touch "$FIRSTS/state/down"
cloud_run d '' create shop --from-backup latest
check "with the droplet still there, nothing changes" "$STATUS:$(droplets):$(field_of shop restore)" 1:1:null
contains "  naming it" "$OUT" "is still there"
mv "$CLOUD"/droplets/* "$CLOUD/gone/"
touch "$CLOUD/outage"
cloud_run d '' create shop --from-backup latest
check "with an API that does not answer, nothing changes" "$STATUS:$(droplets):$(field_of shop restore)" 1:0:null
rm "$CLOUD/outage"
new_droplet_server r2 shop.example.org
NEW="$S"
echo "$CLOUD/store" >"$S/state/store"
cloud_run d "$(printf '%s\n' '' backblaze n)" create shop --from-backup latest
check "a no creates nothing" "$STATUS:$(droplets):$(field_of shop restore)" 0:0:null
cloud_run d "$(printf '%s\n' '' backblaze y y)" create shop --from-backup latest
check "restored on a new droplet, one" "$STATUS:$(droplets):$(restores):$(field_of shop step)" 0:1:1:done
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  with the price" "$OUT" "USD a month"
lacks "  and no confirmation asked, as DigitalOcean shows that it is gone" "$OUT" "$GONE"
check "  the address is kept and leads to it" "$(field_of shop address):$(jq -r .droplet_id "$CLOUD/ips/$IP")" \
  "$IP:$(ls "$CLOUD/droplets")"

echo "== a droplet destroyed, forgotten or archived anyway, and restored (B1)"
new_cloud again
mkdir "$CLOUD/store"
F="$WORK/e/fleet" FB="$WORK/e.git"
computer e
git init -q --bare "$FB"
git clone -q "$FB" "$F" 2>/dev/null
run e "$F" "$(printf '%s\n' cloud digitalocean fra1 "$SERVER_TOKEN" example.org "$SSH_KEY" '' \
  backups https://s3.example.org eu-central /copies/ "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" \
  second https://s3.example.net '' /copies/ "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" '' \
  '' '' '' "$DNS_TOKEN"; echo .)" init
check "an account of DigitalOcean with two destinations" "$STATUS" 0
# drop <name>: a clean server behind the address, and the one before it gone
drop() {
  new_droplet_server "$1" shop.example.org
  [ -z "${NEW:-}" ] || touch "$NEW/state/down"
  NEW="$S"
  echo "$CLOUD/store" >"$S/state/store"
}
NEW=""
drop e1
cloud_run e "$(printf '%s\n' '' "$EMAIL" "$OR_KEY" '' backblaze backblaze y y yes)" create shop
check "a droplet" "$STATUS:$(field_of shop step):$(droplets)" 0:done:1
[ "$STATUS" = 0 ] || echo "$OUT"
cloud_run e "$(printf '%s\n' y shop)" destroy shop
check "destroyed" "$STATUS:$(droplets):$(jq -r .step "$F/archived/shop/instance.json")" 0:0:destroying
# restored <name of the server> <what> [the answers]
rebuilt() {
  drop "$1"
  cloud_run e "${3:-$(printf '%s\n' '' backblaze backblaze y y)}" create shop --from-backup latest
  check "$2: restored, with exactly one droplet" "$STATUS:$(droplets):$(restores):$(field_of shop step)" 0:1:1:done
  [ "$STATUS" = 0 ] || echo "$OUT"
  check "  and no longer archived" "$([ -e "$F/archived/shop" ] || echo gone)" gone
}
echo backups >"$CLOUD/bucket_down"
rebuilt e2 "after destroy, with the first destination down"
contains "  saying that the first did not answer" "$OUT" "destination 1"
rm "$CLOUD/bucket_down"
cloud_run e y forget shop
drop e3
cloud_run e '' create shop --from-backup latest
check "forgotten, with its droplet running: refused" "$STATUS:$(droplets)" 1:1
contains "  naming it" "$OUT" "is still there"
mv "$CLOUD"/droplets/* "$CLOUD/gone/"
rebuilt e4 "after forget"
mv "$CLOUD"/droplets/* "$CLOUD/gone/"
cloud_run e "$(printf '%s\n' 'without backup' shop 'archive anyway')" destroy shop --without-backup
check "archived anyway" "$STATUS:$([ -f "$F/archived/shop/instance.json" ] && echo archived)" 0:archived
[ "$STATUS" = 0 ] || echo "$OUT"
rebuilt e5 "after 'archive anyway'"

echo "== a droplet that costs money is said when a resumed restore fails"
cloud_run e "$(printf '%s\n' y shop)" destroy shop
drop e6
touch "$NEW/state/fail_start"
cloud_run e "$(printf '%s\n' '' backblaze backblaze y y)" create shop --from-backup latest
check "not finished" "$(field_of shop restore)" pending
cloud_run e y create shop --from-backup latest
contains "  run again and failing again, the droplet is still said to cost money" "$OUT" "costs money"
rm "$NEW/state/fail_start"
cloud_run e y create shop --from-backup latest
check "  and then it ends" "$STATUS:$(field_of shop step):$(droplets)" 0:done:1

echo "== from the archive onto another account: the states are kept (S4)"
run e "$F" "$(printf '%s\n' own server example.org "$SSH_KEY" '' \
  backups https://s3.example.org eu-central /copies/ "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" ''; echo .)" init
check "an account of servers of one's own" "$STATUS" 0
cloud_run e y forget shop
mv "$CLOUD"/droplets/* "$CLOUD/gone/"
touch "$NEW/state/down"
kept_server="$(sum "$F/archived/shop/server.tfstate")" kept_dns="$(sum "$F/archived/shop/dns.tfstate")"
another e7 192.0.2.57
cloud_run e "$(printf '%s\n' own 192.0.2.57 root '' hetzner backblaze y y)" create shop --from-backup latest
check "restored on a server of one's own" "$STATUS:$(field_of shop step):$(field_of shop account)" 0:done:own
[ "$STATUS" = 0 ] || echo "$OUT"
check "  the states of DigitalOcean are kept as they were" \
  "$(sum "$F/archived/shop/server.cloud.tfstate" 2>/dev/null):$(sum "$F/archived/shop/dns.cloud.tfstate" 2>/dev/null)" \
  "$kept_server:$kept_dns"
check "  in the remote too" "$(git -C "$FB" ls-tree -r --name-only main | grep '^archived/' | paste -sd' ')" \
  "archived/shop/dns.cloud.tfstate archived/shop/server.cloud.tfstate"
contains "  saying where" "$OUT" "archived/shop/server.cloud.tfstate"
USE_SCRIPT="$CLOUD_CMD/tejente-fleet"
fi

# ── the real OpenTofu and provider, against a stand-in of the API (tofu_test.sh) ────────────────

if [ "$PART" = real ]; then
# shellcheck source-path=SCRIPTDIR source=cloud_stubs.sh
. "$FLEET_DIR/cloud_stubs.sh"
SECRETS+=("$SERVER_TOKEN" "$DNS_TOKEN")
# the real `curl` and `tofu`; only the store is a stand-in
mkdir "$WORK/real_path"
shim "$WORK/real_path" curl
shim "$WORK/real_path" setsid
[ -e "$WORK/real_path/setsid" ] || shim "$WORK/real_path" perl
cp "${FLEET_TEST_TOFU:?}" "$CLOUD_CACHE/tejente-fleet/bin/tofu-$(pin_of TOFU_VERSION)-$HOST_OS-$HOST_ARCH"
pin "TOFU_${UPPER_OS}_${UPPER_ARCH}_BINARY_SHA256" "$FLEET_TEST_TOFU"
new_cloud real
python3 -I "$FLEET_DIR/fake_digitalocean.py" "$CLOUD" "$SERVER_TOKEN" "$DNS_TOKEN" >"$WORK/api.log" 2>&1 &
API_PID=$!
APIS=("$API_PID")
trap 'kill "${APIS[@]}" 2>/dev/null; rm -rf "${OWN:?}"' EXIT
# waits for the stand-in of $CLOUD, and points the command at it
another_api() {
  for _ in $(seq 100); do
    [ ! -f "$CLOUD/port" ] || break
    sleep 0.1
  done
  API="http://127.0.0.1:$(cat "$CLOUD/port")"
  [ -z "${EXTRA[1]:-}" ] || EXTRA[1]="TEJENTE_FLEET_DIGITALOCEAN_API=$API"
}
EXTRA=()
another_api
USE_SCRIPT="$CLOUD_CMD/tejente-fleet" CACHE="$CLOUD_CACHE" WITH_PATH="$WORK/real_path:$SSH_BIN"
# a proxy that answers nothing: whatever is not the stand-in cannot be reached
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_DIGITALOCEAN_API="$API" TEJENTE_FLEET_SSH_WAIT_SECONDS=0
  HTTPS_PROXY=http://127.0.0.1:1 HTTP_PROXY=http://127.0.0.1:1 https_proxy=http://127.0.0.1:1
  http_proxy=http://127.0.0.1:1 NO_PROXY=127.0.0.1 no_proxy=127.0.0.1)
stand_in_off() { local file; for file in "$@"; do mv "${file:?}" "${CLOUD:?}/gone/$(basename "$file").$RANDOM"; done; }
# the provider comes from the mirror that OpenTofu looks for in the home of the user
provided() { # <computer>
  mkdir -p "$WORK/$1/home/.terraform.d"
  cp -R "${FLEET_TEST_PROVIDERS:?}" "$WORK/$1/home/.terraform.d/plugins"
}
real_run() { run real "$F" "$1
." "${@:2}"; }

echo "== create, with the real OpenTofu"
new_fleet_of_droplets real
provided real
new_droplet_server r1 shop.example.org
ONE="$S"
real_run "$(droplet_answers '')" create shop
check "create ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  the plan has exactly these" "$(grep -E '^  (create|update|delete) ' <<<"$OUT" | sort | paste -sd,)" \
  "  create digitalocean_droplet.server,  create digitalocean_firewall.server,  create digitalocean_reserved_ip.server"
check "  one droplet, reserved IP, firewall and record" \
  "$(many droplets):$(many ips):$(many firewalls):$(many records)" 1:1:1:1
check "  the droplet: name, size, image, tags, monitoring and backups" \
  "$(jq -r '[.name, .size, .image, (.tags | sort | join("+")), .monitoring, .backups] | join(" ")' "$CLOUD"/created/*)" \
  "shop s-2vcpu-4gb ubuntu-24-04-x64 shop+tejente-fleet true true"
check "  the firewall" "$(jq -r '[.inbound_rules[] | "\(.protocol)/\(.ports)/\(.sources.addresses | sort | join("+"))"]
  | sort | join(" ")' "$CLOUD"/firewalls/*)" \
  "tcp/22/0.0.0.0/0+::/0 tcp/443/0.0.0.0/0+::/0 tcp/80/0.0.0.0/0+::/0 udp/443/0.0.0.0/0+::/0"
check "  the record" "$(jq -r '"\(.type) \(.fqdn) \(.data)"' "$CLOUD"/records/*)" "A shop.example.org $IP"
check "  both states pushed, encrypted" "$(states shop)" "server dns"
check "  the state as the real OpenTofu encrypts it" \
  "$(jq -r 'keys | join(" ")' "$F/instances/shop/server.tfstate")" "encrypted_data encryption_version lineage meta serial"
lacks "  with nothing of it in the clear" "$(cat "$F"/instances/shop/*.tfstate)" digitalocean_
secret_values=("$SERVER_TOKEN" "$DNS_TOKEN" "$OR_KEY" "$(password_of "$ONE")")
found=""
for secret in "${secret_values[@]}"; do
  for where in "$CLOUD"/created "$F/instances"; do
    ! grep -rqF -- "$secret" "$where" || found="$found ${where##*/}"
  done
done
check "  no token, key nor password in the states or the user data" "$found" ""
check "  each token reached the API only for its own calls" \
  "$(grep -v -e '^[A-Z]* /v2/domains.* dns$' "$CLOUD/requests" | grep -c -v ' server$' || true):$(grep '/v2/domains' "$CLOUD/requests" | grep -c -v ' dns$' || true)" 0:0
check "  the stand-in was asked nothing it does not know" "$([ -e "$CLOUD/unknown" ] && cat "$CLOUD/unknown" || echo none)" none
# no plain state or plan stays on disk: none of the computer, temporary files and cache included
check "  no plain state or plan is left on the computer" \
  "$(grep -rlE '"(prior_state|resource_changes)"|"type": *"digitalocean_(droplet|record)"' "$WORK/real" "$WORK"/tmp.* 2>/dev/null |
    grep -vc '/plugins/' || true)" 0

echo "== the plan of the server that exists"
# plan_of_shop <code to change the variables>: what the guard says of the real plan, and its changes
plan_of_shop() {
  lib real "$F" "SELF_DIRECTORY='$CLOUD_CMD'; name=shop account=cloud; open_fleet; do_api_address
SIZE=s-2vcpu-4gb REGION=fra1; server_variables; $1
tofu_prepare server \"\$VARIABLES\"; tofu_plan server server create || exit 3
printf 'guard:%s\n' \"\$(plan_problem create server shop '' '' '')\"; plan_changes
cp \"\$SCRATCH/tofu/server/plan.bin\" '$WORK/plan.bin'"
}
plan_of_shop ':'
check "nothing to change" "$STATUS:$OUT" "0:guard:"
check "  the plan file is encrypted" "$(jq -r 'has("encrypted_data") and (has("planned_values") | not)' "$WORK/plan.bin")" true
lacks "  with no token in it" "$(cat "$WORK/plan.bin")" "$SERVER_TOKEN"
plan_of_shop 'VARIABLES="$(printf "%s" "$VARIABLES" | jq -c ".ssh_keys = [\"00:11:22:33:44:55:66:77:88:99:aa:bb:cc:dd:ee:ff\"]")"'
check "other SSH keys plan nothing on the droplet" "$STATUS:$OUT" "0:guard:"
plan_of_shop 'VARIABLES="$(printf "%s" "$VARIABLES" | jq -c ".image = \"ubuntu-26-04-x64\" | .user_data = \"#cloud-config\"")"'
check "  nor another image or user data" "$STATUS:$OUT" "0:guard:"
plan_of_shop 'VARIABLES="$(printf "%s" "$VARIABLES" | jq -c ".region = \"ams3\"")"'
contains "another region would replace it, and is refused" "$OUT" "guard:it would"
contains "  by the guard" "$OUT" "delete and create digitalocean_droplet.server"
# what `create --from-backup` plans for a droplet that is lost
mkdir "$WORK/lost"
mv "${CLOUD:?}"/droplets/* "$WORK/lost/"
plan_of_shop ':'
contains "a droplet that is gone is made again" "$OUT" "create digitalocean_droplet.server"
check "  which the guard lets pass" "$STATUS:$(head -n 1 <<<"$OUT")" "0:guard:"
contains "  its reserved IP kept, and moved to it" "$OUT" "update digitalocean_reserved_ip.server"
lacks "  nothing else replaced nor removed" "$OUT" delete
mv "$WORK/lost"/* "$CLOUD/droplets/"

echo "== what the states and the plan hold, read with the passphrase"
lib real "$F" "SELF_DIRECTORY='$CLOUD_CMD'; name=shop account=cloud; open_fleet; do_api_address
DOMAIN=shop.example.org SIZE=s-2vcpu-4gb REGION=fra1
server_variables; tofu_prepare server \"\$VARIABLES\"; tofu_run server none show -json >'$WORK/server.state.json' || exit 3
dns_zone; dns_variables $IP; tofu_prepare dns \"\$VARIABLES\"; tofu_run dns none show -json >'$WORK/dns.state.json' || exit 3
tofu_plan server server destroy || exit 3; printf '%s' \"\$PLAN\" >'$WORK/plan.json'"
check "read with it" "$STATUS" 0
contains "  the state of the server has its droplet" "$(cat "$WORK/server.state.json")" digitalocean_droplet
contains "  that of the DNS its record" "$(cat "$WORK/dns.state.json")" digitalocean_record
contains "  and the plan the droplet" "$(cat "$WORK/plan.json")" digitalocean_droplet
found=""
for secret in "${secret_values[@]}"; do
  ! grep -qF -- "$secret" "$WORK/server.state.json" "$WORK/dns.state.json" "$WORK/plan.json" || found=yes
done
check "  none has a token, the OpenRouter key or the password" "${#secret_values[@]}:${#secret_values[3]}:$found" 4:32:
rm -f "${WORK:?}"/server.state.json "${WORK:?}"/dns.state.json "${WORK:?}"/plan.json

echo "== without the passphrase"
mkdir "$WORK/blind"
cp "$CLOUD_CMD/digitalocean/server/main.tf" "$CLOUD_CMD/digitalocean/server/.terraform.lock.hcl" "$WORK/blind/"
cp "$F/instances/shop/server.tfstate" "$WORK/blind/terraform.tfstate"
wrong="$(printf '%s\n' 'key_provider "pbkdf2" "fleet" {' 'passphrase = "0000000000000000000000000000000000000000"' '}' \
  'method "aes_gcm" "fleet" {' 'keys = key_provider.pbkdf2.fleet' '}' \
  'state {' 'method = method.aes_gcm.fleet' '}' 'plan {' 'method = method.aes_gcm.fleet' '}')"
blind() { # <state or plan file>
  (cd "$WORK/blind" && env -i PATH=/usr/bin:/bin HOME="$WORK/real/home" TF_CLI_CONFIG_FILE=/dev/null \
    TF_ENCRYPTION="$wrong" "$FLEET_TEST_TOFU" show -no-color "$@" 2>&1 </dev/null) || true
}
(cd "$WORK/blind" && env -i PATH=/usr/bin:/bin HOME="$WORK/real/home" TF_CLI_CONFIG_FILE=/dev/null \
  TF_ENCRYPTION="$wrong" "$FLEET_TEST_TOFU" init -backend=false -input=false -no-color >/dev/null 2>&1 </dev/null) || true
contains "the state cannot be read" "$(blind terraform.tfstate)" "decryption failed"
contains "  nor the plan" "$(blind "$WORK/plan.bin")" "decryption failed"

echo "== a signal while the real OpenTofu makes a droplet"
for signal in INT HUP; do
  new_cloud "signal_$signal"
  python3 -I "$FLEET_DIR/fake_digitalocean.py" "$CLOUD" "$SERVER_TOKEN" "$DNS_TOKEN" >>"$WORK/api.log" 2>&1 &
  APIS+=($!)
  another_api
  new_fleet_of_droplets "s$signal"
  provided "s$signal"
  new_droplet_server "rs$signal" shop.example.org
  : >"$CLOUD/slow"
  environment "s$signal"
  OUT="$(cd "$F" && printf '%s\n' "$(droplet_answers '')" | timeout 200 python3 -I "$FLEET_DIR/interrupt.py" "$signal" \
    "$CLOUD/in_apply" env -i "${E[@]}" "${EXTRA[@]}" "${SHELL_WORDS[@]}" "$USE_SCRIPT" create shop 2>&1)" || true
  stand_in_off "$CLOUD/slow"
  check "$signal: OpenTofu ends and its state has all, pushed" \
    "$(many droplets):$(many ips):$(many firewalls):$(states shop)" 1:1:1:server
  [ "$signal" = HUP ] || contains "  saying that it costs money" "$OUT" "costs money"
  run "s$signal" "$F" "$(printf '%s\n' "$OR_KEY" '' backblaze y yes)
." create shop
  check "  and the next run goes on with the same droplet" "$STATUS:$(many droplets):$(field_of shop step)" 0:1:done
  [ "$STATUS" = 0 ] || echo "$OUT"
done

echo "== a droplet that the real provider could not make"
new_cloud tainted
python3 -I "$FLEET_DIR/fake_digitalocean.py" "$CLOUD" "$SERVER_TOKEN" "$DNS_TOKEN" >>"$WORK/api.log" 2>&1 &
APIS+=($!)
another_api
new_fleet_of_droplets t
provided t
new_droplet_server rt shop.example.org
: >"$CLOUD/fail_droplet"
run t "$F" "$(droplet_answers '')
." create shop
check "it fails with the droplet made" "$STATUS:$(many droplets)" 1:1
contains "  saying that it costs money" "$OUT" "costs money"
stand_in_off "$CLOUD/fail_droplet"
run t "$F" "$(printf '%s\n' "$OR_KEY" '' backblaze y y yes)
." create shop
contains "the next run says that it was not made well" "$OUT" "not made well"
check "  and replaces nothing" "$(many droplets):$([ "$STATUS" != 0 ] && echo refused)" 1:refused
run t "$F" "$(printf '%s\n' shop)
." destroy shop
check "destroy removes it" "$STATUS:$(many droplets)" 0:0
[ "$STATUS" = 0 ] || echo "$OUT"

CLOUD="$WORK/clouds/real" F="$WORK/real/fleet" FB="$WORK/real.git" S="$ONE"
# the reserved address leads to the server of the first instance again
echo "$ONE" >"$HOSTS/${IP}_22"
echo "$CLOUD" >"$WORK/cloud_now"
API="http://127.0.0.1:$(cat "$CLOUD/port")"
EXTRA[1]="TEJENTE_FLEET_DIGITALOCEAN_API=$API"
echo "== destroy, with the real OpenTofu"
real_run "$(printf '%s\n' y shop)" destroy shop
check "destroy ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  nothing is left" "$(many droplets):$(many ips):$(many firewalls):$(many records)" 0:0:0:0
check "  and the record is archived with its recovery key" \
  "$([ -f "$F/archived/shop/recovery.age" ] && [ ! -e "$F/instances/shop" ] && echo archived)" archived
check "  the stand-in was asked nothing it does not know" "$([ -e "$CLOUD/unknown" ] && cat "$CLOUD/unknown" || echo none)" none
CLOUD="$WORK/clouds/signal_HUP" F="$WORK/sHUP/fleet" FB="$WORK/sHUP.git"
echo "$CLOUD" >"$WORK/cloud_now"
EXTRA[1]="TEJENTE_FLEET_DIGITALOCEAN_API=http://127.0.0.1:$(cat "$CLOUD/port")"
echo "== a droplet removed by hand, as the real provider sees it"
hup_run() { run sHUP "$F" "$1
." "${@:2}"; }
droplet="$(ls "$CLOUD/droplets")"
mv "$CLOUD/droplets/$droplet" "$CLOUD/gone/by_hand"
hup_run "$(printf '%s\n' 'without backup' shop)" destroy shop --without-backup
check "it asks once more, and archives nothing" "$STATUS:$([ -f "$F/instances/shop/instance.json" ] && echo kept)" 1:kept
contains "  saying what the plan does not remove" "$OUT" "does not remove both"
hup_run "$(printf '%s\n' 'without backup' shop 'archive anyway')" destroy shop --without-backup
check "with that confirmation the address and firewall it left are removed" \
  "$STATUS:$(many ips):$(many firewalls)" 0:0:0
[ "$STATUS" = 0 ] || echo "$OUT"

USE_SCRIPT="$SCRIPT" CACHE="" WITH_PATH="" EXTRA=()
fi

# ── the test with a real droplet, against the stand-ins (SPRINT-174) ────────────────────────────

if [ "$PART" = droplet ]; then
echo "== droplet_test.sh, against the stand-ins"
NAME=fleet-test-0001
DT_FLEET="$WORK/dt_fleet"
printf '#!/bin/sh\nexec %s "%s" "$@"\n' "${SHELL_WORDS[*]}" "$CLOUD_CMD/tejente-fleet" >"$DT_FLEET"
chmod +x "$DT_FLEET"
BASH_BIN="$(command -v bash)"
computer dt
# a cloud of its own with a server for the instance, and a store
new_test_cloud() { # <name>
  new_cloud "$1"
  new_droplet_server "$1" "$NAME.example.org"
  mkdir -p "$CLOUD/store"
  echo "$CLOUD/store" >"$S/state/store"
  RUNS="$WORK/runs_$1"
}
# droplet_env: sets E to what droplet_test.sh gets
droplet_env() {
  E=(PATH="$CLOUD_BIN/path:$SSH_BIN:$BIN" HOME="$WORK/dt/home" TMPDIR="$WORK" GIT_CONFIG_SYSTEM=/dev/null
    GIT_CONFIG_GLOBAL="$WORK/dt/home/.gitconfig" GIT_TERMINAL_PROMPT=0 TEJENTE_FLEET_DIGITALOCEAN_API="$CLOUD_API"
    TEJENTE_FLEET_SSH_WAIT_SECONDS=0 DROPLET_TEST_DIR="$RUNS" DROPLET_TEST_FLEET="$DT_FLEET"
    DROPLET_TEST_CACHE="$CLOUD_CACHE" DROPLET_TEST_RELEASE="$RELEASE" DROPLET_TEST_NAME="$NAME"
    DROPLET_TEST_CERTIFICATE_TRIES=1 DROPLET_TEST_CERTIFICATE_WAIT=0 DROPLET_TEST_REMOVE_WAIT=0
    DROPLET_TEST_TOKEN="$SERVER_TOKEN" DROPLET_TEST_TOKEN_DNS="$DNS_TOKEN" DROPLET_TEST_DOMAIN=example.org
    DROPLET_TEST_BUCKET=backups DROPLET_TEST_ENDPOINT=https://s3.example.org DROPLET_TEST_PREFIX=copies
    DROPLET_TEST_WRITE_KEY_ID="$WRITE_ID" DROPLET_TEST_WRITE_SECRET="$WRITE_SECRET"
    DROPLET_TEST_READ_KEY_ID="$READ_ID" DROPLET_TEST_READ_SECRET="$READ_SECRET")
}
droplet_test() { # <input> [arguments]: sets OUT and STATUS
  local input="$1"
  shift
  droplet_env
  STATUS=0
  OUT="$(cd "$WORK" && printf '%s' "$input" | timeout 200 env -i "${E[@]}" ${DT_EXTRA[@]+"${DT_EXTRA[@]}"} \
    "$BASH_BIN" "$FLEET_DIR/droplet_test.sh" "$@" 2>&1)" || STATUS=$?
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
}
DT_EXTRA=()
# spend; domain, e-mail, key, who stores, create it, host key, stored; signed in
all_answers() { printf '%s\n' spend '' "$EMAIL" "$OR_KEY" '' backblaze y y yes yes; }
report() { cat "$RUNS/$NAME/report.md" 2>/dev/null; }
in_cloud() { printf '%s:%s:%s:%s:%s' "$(many droplets)" "$(many ips)" "$(many firewalls)" "$(many records)" "$(wc -l <"$CLOUD/keys" | tr -d ' ')"; }

new_test_cloud no
droplet_test $'no\n'
check "without 'spend' nothing is made" "$STATUS:$(in_cloud):$(grep -c -v '^GET ' "$CLOUD/requests" || true)" 1:0:0:0:0:0:0
contains "FL6 it shows the price before it asks" "$OUT" "24 USD a month"
check "  and no directory of a run" "$([ -e "$RUNS" ] || echo none)" none
DT_EXTRA=(CI=true)
: >"$CLOUD/requests"
droplet_test "$(all_answers)"$'\n'
check "in CI it does not run at all" "$STATUS:$(wc -l <"$CLOUD/requests" | tr -d ' ')" 1:0
DT_EXTRA=()

new_test_cloud whole
droplet_test "$(all_answers)"$'\n'
check "FL6 the whole test passes" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  and nothing is left, the SSH key neither" "$(in_cloud)" 0:0:0:0:0
check "  the droplet had the tag of the tests" \
  "$(cat "$CLOUD"/gone/droplets-* | jq -r '.tags | index("fleet-test") != null')" true
for line in 'init | ok' 'create | ok' 'valid certificate (checked by curl) | ok' 'sign-in (confirmed by the person) | ok' \
  'backup | ok' 'verify | ok' 'destroy, with a last backup checked | ok' 'nothing of the run is left | ok' \
  'no droplet with the tag fleet-test | ok'; do
  contains "  the report has '$line'" "$(report)" "| $line |"
done
contains "  and the commit" "$(report)" "Commit: $(git -C "$FLEET_DIR" rev-parse HEAD)"
contains "  and the version" "$(report)" "Tejente installed: v9.9.9"
found=""
for secret in "$SERVER_TOKEN" "$DNS_TOKEN" "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" "$OR_KEY" \
  AGE-SECRET-KEY- "$(password_of "$S")"; do
  ! grep -qF -- "$secret" "$RUNS/$NAME/report.md" || found="$found x"
done
check "  and no secret" "$found" ""
check "  nothing of the computer's own SSH" "$([ -e "$WORK/dt/home/.ssh" ] || echo none)" none

new_test_cloud half
: >"$CLOUD/fail_after_droplet"
droplet_test "$(all_answers)"$'\n'
check "FL6 a failure halfway: it fails" "$STATUS" 1
check "  and removes what it made" "$(in_cloud)" 0:0:0:0:0
[ "$(in_cloud)" = 0:0:0:0:0 ] || echo "$OUT"
contains "  saying in the report where it failed" "$(report)" "| create | FAILED |"
contains "  and that nothing is left" "$(report)" "| nothing of the run is left | ok |"

new_test_cloud certificate
: >"$CLOUD/bad_certificate"
droplet_test "$(all_answers)"$'\n'
check "without a valid certificate it fails, and removes all" "$STATUS:$(in_cloud)" 1:0:0:0:0:0
contains "  saying so" "$(report)" "| valid certificate | FAILED |"

new_test_cloud stuck
: >"$CLOUD/fail_after_droplet"
: >"$CLOUD/fail_keeping_droplet"
: >"$CLOUD/fail_delete"
droplet_test "$(all_answers)"$'\n'
check "FL6 a removal that fails: it fails" "$STATUS" 1
contains "  saying loudly that it still costs money" "$OUT" "IT STILL COSTS MONEY"
contains "  what is left" "$OUT" "$NAME"
contains "  in the report too" "$(report)" "FAILED: it still costs money"
check "  and keeps the states that remove it" "$([ -f "$RUNS/$NAME/fleet/instances/$NAME/server.tfstate" ] && echo kept)" kept
check "  the droplet is there" "$(many droplets)" 1

# what is of somebody else, which --clean does not touch
printf '{"id":"77","name":"acme","tags":["tejente-fleet","acme"]}\n' >"$CLOUD/droplets/77"
printf '{"id":"88","name":"tejente-acme"}\n' >"$CLOUD/firewalls/88"
printf '{"id":"99","domain":"example.org","name":"www","value":"192.0.2.9"}\n' >"$CLOUD/records/99"
printf '{"id":"192.0.2.9","ip_address":"192.0.2.9","region":"fra1","droplet_id":null}\n' >"$CLOUD/ips/192.0.2.9"
echo '{"name":"tejente-fleet acme 0","fingerprint":"aa:bb"}' >>"$CLOUD/keys"
before="$(many droplets):$(many ips):$(many firewalls):$(many records):$(wc -l <"$CLOUD/keys" | tr -d ' ')"
# (the removals answer again: a `--clean` that did not ask would take everything)
rm "$CLOUD/fail_delete"
droplet_test $'no\n' --clean
check "FL6 --clean lists and asks, and 'no' removes nothing" \
  "$STATUS:$(many droplets):$(many ips):$(many firewalls):$(many records):$(wc -l <"$CLOUD/keys" | tr -d ' ')" "1:$before"
contains "  listing the droplet of the test" "$OUT" "droplet"
contains "  by its name" "$OUT" "$NAME"
lacks "  and not the one of somebody else" "$OUT" " acme"
droplet_test $'remove\n' --clean
# (it ends in 1: an address of nobody known stays)
check "  with 'remove' it takes what a test left, and only that" "$STATUS:$(in_cloud)" 1:1:1:1:1:1
check "  which is what is of others" \
  "$(cd "$CLOUD" && [ -f droplets/77 ] && [ -f ips/192.0.2.9 ] && [ -f firewalls/88 ] && [ -f records/99 ] && echo theirs)" theirs
contains "  an address that may be of anybody is said, not removed" "$OUT" "not known to be of a test: 192.0.2.9"
droplet_test '' --clean
check "  run again with an address of nobody known, it does not say that nothing is left" "$STATUS:$(many ips)" 1:1
lacks "  in those words" "$OUT" "Nothing of a test is left"
contains "  that it may cost money" "$OUT" "may cost money"
contains "  and where to look" "$OUT" "Reserved IPs"
rm "$CLOUD/ips/192.0.2.9"
droplet_test '' --clean
check "  without it, nothing of a test is left" "$STATUS" 0
contains "  saying so" "$OUT" "Nothing of a test is left"
: >"$CLOUD/outage"
droplet_test '' --clean
check "with an API that does not answer, it does not say that nothing is left" "$STATUS" 1
rm "$CLOUD/outage"

echo "== an address that stays when its droplet goes"
# the address is made and `create` is cut before it has it; DigitalOcean refuses to remove it
new_test_cloud refused
: >"$CLOUD/cut_ip"
echo 999 >"$CLOUD/ip_refusals"
droplet_test "$(all_answers)"$'\n'
check "FL6 an address that cannot be removed: it fails" "$STATUS:$(droplets):$(many ips)" 1:0:1
contains "  saying that it still costs money" "$OUT" "IT STILL COSTS MONEY"
contains "  which address" "$OUT" "$IP"
contains "  in the report too" "$(report)" "FAILED: it still costs money"
lacks "  which does not say that nothing is left" "$(report)" "| nothing of the run is left | ok |"
check "  the address is written down" "$(grep -cx "$IP" "$RUNS/$NAME/addresses" 2>/dev/null | sed 's/^[1-9].*/yes/')" yes
droplet_test $'remove\n' --clean
check "  --clean, still refused: it fails" "$STATUS:$(many ips)" 1:1
contains "    saying that it still costs money" "$OUT" "IT STILL COSTS MONEY"
lacks "    and not that nothing is left" "$OUT" "Nothing of a test is left"
rm "$CLOUD/ip_refusals"
droplet_test $'remove\n' --clean
check "  --clean, once it can: it is removed" "$STATUS:$(many ips)" 0:0

new_test_cloud busy
: >"$CLOUD/cut_ip"
echo 3 >"$CLOUD/ip_refusals"
droplet_test "$(all_answers)"$'\n'
check "an address refused several times is tried again once its droplet is gone" "$STATUS:$(droplets):$(many ips)" 1:0:0
contains "  and then nothing is left" "$(report)" "| nothing of the run is left | ok |"
lacks "  nor said to cost money" "$OUT" "IT STILL COSTS MONEY"

# DigitalOcean may still list it on the droplet that is gone: that is not a reason to say nothing is left
new_test_cloud lingers
: >"$CLOUD/cut_ip"
: >"$CLOUD/ip_lingers"
echo 999 >"$CLOUD/ip_refusals"
droplet_test "$(all_answers)"$'\n'
check "an address still listed on a droplet that is gone: it fails" "$STATUS:$(many ips)" 1:1
contains "  saying that it still costs money" "$OUT" "IT STILL COSTS MONEY"
droplet_test '' --clean
check "  and --clean does not say that nothing is left" "$STATUS:$(many ips)" 1:1
lacks "    in those words" "$OUT" "Nothing of a test is left"
contains "    but which address it is" "$OUT" "$IP"

# a removal answered with a failure counts, even when what it removed is no longer listed
new_test_cloud gone_anyway
printf '{"id":"88","name":"tejente-fleet-test-old3"}\n' >"$CLOUD/firewalls/88"
: >"$CLOUD/fail_but_gone_firewalls"
droplet_test $'remove\n' --clean
check "a removal answered with a failure: it fails" "$STATUS:$(many firewalls)" 1:0
contains "  and is said to have failed" "$OUT" "IT STILL COSTS MONEY"

# --clean alone: the droplet goes, the address stays, and a later --clean still knows it
new_test_cloud alone
printf '{"id":"5","name":"fleet-test-old1","tags":["tejente-fleet","fleet-test"]}\n' >"$CLOUD/droplets/5"
printf '{"id":"192.0.2.77","ip_address":"192.0.2.77","region":"fra1","droplet_id":5}\n' >"$CLOUD/ips/192.0.2.77"
echo 999 >"$CLOUD/ip_refusals"
droplet_test $'remove\n' --clean
check "--clean whose removal of an address fails: it fails" "$STATUS:$(droplets):$(many ips)" 1:0:1
contains "  saying that it still costs money" "$OUT" "IT STILL COSTS MONEY"
rm "$CLOUD/ip_refusals"
droplet_test $'remove\n' --clean
check "  and the next one knows the address, and removes it" "$STATUS:$(many ips)" 0:0

# what an earlier run wrote down is for --clean, which asks: the end of a run does not remove it
new_test_cloud earlier
mkdir -p "$RUNS/fleet-test-old2"
echo 192.0.2.9 >"$RUNS/fleet-test-old2/addresses"
printf '{"id":"192.0.2.9","ip_address":"192.0.2.9","region":"fra1","droplet_id":null}\n' >"$CLOUD/ips/192.0.2.9"
: >"$CLOUD/bad_certificate"
droplet_test "$(all_answers)"$'\n'
check "the end of a run removes only what that run made" "$STATUS:$(droplets):$(many ips)" 1:0:1
contains "  and says what an earlier one left" "$OUT" "earlier run"

new_test_cloud declined
droplet_test "$(printf '%s\n' spend '' "$EMAIL" "$OR_KEY" '' backblaze n)"$'\n'
check "'n' at 'Create it?': it fails and makes nothing" "$STATUS:$(droplets):$(many ips)" 1:0:0
lacks "  and the report does not say that it was created" "$(report)" "| create | ok |"
contains "  but that it failed" "$(report)" "| create | FAILED |"

# nothing to back up: `destroy --without-backup` asks only the name
new_test_cloud bare
droplet_test "$(printf '%s\n' spend '' "$EMAIL" "$OR_KEY" '' backblaze y n)"$'\n'
check "'n' at the host key, with nothing installed: it fails and nothing is left" "$STATUS:$(droplets):$(many ips)" 1:0:0
contains "  and tejente-fleet removes what its state has" "$(report)" "| removal with tejente-fleet | ok |"

echo "== a signal while the droplet is made"
new_test_cloud signal
: >"$CLOUD/slow"
droplet_env
all_answers >"$WORK/answers_file"
( cd "$WORK" && exec env -i "${E[@]}" "$BASH_BIN" "$FLEET_DIR/droplet_test.sh" <"$WORK/answers_file" >"$WORK/signal.log" 2>&1 ) &
pid=$!
for _ in $(seq 600); do
  [ ! -e "$CLOUD/in_apply" ] || break
  sleep 0.1
done
kill -TERM "$pid"
STATUS=0
wait "$pid" || STATUS=$?
cat "$WORK/signal.log" >>"$ALL_OUTPUT"
check "a signal: it fails" "$([ "$STATUS" != 0 ] && echo failed)" failed
check "  after removing what was made" "$(in_cloud)" 0:0:0:0:0
[ "$(in_cloud)" = 0:0:0:0:0 ] || cat "$WORK/signal.log"
fi

# ── The check of a destination, and the test store (SPRINT-177) ─────────────────────────────────

if [ "$PART" = store ]; then
USE_SCRIPT="$CLOUD_CMD/tejente-fleet" CACHE="$CLOUD_CACHE" WITH_PATH="$SSH_BIN"
CT="$WORK/computer_tmp"
mkdir "$CT"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_CHECK_SECONDS=3 TMPDIR="$CT")
new_cloud vault
mkdir "$CLOUD/store"
computer c
F="$WORK/c/fleet" FB="$WORK/c.git"
git init -q --bare "$FB"
git clone -q "$FB" "$F" 2>/dev/null
secrets_of() { find "$WORK/c/home/.config/tejente-fleet/secrets" -name "*.$1.dest*" 2>/dev/null | wc -l | tr -d ' '; }
destinations() { jq '.backups | length' "$F/accounts/$1.json"; }
# <account> [answers after the destination]
add() {
  local account="$1"
  shift
  run c "$F" "$(printf '%s\n' "$account" server '' "$SSH_KEY" '' copies https://s3.example.org '' '' \
    "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" "$@"; echo .)" init
}

echo "== init asks each destination"
: >"$CLOUD/store_requests"
add good ''
check "FL18 a destination that answers is saved, asking nothing more" "$STATUS:$(destinations good)" 0:1
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  saying that it lists" "$OUT" "the credential that reads lists it"
contains "  and what proves the other" "$OUT" "proved by the first backup"
check "  asked with the credential that reads, and only with it" \
  "$(grep -c "key=$READ_ID " "$CLOUD/store_requests"):$(grep -c "key=$WRITE_ID" "$CLOUD/store_requests" || true)" 1:0
# one run of init for all of them: after a no the destination is asked again. A bucket for each way of failing
typed() { printf '%s\n' "$1" https://s3.example.org '' '' "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" "$2"; }
refusals=(SignatureDoesNotMatch InvalidAccessKeyId AccessDenied NoSuchBucket "directory not found"
  "dial tcp: connection refused" "something odd")
answered=""
for i in "${!refusals[@]}"; do
  echo "api error ${refusals[i]}" >"$CLOUD/check_b$i"
  answered="$answered$(typed "b$i" n)
"
done
touch "$CLOUD/hang_silent"
started=$SECONDS
# the last one is refused too, and saved all the same
echo "api error AccessDenied" >"$CLOUD/check_kept"
run c "$F" "$(printf '%s\n' no server '' "$SSH_KEY" ''; printf '%s' "$answered"; typed silent n; typed kept y; echo; echo .)" init
check "a store that never answers: the check ends by itself" "$([ $((SECONDS - started)) -lt 60 ] && echo bounded)" bounded
check "without a yes a destination that failed is not saved, and with one it is" \
  "$STATUS:$(jq -r '[.backups[].bucket] | join(" ")' "$F/accounts/no.json"):$(secrets_of no)" 0:kept:4
said() { grep -o -- "$1" <<<"$OUT" | wc -l | tr -d ' '; }
check "  wrong credentials are said so" "$(said 'destination 1: wrong credentials')" 2
check "  a credential that is refused too" "$(said 'refuses that credential')" 2
check "  a bucket that is not there" "$(said 'there is no bucket b3 '):$(said 'there is no bucket b4 ')" 1:1
check "  no answer, of a port that is closed and of a store that says nothing" \
  "$(said 'no answer from https://s3.example.org')" 2
check "  and anything else" "$(said 'could not be listed')" 1
rm "$CLOUD"/check_b* "$CLOUD/check_kept" "$CLOUD/hang_silent"
# a computer that cannot get rclone: said, and saved as before
mv "$CLOUD_CACHE/tejente-fleet/bin/rclone-$(pin_of RCLONE_VERSION)-$HOST_OS-$HOST_ARCH" "$WORK/rclone.kept"
add offline ''
check "without rclone it is saved" "$STATUS:$(destinations offline)" 0:1
contains "  saying that it was not checked" "$OUT" "was not checked"
mv "$WORK/rclone.kept" "$CLOUD_CACHE/tejente-fleet/bin/rclone-$(pin_of RCLONE_VERSION)-$HOST_OS-$HOST_ARCH"
check "  nothing is left of the download" "$(find "$CLOUD_CACHE/tejente-fleet/bin" -name '.download.*' | wc -l | tr -d ' ')" 0
fi

if [ "$PART" = store ]; then
echo "== the test store"
# `docker` of this computer: containers and volumes are directories, and no real one is ever reached
DOCKER="$CLOUD/docker"
mkdir -p "$DOCKER/containers" "$DOCKER/volumes" "$DOCKER/gone" "$WORK/docker_bin"
printf '#!/bin/sh\nstate="%s"\nargv="%s"\n' "$DOCKER" "$ARGV" >"$WORK/docker_bin/docker"
cat >>"$WORK/docker_bin/docker" <<'STUB'
printf 'docker %s\n' "$*" >>"$argv"
printf 'docker %s\n' "$*" >>"$state/calls"
gone() { mv "$1" "$state/gone/$$.${1##*/}"; }
[ ! -f "$state/down" ] || { echo "Cannot connect to the Docker daemon" >&2; exit 1; }
case "$1 ${2:-}" in
  "version "*) ;;
  "volume create") mkdir -p "$state/volumes/$5" && echo "${4#*=}" >"$state/volumes/$5/label" ;;
  "volume inspect") [ -d "$state/volumes/$5" ] && cat "$state/volumes/$5/label" ;;
  "volume rm") [ -d "$state/volumes/$3" ] && gone "$state/volumes/$3" ;;
  "container inspect")
    one="$state/containers/$5"
    [ -d "$one" ] || { echo "No such container" >&2; exit 1; }
    case "$4" in
      *Running*)
        cat "$one/running"
        # Docker stops right after it is asked this: while the question of `store remove` waits
        [ ! -f "$state/stops" ] || mv "$state/stops" "$state/down"
        ;;
      *) cat "$one/label" ;;
    esac
    ;;
  "run "*)
    [ ! -f "$state/fail_run" ] || { echo "docker: it fails here" >&2; exit 125; }
    name="" label="" port="" config=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --name) name="$2" ;;
        --label) label="${2#*=}" ;;
        --publish) port="${2#127.0.0.1:}" port="${port%%:*}" ;;
        --volume) case "$2" in *:/etc/seaweedfs/s3.json:ro) config="${2%%:*}" ;; esac ;;
      esac
      shift
    done
    if [ -f "$state/busy_once" ]; then
      rm "$state/busy_once"
      echo "docker: Bind for 127.0.0.1:$port failed: port is already allocated." >&2
      mkdir -p "$state/containers/$name"
      echo "$label" >"$state/containers/$name/label"
      echo false >"$state/containers/$name/running"
      exit 125
    fi
    mkdir "$state/containers/$name" || exit 125
    echo "$label" >"$state/containers/$name/label"
    echo "$port" >"$state/containers/$name/port"
    echo "$config" >"$state/containers/$name/config"
    echo true >"$state/containers/$name/running"
    echo 0123456789
    ;;
  "start "*) echo true >"$state/containers/$2/running" ;;
  "stop "*) echo false >"$state/containers/$2/running" ;;
  "rm -f") [ ! -f "$state/fail_rm" ] || exit 1
    [ -d "$state/containers/$3" ] && gone "$state/containers/$3" ;;
  "exec "*) case "$*" in *s3.bucket.create*) : >"$state/containers/$2/bucket" ;; *) exit 2 ;; esac ;;
  *) echo "the stand-in does not take: $*" >&2; exit 2 ;;
esac
STUB
chmod +x "$WORK/docker_bin/docker"
WITH_PATH="$WORK/docker_bin:$SSH_BIN"
: >"$DOCKER/calls"
# what is on the computer and was not made by tejente-fleet: it has to stay as it is
mkdir -p "$DOCKER/containers/tejente-prueba-s3" "$DOCKER/volumes/tejente-prueba-s3-data"
echo other >"$DOCKER/containers/tejente-prueba-s3/label"
echo true >"$DOCKER/containers/tejente-prueba-s3/running"
echo "" >"$DOCKER/volumes/tejente-prueba-s3-data/label"
foreign() { (cd "$DOCKER" && find containers/tejente-prueba-s3 volumes/tejente-prueba-s3-data -type f -exec sha256sum {} + | sort); }
FOREIGN="$(foreign)"
# the names of the directories of <kind>, but for the one that was there before
made() { # <containers|volumes> <the other one>
  local one
  for one in "$DOCKER/$1"/*; do [ ! -e "$one" ] || [ "${one##*/}" = "$2" ] || echo "${one##*/}"; done
}
containers() { made containers tejente-prueba-s3; }
volumes() { made volumes tejente-prueba-s3-data; }
store_dirs() { ls "$WORK/c/home/.config/tejente-fleet/store" 2>/dev/null || true; }
store_secrets() { find "$WORK/c/home/.config/tejente-fleet/secrets" -name '*.store-*' | wc -l | tr -d ' '; }
entry() { jq -r "[.backups[] | select(.test_store)] | .[0].$2 // \"\"" "$F/accounts/$1.json"; }
store() { run c "$F" "$1
." store "${@:2}"; }
run c "$F" "$(printf '%s\n' own server '' "$SSH_KEY" '' ''; echo .)" init

touch "$DOCKER/down"
store '' start own
check "FL15 store start with Docker not answering says so" "$STATUS:$([ -z "$(containers)" ] && echo none)" 1:none
contains "  that it needs Docker" "$OUT" "Docker"
rm "$DOCKER/down"
WITH_PATH="$SSH_BIN" run c "$F" '' store start own
check "and without Docker installed" "$STATUS" 1
contains "  it says that it needs it" "$OUT" "needs Docker on this computer"
touch "$DOCKER/fail_run"
store '' start own
check "a store that does not start leaves nothing" \
  "$STATUS:$(containers)$(volumes):$(store_dirs):$(store_secrets):$(destinations own)" 1:::0:0
rm "$DOCKER/fail_run"
touch "$DOCKER/busy_once"
: >"$DOCKER/calls"
store '' start own
check "store start" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
ID="$(entry own test_store)"
NAME="$(containers)"
PORT_STORE="$(cat "$DOCKER/containers/$NAME/port" 2>/dev/null || true)"
check "  a port that is taken is passed over" "$(grep -c '^docker run ' "$DOCKER/calls")" 2
check "  a container and a volume with a name of their own" "$NAME:$(volumes)" \
  "tejente-fleet-store-$ID:tejente-fleet-store-$ID-data"
check "  of 16 hex digits, and its label says which" "$(grep -cE '^[0-9a-f]{16}$' <<<"$ID"):$(cat "$DOCKER/containers/$NAME/label")" "1:$ID"
ran="$(grep '^docker run ' "$DOCKER/calls" | tail -n 1)"
contains "  at a fixed version" "$ran" " chrislusf/seaweedfs:4.58 "
contains "  published on 127.0.0.1 only" "$ran" "--publish 127.0.0.1:$PORT_STORE:9000 "
check "  and only that port" "$(grep -o -- '--publish' <<<"$ran" | wc -l | tr -d ' ')" 1
contains "  with a limit of CPU" "$ran" "--cpus 1 "
contains "  and of memory" "$ran" "--memory 1g "
contains "  SeaweedFS listens only inside itself" "$ran" "-ip.bind=127.0.0.1"
# the options of docker are before the image: what follows is the command of the container
lacks "  no variable of the environment carries a credential" "${ran%% chrislusf/*}" " -e "
lacks "  nor --env" "${ran%% chrislusf/*}" "--env"
config="$(cat "$DOCKER/containers/$NAME/config")"
check "  the credentials reach it by a file of mode 600" "$(stat -c %a "$config")" 600
check "  the one of the server only puts objects" \
  "$(jq -r '(.identities[] | select(.name == "writer") | .actions | length), (.policies[0].content | fromjson | .Statement[].Action | join(" "))' "$config" | paste -sd: -)" \
  "0:s3:PutObject"
check "  the other lists and reads" "$(jq -r '.identities[] | select(.name == "reader") | .actions | join(" ")' "$config")" \
  "Read:backups List:backups"
check "  and nothing is for who has none" "$(jq '.identities | length' "$config")" 2
for key in $(jq -r '.identities[].credentials[] | .accessKey, .secretKey' "$config"); do SECRETS+=("$key"); done
check "  the account has it, marked as of test" "$(destinations own):$(entry own endpoint):$(entry own bucket)" \
  "1:http://127.0.0.1:$PORT_STORE:backups"
check "  its four credentials kept as the others" "$(store_secrets)" 4
check "  and pushed" "$(git -C "$FB" cat-file blob main:accounts/own.json | jq -r '.backups[0].test_store')" "$ID"
contains "FL17 store start says what it is" "$OUT" "TEST STORE: it is on this computer"
contains "  and when the nightly backup reaches it" "$OUT" "store start --keep-open"
store '' start own
check "run again, the same store" "$STATUS:$(containers):$(destinations own):$(grep -c '^docker run ' "$DOCKER/calls")" \
  "0:$NAME:1:2"
store '' stop own
check "store stop stops it and keeps the data" "$STATUS:$(cat "$DOCKER/containers/$NAME/running"):$(volumes)" \
  "0:false:tejente-fleet-store-$ID-data"
store '' start own
check "and start takes it up again" "$STATUS:$(cat "$DOCKER/containers/$NAME/running"):$(grep -c '^docker run ' "$DOCKER/calls")" 0:true:2

echo "== another computer"
clone_c="$WORK/d/fleet"
computer d
git clone -q "$FB" "$clone_c" 2>/dev/null
mkdir -p "$WORK/d/home/.config/tejente-fleet/secrets"
cp "$WORK"/c/home/.config/tejente-fleet/secrets/*.fleet-key "$WORK/d/home/.config/tejente-fleet/secrets/"
: >"$DOCKER/calls"
run d "$clone_c" '.' store start own
check "another computer is told that the store is not its own" "$STATUS" 1
contains "  whose it is" "$OUT" "on another computer"
run d "$clone_c" '.' store stop own
check "  and stops nothing" "$STATUS:$(cat "$DOCKER/containers/$NAME/running")" 1:true
run d "$clone_c" $'n\n.' store remove own
check "  remove asks, and a no leaves the account" "$STATUS:$(destinations own)" 0:1
contains "  saying that nothing of Docker is touched" "$OUT" "nothing of Docker"
check "  and no docker ran" "$(grep -cv '^docker version' "$DOCKER/calls" || true)" 0

echo "== a destination beside it, and init"
store '' stop own
add mixed ''
store '' start mixed
MIXED="$(entry mixed test_store)"
check "it goes after the destinations of the account" "$STATUS:$(jq -r '[.backups[] | .bucket] | join(" ")' "$F/accounts/mixed.json")" \
  "0:copies backups"
check "  and it is another store" "$([ -n "$MIXED" ] && [ "$MIXED" != "$ID" ] && echo other)" other
run c "$F" "$(printf '%s\n' mixed '' '' y second https://s3.example.org '' '' "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" ''; echo .)" init
check "init that replaces the destinations keeps the test store, last" \
  "$STATUS:$(jq -r '[.backups[] | .bucket] | join(" ")' "$F/accounts/mixed.json")" "0:second backups"
contains "FL17 and says it" "$OUT" "TEST STORE: it is on this computer"
contains "  not counting it among those to replace" "$OUT" "Replace the 1 backup destinations?"
run c "$F" "$(printf '%s\n' own '' '' '' ''; echo .)" init
contains "with the test store only, init asks whether to add one" "$OUT" "Add a backup destination?"
run c "$F" "$(printf '%s\n' mixed '' '' '' ''; echo .)" init
check "and one that keeps them asks nothing of it" "$STATUS:$(destinations mixed)" 0:2

echo "== store remove"
mkdir -p "$CLOUD/store/backups/shop"
echo one >"$CLOUD/store/backups/shop/a"
echo two >"$CLOUD/store/backups/shop/b"
mixed_name="tejente-fleet-store-$MIXED"
store n remove mixed
check "FL15 without a yes nothing is removed" \
  "$STATUS:$([ -d "$DOCKER/containers/$mixed_name" ] && echo there):$(destinations mixed)" 0:there:2
contains "  it says how many backups it holds" "$OUT" "2 backups"
echo someoneelse >"$DOCKER/containers/$mixed_name/label"
store y remove mixed
check "a container without its label is not removed, nor anything else" \
  "$STATUS:$([ -d "$DOCKER/containers/$mixed_name" ] && [ -d "$DOCKER/volumes/$mixed_name-data" ] && echo there):$(destinations mixed)" \
  1:there:2
echo "$MIXED" >"$DOCKER/containers/$mixed_name/label"
echo someoneelse >"$DOCKER/volumes/$mixed_name-data/label"
store y remove mixed
check "nor a volume without it" "$STATUS:$([ -d "$DOCKER/volumes/$mixed_name-data" ] && echo there):$(destinations mixed)" \
  1:there:2
echo "$MIXED" >"$DOCKER/volumes/$mixed_name-data/label"
: >"$DOCKER/calls"
store y remove mixed
check "with a yes it removes its container and volume" \
  "$STATUS:$([ ! -d "$DOCKER/containers/$mixed_name" ] && [ ! -d "$DOCKER/volumes/$mixed_name-data" ] && echo gone)" 0:gone
[ "$STATUS" = 0 ] || echo "$OUT"
check "  by their exact names, and no other" \
  "$(grep -E '^docker (rm|volume rm|stop) ' "$DOCKER/calls" | paste -sd'|' -)" "docker rm -f $mixed_name|docker volume rm $mixed_name-data"
check "  the other destination stays" "$(jq -r '[.backups[] | .bucket] | join(" ")' "$F/accounts/mixed.json"):$(secrets_of mixed)" \
  second:4
check "  its credentials and record are gone" "$(store_secrets):$(store_dirs)" "4:$ID"
check "  the store of the other account and what was never its own stay" \
  "$(containers):$(volumes):$([ "$(foreign)" = "$FOREIGN" ] && echo same)" "$NAME:$NAME-data:same"
store '' start mixed
touch "$DOCKER/fail_rm"
store y remove mixed
check "what Docker cannot remove is said, not called removed" "$STATUS:$(grep -c 'is removed' <<<"$OUT" || true)" 1:0
contains "  by its name" "$OUT" "Docker could not remove: tejente-fleet-store-"
rm "$DOCKER/fail_rm"
for left in "$DOCKER"/containers/tejente-fleet-store-* "$DOCKER"/volumes/tejente-fleet-store-*; do
  [ "${left##*/}" = "$NAME" ] || [ "${left##*/}" = "$NAME-data" ] || mv "$left" "$DOCKER/gone/byhand.${left##*/}.$RANDOM"
done
for left in "$WORK/c/home/.config/tejente-fleet/store"/*; do [ "${left##*/}" = "$ID" ] || rm -rf "$left"; done
jq '.backups[0].test_store = "../../../../x"' "$F/accounts/own.json" >"$WORK/own" && cp "$F/accounts/own.json" "$WORK/own.kept"
cp "$WORK/own" "$F/accounts/own.json"
: >"$DOCKER/calls"
store y remove own
check "an identifier of the folder that is not one is not taken for a path" \
  "$STATUS:$(grep -cv '^docker version' "$DOCKER/calls" || true):$(store_dirs)" "1:0:$ID"
cp "$WORK/own.kept" "$F/accounts/own.json"

echo "== through the tunnel"
new_server one 192.0.2.10
ONE="$S"
# <server>: what an instance needs to end
ready_server() {
  touch "$1/state/systemd"
  echo "$CLOUD/store" >"$1/state/store"
  echo "$2" >"$1/state/dns4_${3:-shop.example.org}"
}
ready_server "$ONE" 192.0.2.10
computer e
F="$WORK/e/fleet" FB="$WORK/e.git"
git init -q --bare "$FB"
git clone -q "$FB" "$F" 2>/dev/null
rm -rf "${CLOUD:?}/store" && mkdir "$CLOUD/store"
fleet() { run e "$F" "$1
." "${@:2}"; }
run e "$F" "$(printf '%s\n' own server '' "$SSH_KEY" '' ''; echo .)" init
fleet '' store start
check "an account with only the test store" "$STATUS:$(destinations own)" 0:1
ENDPOINT="$(entry own endpoint)"
PORT_STORE="${ENDPOINT##*:}"
NAME="tejente-fleet-store-$(entry own test_store)"
for key in $(jq -r '.identities[].credentials[] | .accessKey, .secretKey' "$(cat "$DOCKER/containers/$NAME/config")"); do
  SECRETS+=("$key")
done
# no tunnel stays: every connection that had one is over
tunnels_closed() { # <server>
  local pid left=""
  while read -r pid; do
    ! kill -0 "$pid" 2>/dev/null || left="$left $pid"
  done < <(cat "$1/state/tunnel_pids" 2>/dev/null)
  [ -z "$left" ] && echo closed || echo "open:$left"
}
opened_count() { { cat "$1/state/reverse" 2>/dev/null || true; } | wc -l | tr -d ' '; }
server_calls() { cat "$1/state/calls" 2>/dev/null | grep -c "^tejente $2" || true; }
fleet "$(printf '%s\n' 192.0.2.10 root shop.example.org "$EMAIL" "$OR_KEY" '' y y yes)" create shop
check "create with the test store" "$STATUS:$(field_of shop step)" 0:done
[ "$STATUS" = 0 ] || echo "$OUT"
contains "FL17 create says what it is" "$OUT" "TEST STORE: it is on this computer"
contains "  and that a night without the tunnel fails" "$OUT" "store start --keep-open"
lacks "  nothing asks who runs it" "$OUT" "Who runs the store"
check "  the first backup is in it" "$(find "$CLOUD/store/backups/shop" -type f | wc -l | tr -d ' ')" 1
check "  through a tunnel of the server to this computer alone" "$(head -n 1 "$ONE/state/reverse" | cut -d' ' -f1)" \
  "127.0.0.1:$PORT_STORE:127.0.0.1:$PORT_STORE"
contains "  pinned to the host key, as every connection" "$(grep '^ssh .* -R ' "$ARGV" | tail -n 1)" "StrictHostKeyChecking=yes"
check "FL16 the tunnel is closed when the command ends" "$(tunnels_closed "$ONE")" closed
check "  the record says where its server sends" "$(field_of shop test_store)" "$ENDPOINT"
fleet '' verify shop
check "FL17 verify" "$STATUS" 0
contains "  says what it is" "$OUT" "TEST STORE: it is on this computer"
contains "  and opens the backup" "$OUT" "ok: tejente-backup-"
fleet '' list
contains "FL17 list says what it is" "$OUT" "TEST STORE: it is on this computer"
fleet y backup shop
check "backup" "$STATUS:$(tunnels_closed "$ONE")" 0:closed
[ "$STATUS" = 0 ] || echo "$OUT"

echo "== a store that is stopped"
fleet '' store stop
made="$(server_calls "$ONE" backup-run)"
fleet y backup shop
check "backup with the store stopped says so" "$STATUS:$(server_calls "$ONE" backup-run)" "1:$made"
contains "  and how to start it" "$OUT" "tejente-fleet store start own"
fleet "$(printf '%s\n' y shop)" destroy shop
check "destroy too, before the application is stopped" \
  "$STATUS:$(server_calls "$ONE" stop):$([ -f "$F/instances/shop/instance.json" ] && echo kept)" 1:0:kept
contains "  saying how to start it" "$OUT" "tejente-fleet store start own"
fleet '' verify shop
check "verify fails, saying it of the store" "$STATUS" 1
contains "  and how to start it" "$OUT" "tejente-fleet store start own"
new_server two 192.0.2.11
TWO="$S"
fleet "$(printf '%s\n' 192.0.2.11 root other.example.org "$EMAIL" "$OR_KEY" '' y y yes)" create other
check "and create, before its server is touched" "$STATUS:$([ -e "$TWO/opt/.env" ] || echo untouched)" 1:untouched
fleet '' store start

echo "== a tunnel that cannot be opened"
touch "$ONE/state/no_forwarding"
fleet y backup shop
check "a server that forbids it" "$STATUS" 1
contains "  says so" "$OUT" "AllowTcpForwarding"
rm "$ONE/state/no_forwarding"
touch "$ONE/state/port_taken"
printf 'header\n   0: 0100007F:%04X 00000000:0000 0A\n' "$PORT_STORE" >"$ONE/proc/net/tcp"
made="$(server_calls "$ONE" backup-run)"
fleet y backup shop
check "a port that something else has" "$STATUS:$(server_calls "$ONE" backup-run)" "1:$made"
contains "  says so" "$OUT" "something else on the server listens on"
rm "$ONE/state/port_taken"
echo header >"$ONE/proc/net/tcp"

echo "== closed also when it fails or is stopped"
touch "$ONE/state/fail_backup"
fleet y backup shop
check "FL16 a backup that fails leaves no tunnel" "$STATUS:$(tunnels_closed "$ONE")" 1:closed
rm "$ONE/state/fail_backup"
touch "$ONE/state/slow_backup"
for signal in INT TERM HUP; do
  rm -f "$ONE/state/in_backup"
  environment e
  before="$(opened_count "$ONE")"
  OUT="$(cd "$F" && printf 'y\n' | timeout 90 python3 -I "$FLEET_DIR/interrupt.py" "$signal" "$ONE/state/in_backup" \
    env -i "${E[@]}" "${EXTRA[@]}" "${SHELL_WORDS[@]}" "$USE_SCRIPT" backup shop 2>&1)"
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
  for _ in $(seq 50); do [ "$(tunnels_closed "$ONE")" != closed ] || break; sleep 0.1; done
  check "FL16 $signal during a backup: the tunnel is closed" \
    "$([ "$(opened_count "$ONE")" -gt "$before" ] && echo opened):$(tunnels_closed "$ONE"):$([ -e "$F/instances/shop/lock.json" ] || echo free)" \
    opened:closed:free
  rm -f "$ONE/state/in_backup.output"
done
rm "$ONE/state/slow_backup"

echo "== store start --keep-open"
night() { env -i PATH="$ONE/bin:/usr/bin:/bin" SERVER="$ONE" TEJENTE_HOME="$ONE/opt" sh "$ONE/usr/tejente" backup-run >/dev/null 2>&1; }
check "with nothing held, the nightly backup fails" "$(night && echo sent || echo failed)" failed
keep() {
  environment e
  : >"$WORK/keep.log"
  : >"$ONE/state/held"
  (cd "$F" && exec env -i "${E[@]}" "${EXTRA[@]}" "${SHELL_WORDS[@]}" "$USE_SCRIPT" store start --keep-open \
    </dev/null >"$WORK/keep.log" 2>&1) &
  KEEP=$!
  for _ in $(seq 100); do
    ! grep -q "open to shop" "$WORK/keep.log" || break
    sleep 0.1
  done
}
held_is() { kill -0 "$(cat "$ONE/state/held")" 2>/dev/null && echo open || echo closed; }
marker() {
  local one
  for one in "$WORK/e/home/.config/tejente-fleet/store"/*/tunnels/*; do [ ! -e "$one" ] || echo "${one##*/}"; done | paste -sd' '
}
keep
check "it holds a tunnel to the server of the instance" "$(held_is):$(marker)" open:shop
check "  and the nightly backup reaches the store" "$(night && echo sent || echo failed)" sent
before="$(opened_count "$ONE")"
fleet y backup shop
check "a command finds the port held by it, and uses that tunnel" "$STATUS:$(opened_count "$ONE"):$(held_is)" "0:$before:open"
[ "$STATUS" = 0 ] || echo "$OUT"
kill "$(cat "$ONE/state/held")"
for _ in $(seq 100); do [ "$(grep -c "open to shop" "$WORK/keep.log")" -lt 2 ] || break; sleep 0.1; done
check "a tunnel that drops is opened again" "$(held_is)" open
kill -TERM "$KEEP"
STATUS=0
wait "$KEEP" || STATUS=$?
check "FL16 stopped, it closes its tunnels and ends well" "$STATUS:$(held_is):$(marker)" 0:closed:
cat "$WORK/keep.log" >>"$ALL_OUTPUT"
keep
kill -KILL "$KEEP"
wait "$KEEP" 2>/dev/null || true
for _ in $(seq 50); do [ "$(held_is)" != closed ] || break; sleep 0.1; done
check "FL16 even killed, no tunnel is left" "$(held_is)" closed
fleet y backup shop
check "  and what it left is not taken for a tunnel" "$STATUS" 0
touch "$ONE/state/no_forwarding"
environment e
(cd "$F" && exec env -i "${E[@]}" "${EXTRA[@]}" "${SHELL_WORDS[@]}" "$USE_SCRIPT" store start --keep-open \
  </dev/null >"$WORK/keep.log" 2>&1) &
KEEP=$!
for _ in $(seq 100); do ! grep -q "could not be opened" "$WORK/keep.log" || break; sleep 0.1; done
kill -TERM "$KEEP"
wait "$KEEP" || true
keep_said="$(cat "$WORK/keep.log")"
contains "a server that it cannot hold one to is said" "$keep_said" "could not be opened to shop"
rm "$ONE/state/no_forwarding"

echo "== destroy, and a rebuild from the test store"
fleet "$(printf '%s\n' y shop)" destroy shop
check "destroy: a last backup through the tunnel, checked" "$STATUS:$(tunnels_closed "$ONE")" 0:closed
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  in the store" "$OUT" "is in the store, opens and its checksums match"
fleet '' verify shop
contains "  verify of the archived one" "$OUT" "ok: tejente-backup-"
new_server three 192.0.2.12
THREE="$S"
ready_server "$THREE" 192.0.2.12
touch "$ONE/state/down"
fleet "$(printf '%s\n' 'the old server is gone' 192.0.2.12 root shop.example.org y y)" create shop --from-backup latest
check "rebuilt from the test store, and the first backup through the tunnel" \
  "$STATUS:$(field_of shop step):$(field_of shop test_store):$(tunnels_closed "$THREE")" "0:done:$ENDPOINT:closed"
[ "$STATUS" = 0 ] || echo "$OUT"

echo "== an instance from before the test store, and the move to a real one"
run e "$F" "$(printf '%s\n' real server '' "$SSH_KEY" '' copies https://s3.example.org '' '' \
  "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" ''; echo .)" init
new_server four 192.0.2.13
FOUR="$S"
ready_server "$FOUR" 192.0.2.13 old.example.org
fleet "$(printf '%s\n' real 192.0.2.13 root old.example.org "$EMAIL" "$OR_KEY" '' hetzner backblaze y y yes)" create old
check "an instance with a real destination" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
fleet '' store start real
contains "  the store says that it does not reach it" "$OUT" "which do not go to the test store: old"
fleet '' store stop real
made="$(opened_count "$FOUR")"
fleet y backup old
check "  its backup is as before, the store stopped or not" "$STATUS:$(opened_count "$FOUR")" "0:$made"
[ "$STATUS" = 0 ] || echo "$OUT"
fleet '' verify old
check "  and verify" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
fleet n store remove own
contains "it says first whose only backups are there" "$OUT" "ONLY destination of the backups of: shop"
check "  and a no removes nothing" "$STATUS:$(destinations own)" 0:1
fleet y store remove own
check "removed" "$STATUS:$(destinations own)" 0:0
contains "  saying that its server goes on trying" "$OUT" "tejente-fleet create <name>"
run e "$F" "$(printf '%s\n' own '' '' y copies https://s3.example.org '' '' \
  "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" ''; echo .)" init
fleet y create shop
check "create then moves its nightly backups to the real destination" \
  "$STATUS:$(field_of shop test_store):$(grep -c '127.0.0.1' "$THREE/opt/backup.conf" || true):$(grep -c 'copies' "$THREE/opt/backup.conf" || true)" \
  0::0:1
[ "$STATUS" = 0 ] || echo "$OUT"
fleet y backup shop
check "  and its backup goes there" "$STATUS" 0
echo "== the test store beside a real destination"
new_server five 192.0.2.14
FIVE="$S"
ready_server "$FIVE" 192.0.2.14 mv.example.org
run e "$F" "$(printf '%s\n' move server '' "$SSH_KEY" '' ''; echo .)" init
fleet '' store start move
MOVE_STORE="$(entry move test_store)"
MOVE_NAME="tejente-fleet-store-$MOVE_STORE"
MOVE_DIR="$WORK/e/home/.config/tejente-fleet/store/$MOVE_STORE"
for key in $(jq -r '.identities[].credentials[] | .accessKey, .secretKey' "$MOVE_DIR/s3.json"); do SECRETS+=("$key"); done
fleet "$(printf '%s\n' move 192.0.2.14 root mv.example.org "$EMAIL" "$OR_KEY" '' y y yes)" create mv
check "an instance whose only destination is the test store" "$STATUS:$(field_of mv step)" 0:done
[ "$STATUS" = 0 ] || echo "$OUT"
fleet y backup mv
check "FL17 backup says what it is" "$STATUS:$(grep -c 'TEST STORE: it is on this computer' <<<"$OUT")" 0:1
fleet "$(printf '%s\n' y no)" destroy mv
contains "FL17 destroy says what it is" "$OUT" "TEST STORE: it is on this computer"
contains "  and that its only backups will be on this computer, before it asks" \
  "${OUT%%Type the name*}" "The only backups of mv will be on this computer"
fleet no destroy mv --without-backup
contains "FL17 destroy --without-backup too" "${OUT%%Type \'without backup\'*}" "The only backups of mv are on this computer"
# a real destination is added, and the server still sends to the test store alone
run e "$F" "$(printf '%s\n' move '' '' y moved https://s3.example.org '' '' \
  "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" ''; echo .)" init
mkdir -p "$F/archived/mv-before" && cp "$F/instances/mv/instance.json" "$F/archived/mv-before/"
fleet n store remove move
contains "FL15 a destination added after is not taken to hold anything" "$OUT" \
  "No other destination holds a backup of: mv"
contains "  an archived instance neither" "$OUT" "mv-before"
lacks "  and nothing is said to stay" "$OUT" "which stay"
contains "  it says how to see what each holds" "$OUT" "tejente-fleet verify <name>"
rm -r "$F/archived/mv-before"
fleet y create mv
check "create then sends to the real destination too, before the test store goes" \
  "$STATUS:$(grep -c "ENDPOINT='http://127.0.0.1" "$FIVE/opt/backup.conf"):$(grep -c "BUCKET='moved'" "$FIVE/opt/backup.conf")" 0:1:1
[ "$STATUS" = 0 ] || echo "$OUT"
made="$(server_calls "$FIVE" backup-run)"
fleet '' create mv
check "  and once it holds the newest backup, there is nothing to do" "$STATUS:$(server_calls "$FIVE" backup-run)" "0:$made"
fleet '' verify mv
check "  which verify opens in both" "$STATUS:$(grep -c ': ok: tejente-backup-' <<<"$OUT")" 0:2
fleet n store remove move
contains "FL15 store remove then says where its newest backup is too" "$OUT" "destination 1 holds its newest backup too"
lacks "  and not that it would be lost" "$OUT" "loses every backup"
cp "$(find "$CLOUD/store/backups/mv" -type f | head -n 1)" "$CLOUD/store/backups/mv/tejente-backup-29991231T000000Z.tar.age"
fleet n store remove move
contains "  and when the newest is only in the test store, that too" "$OUT" "newest backup is ONLY in the test store"
rm "$CLOUD/store/backups/mv/tejente-backup-29991231T000000Z.tar.age"

echo "== what can go wrong with the store"
jq '(.backups[] | select(.test_store)).endpoint = "http://127.0.0.1:22"' "$F/accounts/move.json" >"$WORK/move.new"
cp "$F/accounts/move.json" "$WORK/move.kept" && cp "$WORK/move.new" "$F/accounts/move.json"
fleet y store remove move
check "FL15 store remove of an address that is not of this computer does nothing" \
  "$STATUS:$([ -d "$DOCKER/containers/$MOVE_NAME" ] && echo there)" 1:there
contains "  and says it" "$OUT" "not the one of this computer"
cp "$WORK/move.kept" "$F/accounts/move.json"
touch "$DOCKER/stops"
fleet y store remove move
check "FL15 Docker that stops while the question waits: nothing is removed nor forgotten" \
  "$STATUS:$(destinations move):$([ -f "$MOVE_DIR/s3.json" ] && echo kept):$(find "$WORK/e/home/.config/tejente-fleet/secrets" -name "*.store-$MOVE_STORE.*" | wc -l | tr -d ' ')" \
  1:2:kept:4
rm -f "$DOCKER/down" "$DOCKER/stops"
touch "$FIVE/state/gateway_ports"
made="$(server_calls "$FIVE" backup-run)"
fleet y backup mv
check "FL16 a server that would listen on every address is refused" "$STATUS:$(server_calls "$FIVE" backup-run)" "1:$made"
contains "  naming GatewayPorts" "$OUT" "GatewayPorts"
check "  and its tunnel is closed" "$(tunnels_closed "$FIVE")" closed
: >"$FIVE/state/held"
environment e
(cd "$F" && exec env -i "${E[@]}" "${EXTRA[@]}" "${SHELL_WORDS[@]}" "$USE_SCRIPT" store start --keep-open move \
  </dev/null >"$WORK/keep.log" 2>&1) &
KEEP=$!
for _ in $(seq 100); do ! grep -q "GatewayPorts" "$WORK/keep.log" || break; sleep 0.1; done
contains "  keep-open holds none to it either" "$(cat "$WORK/keep.log")" "GatewayPorts"
lacks "  and does not call it open" "$(cat "$WORK/keep.log")" "The tunnel is open"
kill -TERM "$KEEP"
wait "$KEEP" || true
rm "$FIVE/state/gateway_ports"
: >"$FIVE/state/held"
(cd "$F" && exec env -i "${E[@]}" "${EXTRA[@]}" "${SHELL_WORDS[@]}" "$USE_SCRIPT" store start --keep-open move \
  </dev/null >"$WORK/keep.log" 2>&1) &
KEEP=$!
for _ in $(seq 100); do ! grep -q "open to mv" "$WORK/keep.log" || break; sleep 0.1; done
before="$(opened_count "$FIVE")"
cp "$F/instances/mv/instance.json" "$WORK/mv.kept"
jq '.ssh_user = "other"' "$WORK/mv.kept" >"$F/instances/mv/instance.json"
for _ in $(seq 100); do [ "$(opened_count "$FIVE")" -le "$before" ] || break; sleep 0.1; done
check "FL16 a server whose record changes gets a tunnel to where it is now" \
  "$([ "$(opened_count "$FIVE")" -gt "$before" ] && echo again)" again
cp "$WORK/mv.kept" "$F/instances/mv/instance.json"
kill -TERM "$KEEP"
wait "$KEEP" || true
touch "$FIVE/state/port_taken"
printf 'header\n   0: 0100007F:%04X 00000000:0000 0A\n' "$(cat "$MOVE_DIR/port")" >"$FIVE/proc/net/tcp"
fleet y backup mv
contains "a port that is taken: the other way says that it deletes the backups" "$OUT" "which deletes the backups"
rm "$FIVE/state/port_taken"
echo header >"$FIVE/proc/net/tcp"
# an instance from before the store, as its record says, on an account with the test store alone
jq '.backups = [.backups[] | select(.test_store)]' "$WORK/move.kept" >"$F/accounts/move.json"
jq 'del(.test_store)' "$WORK/mv.kept" >"$F/instances/mv/instance.json"
fleet '' verify mv
contains "verify of an instance from before the store says what is true" "$OUT" \
  "does not send its backups to the test store, the only destination"
lacks "  and not that the account has none" "$OUT" "has no destination"
cp "$WORK/mv.kept" "$F/instances/mv/instance.json"
cp "$WORK/move.kept" "$F/accounts/move.json"

echo "== after the test store is gone"
fleet y store remove move
check "removed, with the real destination holding its backups" "$STATUS:$(destinations move)" 0:1
# removed, and another one made
fleet '' store start move
fleet y backup mv
check "a server that sends to a removed store: backup says to run create" \
  "$STATUS:$(grep -c 'tejente-fleet create mv' <<<"$OUT")" 1:1
jq '.backups = [.backups[] | select(.test_store)]' "$F/accounts/move.json" >"$WORK/move.new"
cp "$F/accounts/move.json" "$WORK/move.kept" && cp "$WORK/move.new" "$F/accounts/move.json"
fleet y backup mv
check "  also when the new store is all there is" "$STATUS:$(grep -c 'tejente-fleet create mv' <<<"$OUT")" 1:1
fleet y destroy mv
contains "  destroy too" "$OUT" "tejente-fleet create mv"
lacks "  and not to destroy with no backup" "$OUT" "--without-backup"
check "no credential of the store in the folders, their history, the arguments nor the output" "$(for key in "${SECRETS[@]}"; do
  grep -rqF -- "$key" "$WORK/c/fleet" "$WORK/e/fleet" "$ARGV" "$ALL_OUTPUT" 2>/dev/null && echo found; done | sort -u)" ""
fi

# ── The mail of an instance, and what the first real droplet found (SPRINT-178) ─────────────────
if [ "$PART" = mail ]; then
RS_KEY=re_abc123_Full-access
RS_SEND=re_sendonly_0123456789
FROM='Tejente <red@example.org>'
SECRETS+=("$RS_KEY" "$RS_SEND")
USE_SCRIPT="$SCRIPT" CACHE="" WITH_PATH="$SSH_BIN"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE")
new_fleet_of_servers c
# mailed <name> <address>: a clean server
mailed() { new_server "$1" "$2"; touch "$S/state/sudo" "$S/state/systemd"; }
# the answers of a create up to the mail, what is given of the mail, then who hosts, who stores, start, host key, stored
asks() { local address="$1"; shift; printf '%s\n' "$address" root localhost "$EMAIL" "$OR_KEY" "$@"; }
after=(hetzner backblaze y y yes)
mail_of() { sed -n -e "s/^RESEND_API_KEY='\(.*\)'\$/\1/p" -e "s/^TEJENTE_MAIL_FROM='\(.*\)'\$/\1/p" "$1/opt/.env" | paste -sd'|' -; }
# at a terminal, with one answer for each question: <arguments>, then the answers from standard input
at_terminal() {
  cat >"$WORK/typed"
  environment c
  STATUS=0
  OUT="$(cd "$F" && timeout 120 env -i "${E[@]}" "${EXTRA[@]}" TERMINAL_ANSWERS="$WORK/typed" \
    /usr/bin/python3 -I "$FLEET_DIR/terminal.py" "${SHELL_WORDS[@]}" "$SCRIPT" "$@" 2>&1)" || STATUS=$?
  OUT="${OUT//$'\r'/}"
  printf '%s\n' "$OUT" >>"$ALL_OUTPUT"
}

echo "== create with no mail, and with it"
mailed m1 192.0.2.101
do_create nomail "$(asks 192.0.2.101 '' "${after[@]}")"
check "an empty answer: create ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  and its .env has no variable of mail" "$(grep -c -e '^RESEND_API_KEY' -e '^TEJENTE_MAIL_FROM' "$S/opt/.env" || true)" 0
contains "  saying what is lost without it" "$OUT" "No mail: invitations show a link to copy"
contains "  and how to set it later" "$OUT" "tejente-fleet config nomail resend"
check "  Resend was not asked anything" "$([ -e "$WORK/resend_asked" ] || echo none)" none

mailed m2 192.0.2.102
M="$S"
do_create shop "$(asks 192.0.2.102 "$RS_KEY" "$FROM" "${after[@]}")"
check "a key and a sender: create ends" "$STATUS" 0
[ "$STATUS" = 0 ] || echo "$OUT"
check "  its first .env has both" "$(sed -n -e "s/^RESEND_API_KEY='\(.*\)'\$/\1/p" -e "s/^TEJENTE_MAIL_FROM='\(.*\)'\$/\1/p" "$M/state/first_env" | paste -sd'|' -)" "$RS_KEY|$FROM"
check "  and it was installed, and started, once" "$(grep -c . "$M/state/installs"):$(grep -c '^install ' "$M/state/calls")" 1:1
check "  Resend was asked for its domains, which sends nothing" "$(tail -n 1 "$WORK/resend_asked")" "https://api.resend.com/domains?limit=100"
contains "  the summary says the sender" "$OUT" "Resend, from $FROM"

asked="$(grep -c . "$WORK/resend_asked")"
do_create shop ''
check "a finished instance is not asked for mail" "$STATUS:$(grep -c . "$WORK/resend_asked"):$(grep -c 'Resend API key' <<<"$OUT" || true)" "0:$asked:0"
mailed m3 192.0.2.103
echo after >"$S/state/cut_install"
do_create later "$(asks 192.0.2.103 '' "${after[@]}")"
rm "$S/state/cut_install"
do_create later "$(printf '%s\n' y yes)"
check "one whose .env was written goes on with no question of mail" \
  "$STATUS:$(grep -c 'Resend API key' <<<"$OUT" || true):$(mail_of "$S")" "0:0:"
mailed m4 192.0.2.104
echo before >"$S/state/cut_install"
do_create half "$(asks 192.0.2.104 '' "${after[@]}")"
rm "$S/state/cut_install"
do_create half "$(printf '%s\n' y "$OR_KEY" "$RS_KEY" "$FROM" yes)"
check "one whose .env was not written yet is asked, as for the OpenRouter key" "$STATUS:$(mail_of "$S")" "0:$RS_KEY|$FROM"

echo "== a key or a sender that is not taken"
mailed m5 192.0.2.105
for bad in 'sudo tejente restart' sk-or-v1-other re_refused_1 re_inactive_1 re_suspended_1 re_invalid_1; do
  do_create bad "$(asks 192.0.2.105 "$bad" "$FROM" "${after[@]}")"
  check "with no terminal, the key '$bad' stops it" "$STATUS:$([ -e "$S/opt/.env" ] || echo none):$([ -e "$F/instances/bad" ] || echo none)" 1:none:none
  lacks "  not repeated" "$OUT" "$bad"
done
for bad in 'red' 'red@' 'Tejente <red>' 'Tejente <a@b.org> TEJENTE_X=1' "a@example.org\\" $'a@example\t.org' ''; do
  do_create bad "$(asks 192.0.2.105 "$RS_KEY" "$bad" "${after[@]}")"
  check "with no terminal, the sender '$bad' stops it" "$STATUS:$([ -e "$S/opt/.env" ] || echo none)" 1:none
done
at_terminal create asked <<<"$(asks 192.0.2.105 'not a key' re_refused_1 "$RS_KEY" 'red@' "$FROM" "${after[@]}")"
check "at a terminal, each is asked again, and create ends" "$STATUS:$(mail_of "$S")" "0:$RS_KEY|$FROM"
[ "$STATUS" = 0 ] || echo "$OUT"
contains "  saying that Resend refused it" "$OUT" "Resend refused that key"
contains "  and what a sender is" "$OUT" "address@domain or Name <address@domain>"

mailed m6 192.0.2.106
do_create sends "$(asks 192.0.2.106 "$RS_SEND" 'red@other.example.net' "${after[@]}")"
check "a key that may only send is good, and nothing is said of its domain" \
  "$STATUS:$(mail_of "$S"):$(grep -c 'not verified' <<<"$OUT" || true)" "0:$RS_SEND|red@other.example.net:0"
contains "  but that the domain cannot be asked" "$OUT" "may only send"

n=106
for unsure in re_forbidden_1 re_limited_1 down; do
  n=$((n + 1))
  mailed "u$n" "192.0.2.$n"
  key="$unsure"
  [ "$unsure" != down ] || { key=re_unchecked_1; touch "$WORK/resend_down"; }
  do_create "u$n" "$(asks "192.0.2.$n" "$key" n)"
  check "$unsure: no refusal: it asks, and a no saves nothing" "$STATUS:$([ -e "$S/opt/.env" ] || echo none)" 1:none
  contains "  asking whether to go on" "$OUT" "Go on with it unchecked?"
  case "$unsure" in
    re_forbidden_1) contains "  saying what it answered" "$OUT" "Resend answered 403, and it is not known whether the key works" ;;
    re_limited_1) contains "  saying what it answered" "$OUT" "Resend answered 429, and it is not known whether the key works" ;;
    *) contains "  saying that it did not answer" "$OUT" "Resend did not answer" ;;
  esac
  do_create "u$n" "$(asks "192.0.2.$n" "$key" y "$FROM" "${after[@]}")"
  check "  and a yes takes it" "$STATUS:$(mail_of "$S")" "0:$key|$FROM"
  rm -f "$WORK/resend_down"
done

for domain in pending.example.org absent.example.net; do
  n=$((n + 1))
  mailed "d$n" "192.0.2.$n"
  do_create "d$n" "$(asks "192.0.2.$n" "$RS_KEY" "red@$domain" n)"
  check "$domain: said not to be verified, and it can be left" "$STATUS:$([ -e "$S/opt/.env" ] || echo none)" 1:none
  contains "  said" "$OUT" "Resend says that the domain $domain is not verified"
  do_create "d$n" "$(asks "192.0.2.$n" "$RS_KEY" "red@$domain" y "${after[@]}")"
  check "  or one goes on" "$STATUS:$(mail_of "$S")" "0:$RS_KEY|red@$domain"
done

EXTRA+=(TEJENTE_FLEET_RESEND_API=https://api.example.org)
mailed m7 192.0.2.120
do_create over "$(asks 192.0.2.120 "$RS_KEY" "$FROM" "${after[@]}")"
check "another address of Resend is refused, and nothing is asked there" "$STATUS:$(grep -c example.org/domains "$WORK/resend_asked" || true)" 1:0
contains "  as only for the tests" "$OUT" "TEJENTE_FLEET_RESEND_API"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_RESEND_API=http://127.0.0.1:9)
do_create over "$(asks 192.0.2.120 "$RS_KEY" "$FROM" "${after[@]}")"
check "  and one of this computer is taken" "$STATUS:$(tail -n 1 "$WORK/resend_asked")" "0:http://127.0.0.1:9/domains?limit=100"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE")

echo "== Are they stored?"
mailed m8 192.0.2.121
do_create stored "$(asks 192.0.2.121 '' hetzner backblaze y y '' no)"
check "an empty answer and a no ask again, and the end of the input stops it" \
  "$STATUS:$(field_of stored step):$(times_in "$OUT" 'Are they stored? (yes)')" 1:recovery:3
contains "  with the step not recorded" "$OUT" "not recorded as stored"
lacks "  and nothing said of money, on a server of one's own" "$OUT" "costs money"
do_create stored "$(printf '%s\n' y '' '' yes)"
check "  and yes, after others, goes on" "$STATUS:$(field_of stored step):$(times_in "$OUT" 'Are they stored? (yes)')" 0:done:3

mailed m9 192.0.2.122
at_terminal create ctrlc <<<"$(asks 192.0.2.122 '' hetzner backblaze y y $'\003')"
check "Ctrl-C at the question records nothing" \
  "$([ "$STATUS" != 0 ] && echo stopped):$(field_of ctrlc step):$(times_in "$OUT" 'Are they stored? (yes)')" stopped:recovery:1
[ "$(field_of ctrlc step)" = recovery ] || echo "$OUT"

echo "== config resend"
: >"$M/state/calls"
# but for the line of OAuth that `tejente config set` adds when the mail is configured
env_now() { grep -v '^TEJENTE_OAUTH_NETWORKS=' "$M/opt/.env" | sha256sum; }
config() { run c "$F" "$1
." config shop resend "${@:2}"; }
kept_env="$(env_now)"
config "$(printf 'y\n%s\n%s' re_refused_2 "$FROM")"
check "a refused key is not saved" "$STATUS:$(env_now)" "1:$kept_env"
config "$(printf 'y\n%s\n%s' re_new_1 'red@')"
check "  nor is a key without a sender" "$STATUS:$(env_now)" "1:$kept_env"
config "$(printf 'y\n\n')"
check "  nor an empty one" "$STATUS:$(env_now)" "1:$kept_env"
touch "$M/state/fail_mail_key"
config "$(printf 'y\n%s\n%s' re_new_1 other@example.org)"
check "when the second value cannot be set, neither is" "$STATUS:$(env_now)" "1:$kept_env"
check "  with no restart" "$(grep -c '^tejente restart' "$M/state/calls" || true)" 0
check "  and the sender put back by tejente, with no copy of .env" \
  "$(grep -c '^tejente config set TEJENTE_MAIL_FROM' "$M/state/calls"):$(find "$M/opt" -name '*before-mail*' | wc -l | tr -d ' ')" 2:0
contains "  saying that the mail did not change" "$OUT" "the mail was not changed"
echo lost >"$M/state/cut_mail"
config "$(printf 'y\n%s\n%s' re_new_1 other@example.org)"
check "  also when the connection was lost meanwhile" "$STATUS:$(env_now)" "1:$kept_env"
rm "$M/state/cut_mail"

# a sender with what a shell and .env treat apart
odd='Téjente '"'"'la red'"'"' "x" $HOME `id` # 1 <red@example.org>'
printf '%s\n' "$odd" | TEJENTE_HOME="$M/opt" "${SHELL_WORDS[@]}" "$FLEET_DIR/../tejente" config set TEJENTE_MAIL_FROM --stdin >/dev/null 2>&1
odd_env="$(env_now)"
config "$(printf 'y\n%s\n%s' re_new_1 other@example.org)"
check "  a sender with quotes, \$, # and accents is put back as it was" "$STATUS:$(env_now)" "1:$odd_env"
for bad in 'TEJENTE_MAIL_FROM="Red $NAME <red@example.org>"' "TEJENTE_MAIL_FROM='smtp://a@example.org'"; do
  cp "$M/opt/.env" "$WORK/env_before"
  { grep -v '^TEJENTE_MAIL_FROM=' "$WORK/env_before"; printf '%s\n' "$bad"; } >"$M/opt/.env"
  bad_env="$(env_now)"
  : >"$M/state/calls"
  config "$(printf 'y\n%s\n%s' re_new_1 other@example.org)"
  check "  one that cannot be read exactly: nothing is set" \
    "$STATUS:$(env_now):$(grep -c 'config set' "$M/state/calls" || true)" "1:$bad_env:0"
  contains "    saying so" "$OUT" "cannot be read exactly"
  cp "$WORK/env_before" "$M/opt/.env"
done
config "$(printf 'y\ny')" --clear
config "$(printf 'y\n%s\n%s' re_new_1 other@example.org)"
check "  with no sender before, none is left" "$STATUS:$(mail_of "$M")" "1:|"
rm "$M/state/fail_mail_key"
config "$(printf 'y\n%s\n%s' re_new_0 "$FROM")"

touch "$M/state/fail_mail_key" "$M/state/fail_undo"
: >"$M/state/calls"
config "$(printf 'y\n%s\n%s' re_new_1 other@example.org)"
check "an undo that fails too: said, with no restart" \
  "$STATUS:$(mail_of "$M"):$(grep -c '^tejente restart' "$M/state/calls" || true)" "1:re_new_0|other@example.org:0"
contains "  what is left" "$OUT" "other@example.org, is on the server"
contains "  and what to run" "$OUT" "'tejente-fleet config shop resend' again"
rm "$M/state/fail_mail_key" "$M/state/fail_undo" "$M/state/fail_mail_from"
config "$(printf 'y\ny')" --clear
touch "$M/state/fail_mail_key" "$M/state/fail_undo"
config "$(printf 'y\n%s\n%s' re_new_1 other@example.org)"
check "  also with no sender before" "$STATUS:$(mail_of "$M")" "1:|other@example.org"
contains "    what is left" "$OUT" "the server has a sender and no"
contains "    and what to run" "$OUT" "'tejente-fleet config shop resend --clear'"
rm "$M/state/fail_mail_key" "$M/state/fail_undo" "$M/state/fail_mail_from"

config "$(printf 'y\n%s\n%s' re_new_0 "$FROM")"
for locked in TEJENTE_MAIL_FROM RESEND_API_KEY; do
  sed -i.bak 's/^TEJENTE_TAG=.*/TEJENTE_TAG=v1.0.0/' "$M/opt/.env" && rm "$M/opt/.env.bak"
  grep -q '^TEJENTE_TAG=' "$M/opt/.env" || echo TEJENTE_TAG=v1.0.0 >>"$M/opt/.env"
  echo "$locked" >"$M/state/locked_at"
  config "$(printf 'y\n%s\n%s' re_new_1 other@example.org)"
  check "another tejente holds the lock at $locked: what it wrote stays" \
    "$STATUS:$(grep '^TEJENTE_TAG=' "$M/opt/.env"):$(mail_of "$M" | grep -c "re_new_0|$FROM")" "1:TEJENTE_TAG=v9.9.9-other:1"
  contains "  saying so" "$OUT" "another tejente is running"
done
echo RESEND_API_KEY >"$M/state/locked_at"
config "$(printf 'y\ny')" --clear
check "  and with --clear" "$STATUS:$(grep '^TEJENTE_TAG=' "$M/opt/.env"):$(mail_of "$M")" "1:TEJENTE_TAG=v9.9.9-other:re_new_0|$FROM"

mv "$M/opt/.env" "$M/opt/env.kept"
ln -s env.kept "$M/opt/.env"
linked="$(env_now)"
config "$(printf 'y\n%s\n%s' re_new_1 other@example.org)"
check "an .env that is a symbolic link stays one, and as it was" \
  "$STATUS:$([ -L "$M/opt/.env" ] && echo link):$(env_now)" "1:link:$linked"
rm "$M/opt/.env"
mv "$M/opt/env.kept" "$M/opt/.env"

: >"$M/state/calls"
touch "$M/state/signal_mail"
config "$(printf 'y\n%s\n%s' re_new_4 other@example.org)"
check "a signal between the two values does not end the change" "$STATUS:$(mail_of "$M")" "0:re_new_4|other@example.org"
touch "$M/state/signal_mail"
config "$(printf 'y\ny')" --clear
check "  nor with --clear" "$STATUS:$(mail_of "$M")" "0:|"
config "$(printf 'y\n%s\n%s' re_new_0 "$FROM")"

touch "$M/state/fail_mail_from"
config "$(printf 'y\ny')" --clear
check "--clear whose second value fails: the key is gone" "$STATUS:$(mail_of "$M")" "1:|$FROM"
contains "  said" "$OUT" "the key is gone, and the sender remains"
contains "  and what to run" "$OUT" "'tejente-fleet config shop resend --clear' again"
rm "$M/state/fail_mail_from"
config "$(printf 'y\ny')" --clear
check "  which finishes it" "$STATUS:$(mail_of "$M")" "0:|"
config "$(printf 'y\n%s\n%s' re_new_0 "$FROM")"
: >"$M/state/calls"
config "$(printf 'y\n%s\n%s' re_new_1 other@example.org)"
check "both are changed" "$STATUS:$(mail_of "$M")" "0:re_new_1|other@example.org"
[ "$STATUS" = 0 ] || echo "$OUT"
check "  the sender first, so that no moment has a key with none, and one restart" \
  "$(grep -v 'config show' "$M/state/calls" | paste -sd'|' -)" \
  "tejente config set TEJENTE_MAIL_FROM --stdin|tejente config set RESEND_API_KEY --stdin|tejente restart"
contains "  saying the web stops" "$OUT" "stops for some seconds"
contains "  and that it is healthy" "$OUT" "healthy"
touch "$M/state/fail_restart"
config "$(printf 'y\n%s\n%s' re_new_2 "$FROM")"
check "  one that does not get healthy is said" "$STATUS:$(mail_of "$M")" "1:re_new_2|$FROM"
contains "  as such" "$OUT" "did not get healthy"
rm "$M/state/fail_restart"

: >"$M/state/calls"
kept_env="$(env_now)"
config "$(printf 'y\nn')" --clear
check "--clear asks, and a no keeps it" "$STATUS:$(env_now)" "0:$kept_env"
config "$(printf 'y\ny')" --clear
check "--clear takes both away" "$STATUS:$(grep -c -e "^RESEND_API_KEY=''\$" -e "^TEJENTE_MAIL_FROM=''\$" "$M/opt/.env")" 0:2
check "  the key first, so that no moment has one with no sender, and one restart" \
  "$(grep -v 'config show' "$M/state/calls" | paste -sd'|' -)" \
  "tejente config set RESEND_API_KEY --clear|tejente config set TEJENTE_MAIL_FROM --clear|tejente restart"
: >"$M/state/calls"
config y --clear
check "  again: there is nothing to take away" "$STATUS:$(grep -c -e restart -e 'config set' "$M/state/calls" || true)" 0:0
config "$(printf 'y\n%s\n%s' re_new_3 "$FROM")"
check "  and it is set again" "$STATUS:$(mail_of "$M")" "0:re_new_3|$FROM"

printf "TEJENTE_SMTP_HOST='smtp.example.org'\n" >>"$M/opt/.env"
: >"$M/state/calls"
kept_env="$(env_now)"
for arguments in '' --clear; do
  config "$(printf 'y\ny')" $arguments
  check "with an SMTP server, config resend $arguments changes nothing" "$STATUS:$(env_now):$(grep -c -e restart -e 'config set' "$M/state/calls" || true)" "1:$kept_env:0"
  contains "  saying so" "$OUT" "SMTP"
done
check "  with no lock left" "$([ -e "$F/instances/shop/lock.json" ] || echo free)" free
run c "$F" '' config shop resend --other
check "another option is not taken" "$STATUS" 1
contains "  help names it" "$(run c "$F" '' help; printf '%s' "$OUT")" "config <name> resend [--clear]"
check "no key of Resend in an argument, output or the folder" \
  "$(grep -rlF -e re_new_ -e "$RS_KEY" -e "$RS_SEND" "$ARGV" "$WORK"/servers/*/argv "$ALL_OUTPUT" "$F" 2>/dev/null)" ""

echo "== the key of this computer in a new droplet"
new_cloud keyed
new_fleet_of_droplets h
USE_SCRIPT="$CLOUD_CMD/tejente-fleet" CACHE="$CLOUD_CACHE" WITH_PATH="$CLOUD_BIN/path:$SSH_BIN"
EXTRA=(TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_DIGITALOCEAN_API="$CLOUD_API" TEJENTE_FLEET_SSH_WAIT_SECONDS=0)
cloud_run() { local who="$1" input="$2"; shift 2; run "$who" "$WORK/$who/fleet" "$input
." "$@"; }
KEYS_DIR="$WORK/h/home/.config/tejente-fleet/ssh"
mkdir -p "$KEYS_DIR"
chmod 700 "$KEYS_DIR"
ssh-keygen -q -t ed25519 -N '' -C tejente-fleet -f "$KEYS_DIR/id_ed25519"
jq --arg key "$(cut -d' ' -f1,2 "$KEYS_DIR/id_ed25519.pub") me@laptop" '.ssh_keys += [$key]' "$F/accounts/cloud.json" >"$WORK/account"
cp "$WORK/account" "$F/accounts/cloud.json"
git -C "$F" commit -qam "the key of this computer" && git -C "$F" push -q
new_droplet_server k1 shop.example.org
touch "$S/state/keys"
mkdir -p "$S/.ssh"
cp "$KEYS_DIR/id_ed25519.pub" "$S/.ssh/authorized_keys"
# stopped at "Are they stored?", which is an interruption after the droplet was made
cloud_run h "$(printf '%s\n' '' "$EMAIL" "$OR_KEY" '' backblaze y y '')" create shop
check "the droplet is entered with the key of this computer" "$STATUS:$(field_of shop step)" 1:recovery
[ "$(field_of shop step)" = recovery ] || echo "$OUT"
lacks "  with no offer of prepare" "$OUT" "Prepare the server now"
check "  and it is remembered" "$(cat "$KEYS_DIR"/servers/root@"$IP"_22 2>/dev/null)" "$KEYS_DIR/id_ed25519"
warned="$(sed -n '/^warning: .*tejente-fleet create shop/,$p' <<<"$OUT")"
contains "the warning of an interrupted create begins with how to go on" "$(head -n 1 <<<"$warned")" "warning: 'tejente-fleet create shop' goes on"
contains "  then what may cost money" "$warned" "costs money"
contains "  and how to remove it" "$warned" "tejente-fleet destroy shop"
check "  said once" "$(times_in "$OUT" 'costs money until')" 1
cloud_run h "$(printf '%s\n' y yes)" create shop
check "  and running it again goes on" "$STATUS:$(field_of shop step)" 0:done

new_cloud unkeyed
new_fleet_of_droplets i
new_droplet_server k2 shop.example.org
cloud_run i "$(printf '%s\n' '' "$EMAIL" "$OR_KEY" '' backblaze)" create shop
check "an interruption before anything is made" "$STATUS:$(droplets)" 1:0
lacks "  says nothing of money" "$OUT" "costs money until"
mkdir -p "$WORK/i/home/.config/tejente-fleet/ssh"
ssh-keygen -q -t ed25519 -N '' -C tejente-fleet -f "$WORK/i/home/.config/tejente-fleet/ssh/id_ed25519"
touch "$S/state/keys"
cloud_run i "$(droplet_answers '')" create shop
check "a key that the account does not have is not used: as before" "$STATUS" 1
contains "  offering prepare" "$OUT" "Prepare the server now"
check "  and not remembered" "$([ -e "$WORK/i/home/.config/tejente-fleet/ssh/servers" ] || echo none)" none

# a droplet that an earlier run made, stopped at the question of the host key: <cloud> <person> <stand-in>
made_before() {
  new_cloud "$1"
  new_fleet_of_droplets "$2"
  mkdir -p "$WORK/$2/home/.config/tejente-fleet/ssh"
  MINE="$WORK/$2/home/.config/tejente-fleet/ssh/id_ed25519"
  ssh-keygen -q -t ed25519 -N '' -C tejente-fleet -f "$MINE"
  jq --arg key "$(cut -d' ' -f1,2 "$MINE.pub")" '.ssh_keys += [$key]' "$F/accounts/cloud.json" >"$WORK/account"
  cp "$WORK/account" "$F/accounts/cloud.json"
  git -C "$F" commit -qam key && git -C "$F" push -q
  new_droplet_server "$3" shop.example.org
  touch "$S/state/keys"
  mkdir -p "$S/.ssh"
  cp "$MINE.pub" "$S/.ssh/authorized_keys"
  cloud_run "$2" "$(printf '%s\n' shop.example.org "$EMAIL" "$OR_KEY" '' backblaze y n)" create shop
  check "a run stops with the droplet made and nothing remembered" \
    "$STATUS:$(droplets):$([ -e "${MINE%/*}/servers" ] || echo none)" 1:1:none
}
made_before earlier k k4
cloud_run k "$(printf '%s\n' "$OR_KEY" '' backblaze y '')" create shop
check "  the next one enters it with the key of this computer" "$STATUS:$(field_of shop step)" 1:recovery
check "  and remembers it" "$(cat "${MINE%/*}"/servers/root@"$IP"_22 2>/dev/null)" "$MINE"
made_before shut l k5
: >"$S/.ssh/authorized_keys"
cloud_run l "$(printf '%s\n' "$OR_KEY" '' backblaze y)" create shop
check "  a droplet that the key does not enter is not remembered with it" \
  "$STATUS:$([ -e "${MINE%/*}/servers" ] || echo none)" 1:none
contains "  and prepare is offered" "$OUT" "Prepare the server now"

new_cloud forced
new_fleet_of_droplets j
new_droplet_server k3 shop.example.org
mkdir -p "$WORK/j/home/.config/tejente-fleet/ssh"
ssh-keygen -q -t ed25519 -N '' -C tejente-fleet -f "$WORK/j/home/.config/tejente-fleet/ssh/id_ed25519"
ssh-keygen -q -t ed25519 -N '' -C other -f "$WORK/forced_key"
jq --arg key "$(cut -d' ' -f1,2 "$WORK/j/home/.config/tejente-fleet/ssh/id_ed25519.pub")" '.ssh_keys += [$key]' "$F/accounts/cloud.json" >"$WORK/account"
cp "$WORK/account" "$F/accounts/cloud.json"
git -C "$F" commit -qam key && git -C "$F" push -q
EXTRA+=(TEJENTE_FLEET_SSH_IDENTITY="$WORK/forced_key")
cloud_run j "$(droplet_answers '')" create shop
check "TEJENTE_FLEET_SSH_IDENTITY wins: it is the one used" \
  "$STATUS:$(grep '^ssh ' "$ARGV" | tail -n 1 | grep -c -- "-i $WORK/forced_key"):$([ -e "$WORK/j/home/.config/tejente-fleet/ssh/servers" ] || echo none)" 0:1:none
fi

echo "== no secret anywhere it should not be"
# every record of the part and every history, the output of every run, and the arguments of every program
{
  find "$WORK" \( -name home -o -name cache -o -name 'cache-*' \) -prune -o -type f -name '*.json' -exec cat {} +
  find "$WORK" \( -name .git -o -name '*.git' \) -type d -prune -print | while IFS= read -r repository; do
    git -C "$repository" log --all -p 2>/dev/null || true
  done
} >"$WORK/written"
check "there is something to search" "$([ -s "$WORK/written" ] && [ -s "$ALL_OUTPUT" ] && [ -s "$ARGV" ] && echo yes)" yes
found=""
for secret in "${SECRETS[@]}"; do
  for form in "$secret" "$(printf '%s' "$secret" | base64 | tr -d '\n')"; do
    for where in "$WORK/written" "$ALL_OUTPUT" "$ARGV"; do
      ! grep -qF -e "$form" "$where" || found="$found ${where##*/}"
    done
  done
done
check "no secret in a folder, its history, an argument or the output (${#SECRETS[@]} values)" "$found" ""
exit "$failed"

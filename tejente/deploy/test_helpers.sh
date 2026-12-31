# shellcheck shell=bash
# Shared by the tests of the installer and of the `tejente` command: a PATH with only the tools a server has,
# each one recording its arguments, so that a test can prove that no secret reached the process list.

# shellcheck disable=SC2034  # read by the tests that source this file
failed=0
check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$3', got '$2'"; failed=1; fi
}
# contains <name> <text> <substring>
contains() {
  case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: '$3' is not in: $2"; failed=1 ;; esac
}
lacks() {
  case "$2" in *"$3"*) echo "FAIL $1: found '$3'"; failed=1 ;; *) echo "ok   $1" ;; esac
}

# tool_path <directory>: shims of the real tools, which log their arguments to <directory>/../argv. They are those
# of the system, or the ones that TOOL_PATH_FROM finds first
tool_path() {
  local bin="$1" tool real
  mkdir -p "$bin"
  for tool in awk base64 cat chmod cmp cp cut date dd dirname env find flock grep head id install ln ls mkdir mktemp mv od \
    readlink rm rmdir sed sh sha256sum sleep sort ssh-keygen stat stty tail tar tee touch tr uname wc df grep uniq; do
    # only the tools of the system: a wrapper found on the PATH of the test could call the shim back
    real="$(PATH="${TOOL_PATH_FROM:-/usr/bin:/bin}" command -v "$tool")" || continue
    printf '#!/bin/sh\nprintf "%%s\\n" "%s $*" >>"%s"\nexec "%s" "$@"\n' "$tool" "$bin/../argv" "$real" >"$bin/$tool"
    chmod +x "$bin/$tool"
  done
}

# A stand-in for `docker`, in <directory>/docker, that records each call and its environment.
# Its behaviour comes from files of <state>: engine, compose_version, volumes, config_status, config_output,
# up_status, up_output (what `up` writes), db_status (of the database alone), psql_status, rpc_output, daemon_status, and for backup, restore and update: image (the one the application
# container runs), app_state (stopped when it is), vault/ (the files of the volume), dump_status, tar_status,
# check_status, restore_status, vault_status and pull_status. A restore leaves what it was given in sql,
# restored_dump and restored_vault.tar. While the file stall exists, `docker volume` writes its process id to
# holding and does not return: an installer stays inside its lock. A stand-in for docker is run by every shell,
# unlike one for a tool that busybox ash has built in.
docker_stub() {
  local bin="$1" state="$2"
  mkdir -p "$state"
  printf "#!/bin/sh\nstate='%s'\n" "$state" >"$bin/docker"
  cat >>"$bin/docker" <<'STUB'
printf 'docker %s\n' "$*" >>"$state/calls"
printf 'docker %s\n' "$*" >>"$state/argv"
get() { if [ -f "$state/$1" ]; then cat "$state/$1"; else printf '%s' "$2"; fi; }
case "$1" in
  version) get engine 29.1.0; echo; exit "$(get daemon_status 0)" ;;
  volume)
    [ ! -f "$state/stall" ] || { echo "$$" >"$state/holding"; exec sleep 60; }
    get volumes ''
    exit 0
    ;;
  inspect)
    case "$*" in
      *Health*) get health ''; echo ;;
      *) get image ghcr.io/tejente/tejente:v9.8.7; echo ;;
    esac
    exit 0
    ;;
  pull) exit "$(get pull_status 0)" ;;
  run)
    # the dump is read whole, on its own
    cat >/dev/null
    exit "$(get check_status 0)"
    ;;
  compose)
    shift
    env >"$state/compose_env"
    while [ $# -gt 0 ]; do
      case "$1" in
        --project-directory | --env-file | -f | -p) shift 2 ;;
        *) break ;;
      esac
    done
    case "$1" in
      version) get compose_version 2.40.0; echo ;;
      config) get config_output ''; exit "$(get config_status 0)" ;;
      up)
        # `up ... db` starts the database alone, which up_status does not touch
        case " $* " in *" db ") exit "$(get db_status 0)" ;; esac
        [ ! -f "$state/stall_up" ] || { echo "$$" >"$state/holding"; exec sleep 60; }
        status="$(get up_status 0)"
        # the hundreds of lines that pulling images writes
        get up_output ''
        [ "$status" != 0 ] || echo running >"$state/app_state"
        exit "$status"
        ;;
      stop) echo stopped >"$state/app_state" ;;
      exec)
        case " $* " in
          *" pg_dump "*)
            [ ! -f "$state/stall_dump" ] || { echo "$$" >"$state/holding"; exec sleep 60; }
            # until the reader of the output has gone
            if [ -f "$state/slow_dump" ]; then
              waited=0
              while [ ! -f "$state/reader_gone" ] && [ "$waited" -lt 600 ]; do sleep 0.1; waited=$((waited + 1)); done
            fi
            printf 'PGDMP of the stand-in\n'
            exit "$(get dump_status 0)"
            ;;
          *" pg_restore "*)
            [ ! -f "$state/stall_restore" ] || { echo "$$" >"$state/holding"; exec sleep 60; }
            cat >"$state/restored_dump"
            exit "$(get restore_status 0)"
            ;;
          *" psql "*)
            cat >>"$state/sql"
            exit "$(get psql_status 0)"
            ;;
          *) get rpc_output TEJENTE_ADMIN_OK; echo ;;
        esac
        ;;
      run)
        case " $* " in
          *" -cf - "*)
            mkdir -p "$state/vault"
            /bin/tar -C "$state/vault" -cf - .
            exit "$(get tar_status 0)"
            ;;
          *)
            cat >"$state/restored_vault.tar"
            exit "$(get vault_status 0)"
            ;;
        esac
        ;;
      ps)
        case " $* " in
          *" -q "*)
            case " $* " in
              *" running "*" app "*) [ "$(get app_state running)" != running ] || echo app-container ;;
              *" restarting "*" app "*) [ "$(get app_state running)" != restarting ] || echo app-container ;;
              *" restarting "*) ;;
              *) echo app-container ;;
            esac
            ;;
          *) echo 'NAME STATUS' ;;
        esac
        ;;
    esac
    ;;
esac
exit 0
STUB
  chmod +x "$bin/docker"
}

# on_tty <script of answers> <command...>: runs the command on a pseudo terminal and answers its questions.
# The script has one "text expected<TAB>answer" per line. Prints everything the terminal showed; exits with
# the status of the command, or 99 when it does not end in time.
on_tty() {
  python3 -I - "$@" <<'PY'
import os, pty, select, sys, time

answers = [line.split("\t", 1) for line in sys.argv[1].split("\n") if line]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[2], sys.argv[2:])

seen, mark, deadline = b"", 0, time.time() + 60
while True:
    if time.time() > deadline:
        os.kill(pid, 9)
        sys.stdout.buffer.write(seen + b"\n[timeout waiting on the terminal]\n")
        sys.exit(99)
    if select.select([fd], [], [], 0.2)[0]:
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            break
        if not chunk:
            break
        seen += chunk
    if answers and answers[0][0].encode() in seen[mark:]:
        expected, answer = answers.pop(0)
        mark = seen.index(expected.encode(), mark) + len(expected.encode())
        time.sleep(0.3)  # the command turns echo off around the time it prints the question
        os.write(fd, answer.encode() + b"\n")
_, status = os.waitpid(pid, 0)
sys.stdout.buffer.write(seen)
sys.exit(os.waitstatus_to_exitcode(status))
PY
}

# Stand-ins for what the nightly backups use (INS18-INS21): `curl`, which downloads the programs from
# <state>/fixtures and receives the notices, `systemctl`, `uname`, `sha256sum`, and the archives of `rclone` and
# `age`, which hold shell stand-ins of the two programs. The `sha256sum` one answers for those fixtures with the
# checksum that <command> pins, so that the command is tested as it is. Call it after tool_path and docker_stub.
#
# Behaviour comes from files of <state>: machine, download_status, notice_status, age_status, systemctl_status,
# and for each destination, named after the host of its endpoint (`aws` with none): down_<host>, badkey_<host>,
# writeonly_<host> and short_<host>. What is uploaded is kept in <state>/store/<host>/.
backup_stubs() {
  local bin="$1" state="$2" command="$3" real tool
  mkdir -p "$state/fixtures" "$state/programs"
  for tool in unzip gzip python3; do
    real="$(PATH=/usr/bin:/bin command -v "$tool")" || continue
    printf '#!/bin/sh\nprintf "%%s\\n" "%s $*" >>"%s"\nexec "%s" "$@"\n' "$tool" "$bin/../argv" "$real" >"$bin/$tool"
    chmod +x "$bin/$tool"
  done

  printf "#!/bin/sh\nstate='%s'\n" "$state" >"$state/programs/rclone"
  cat >>"$state/programs/rclone" <<'STUB'
printf 'rclone %s\n' "$*" >>"$state/calls"
printf 'rclone %s\n' "$*" >>"$state/argv"
# what reaches it by the environment, where the credentials must be
env | grep '^RCLONE_' >>"$state/rclone_env"
while [ $# -gt 0 ] && [ "$1" != copyto ] && [ "$1" != lsf ]; do shift; done
action="$1"
while [ $# -gt 0 ]; do
  case "$1" in DEST:*) target="${1#DEST:}" ;; /*) source="$1" ;; esac
  shift
done
host="${RCLONE_CONFIG_DEST_ENDPOINT:-//aws}"
host="${host#*//}"
host="${host%%[:/]*}"
error() { echo "ERROR : operation error S3: api error $1" >&2; exit 1; }
[ ! -f "$state/down_$host" ] || error "request send failed: dial tcp: connect: connection refused"
[ ! -f "$state/badkey_$host" ] ||
  error "SignatureDoesNotMatch: $RCLONE_CONFIG_DEST_ACCESS_KEY_ID $RCLONE_CONFIG_DEST_SECRET_ACCESS_KEY"
file="$state/store/$host/$target"
case "$action" in
  copyto)
    mkdir -p "${file%/*}"
    cp "$source" "$file"
    [ ! -f "$state/short_$host" ] || echo short >"$file"
    ;;
  lsf)
    [ ! -f "$state/writeonly_$host" ] || error "AccessDenied: Access Denied."
    [ ! -f "$file" ] || wc -c <"$file" | tr -d ' '
    ;;
esac
exit 0
STUB

  printf "#!/bin/sh\nstate='%s'\n" "$state" >"$state/programs/age"
  cat >>"$state/programs/age" <<'STUB'
printf 'age %s\n' "$*" >>"$state/calls"
printf 'age %s\n' "$*" >>"$state/argv"
recipient="" out="" in=""
while [ $# -gt 0 ]; do
  case "$1" in
    -r) recipient="$2"; shift ;;
    -o) out="$2"; shift ;;
    *) in="$1" ;;
  esac
  shift
done
case "$recipient" in *zzzzzzzz*) echo "age: error: malformed recipient" >&2; exit 1 ;; esac
[ -n "$in" ] || { cat >/dev/null; exit 0; }
cat "$state/app_state" >"$state/app_state_at_encryption" 2>/dev/null || echo running >"$state/app_state_at_encryption"
if [ -f "$state/age_status" ]; then echo partial >"$out"; echo "age: error: no space left on device" >&2; exit 1; fi
{ echo "age-encryption.org/v1 stand-in"; cat "$in"; } >"$out"
STUB
  chmod +x "$state/programs/rclone" "$state/programs/age"

  python3 -I - "$state/programs" "$state/fixtures" <<'PY'
import sys, tarfile, zipfile

programs, fixtures = sys.argv[1], sys.argv[2]
for arch in ("amd64", "arm64"):
    name = f"rclone-v1.76.1-linux-{arch}"
    with zipfile.ZipFile(f"{fixtures}/{name}.zip", "w") as archive:
        archive.write(f"{programs}/rclone", f"{name}/rclone")
    with tarfile.open(f"{fixtures}/age-v1.4.0-linux-{arch}.tar.gz", "w:gz") as archive:
        archive.add(f"{programs}/age", "age/age")
PY
  # what the pinned checksums answer for, apart from what is served, which a test may change
  rm -rf "${state:?}/pristine"
  cp -R "$state/fixtures" "$state/pristine"

  printf "#!/bin/sh\nstate='%s'\ncommand_file='%s'\nreal='%s'\n" \
    "$state" "$command" "$(PATH=/usr/bin:/bin command -v sha256sum)" >"$bin/sha256sum"
  cat >>"$bin/sha256sum" <<'STUB'
printf 'sha256sum %s\n' "$*" >>"$state/argv"
pin() { sed -n "s/^$1=//p" "$command_file"; }
if [ $# -eq 1 ] && [ -f "$1" ]; then
  # the programs are one file for both architectures: the machine says which pin they answer
  machine=AMD64
  [ "$(cat "$state/machine" 2>/dev/null || echo x86_64)" != aarch64 ] || machine=ARM64
  for found in "$state/pristine/"*; do
    cmp -s "$1" "$found" || continue
    case "$found" in
      */rclone-*-amd64.zip) name=RCLONE_AMD64_SHA256 ;;
      */rclone-*-arm64.zip) name=RCLONE_ARM64_SHA256 ;;
      */age-*-amd64.tar.gz) name=AGE_AMD64_SHA256 ;;
      *) name=AGE_ARM64_SHA256 ;;
    esac
    printf '%s  %s\n' "$(pin "$name")" "$1"
    exit 0
  done
  for program in rclone age; do
    cmp -s "$1" "$state/programs/$program" || continue
    upper=AGE
    [ "$program" = age ] || upper=RCLONE
    printf '%s  %s\n' "$(pin "${upper}_${machine}_BINARY_SHA256")" "$1"
    exit 0
  done
fi
exec "$real" "$@"
STUB

  printf "#!/bin/sh\nstate='%s'\n" "$state" >"$bin/curl"
  cat >>"$bin/curl" <<'STUB'
printf 'curl %s\n' "$*" >>"$state/calls"
printf 'curl %s\n' "$*" >>"$state/argv"
out="" url="" config=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift ;;
    --config) [ "$2" != - ] || config=yes; shift ;;
    https://*) url="$1" ;;
  esac
  shift
done
if [ -n "$config" ]; then
  sed -n 's/^url = "\(.*\)"$/\1/p' >>"$state/notices"
  cat "$state/app_state" 2>/dev/null >>"$state/app_state_at_notice" || echo running >>"$state/app_state_at_notice"
  exit "$(cat "$state/notice_status" 2>/dev/null || echo 0)"
fi
[ ! -f "$state/download_status" ] || exit "$(cat "$state/download_status")"
printf '%s\n' "$url" >>"$state/downloads"
cp "$state/fixtures/${url##*/}" "$out"
STUB

  printf "#!/bin/sh\nstate='%s'\n" "$state" >"$bin/systemctl"
  cat >>"$bin/systemctl" <<'STUB'
printf 'systemctl %s\n' "$*" >>"$state/calls"
printf 'systemctl %s\n' "$*" >>"$state/argv"
exit "$(cat "$state/systemctl_status" 2>/dev/null || echo 0)"
STUB

  printf "#!/bin/sh\nstate='%s'\nreal='%s'\n" "$state" "$(PATH=/usr/bin:/bin command -v uname)" >"$bin/uname"
  cat >>"$bin/uname" <<'STUB'
if [ "${1:-}" = -m ] && [ -f "$state/machine" ]; then cat "$state/machine"; exit 0; fi
exec "$real" "$@"
STUB
  chmod +x "$bin/sha256sum" "$bin/curl" "$bin/systemctl" "$bin/uname"
}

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

# tool_path <directory>: shims of the real tools, which log their arguments to <directory>/../argv
tool_path() {
  local bin="$1" tool real
  mkdir -p "$bin"
  for tool in awk base64 cat chmod cmp cp cut date dirname env find flock grep head id install ln ls mkdir mktemp mv od \
    readlink rm rmdir sed sh sha256sum sleep sort stat stty tail tar tee touch tr uname wc df grep uniq; do
    # only the tools of the system: a wrapper found on the PATH of the test could call the shim back
    real="$(PATH=/usr/bin:/bin command -v "$tool")" || continue
    printf '#!/bin/sh\nprintf "%%s\\n" "%s $*" >>"%s"\nexec "%s" "$@"\n' "$tool" "$bin/../argv" "$real" >"$bin/$tool"
    chmod +x "$bin/$tool"
  done
}

# A stand-in for `docker`, in <directory>/docker, that records each call and its environment.
# Its behaviour comes from files of <state>: engine, compose_version, volumes, config_status, config_output,
# up_status, rpc_output, daemon_status, and for backup, restore and update: image (the one the application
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
        case " $* " in *" db ") exit 0 ;; esac
        [ ! -f "$state/stall_up" ] || { echo "$$" >"$state/holding"; exec sleep 60; }
        status="$(get up_status 0)"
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
            cat >"$state/restored_dump"
            exit "$(get restore_status 0)"
            ;;
          *" psql "*) cat >>"$state/sql" ;;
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

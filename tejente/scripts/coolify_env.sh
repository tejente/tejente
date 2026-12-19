#!/usr/bin/env bash
# Copies the variables of .env to a Coolify application, replacing those that only work locally.
# The internal URL of the Postgres goes to DATABASE_DIRECT_URL (LISTEN and migrations) and to DATABASE_URL,
# unless the application's DATABASE_URL already points somewhere else (PgBouncer): then it is left as it is.
# Values are never printed.
#
#   scripts/coolify_env.sh --check                    # list the variable names, send nothing
#   PUBLIC_URL=https://… scripts/coolify_env.sh <app-uuid> <db-uuid>   # send them
#
# Needs API_COOLIFY and URL_COOLIFY (read from ~/.zshrc when not exported).
set -euo pipefail
cd "$(dirname "$0")/.."

[ -f .env ] || { echo "no .env here"; exit 1; }
if [ -z "${API_COOLIFY:-}" ] || [ -z "${URL_COOLIFY:-}" ]; then
  eval "$(grep -E '^export (API_COOLIFY|URL_COOLIFY)=' "$HOME/.zshrc")"
fi
export API_COOLIFY URL_COOLIFY
export PUBLIC_URL="${PUBLIC_URL:-}"

KEYS="$(sed -nE 's/^[[:space:]]*([A-Z_][A-Z0-9_]*)=.*/\1/p' .env | sort -u | tr '\n' ' ')"
# the connection budget (ADR-075) is also sent when it is only exported in the shell
KEYS="$KEYS TEJENTE_POOL_BUDGET TEJENTE_POOL_KNOWLEDGE TEJENTE_POOL_ACCOUNTS TEJENTE_POOL_NETWORKS"
KEYS="$KEYS TEJENTE_DB_MAX_CONNECTIONS TEJENTE_DEPLOY_OVERLAP"
export KEYS
# the same way the Makefile reads .env, so quoted values arrive as the app sees them locally
set -a; . ./.env; set +a

exec python3 -I - "$@" <<'PY'
import json, os, sys, urllib.error, urllib.parse, urllib.request

args = sys.argv[1:]
values = {k: os.environ[k] for k in os.environ["KEYS"].split() if os.environ.get(k)}
values["TEJENTE_PUBLIC_URL"] = os.environ["PUBLIC_URL"]
values["TEJENTE_VAULT_DIR"] = "/data/vault"
values.pop("TEJENTE_START_POOLS", None)  # only for bin/migrate: the server would start without a database
values["DATABASE_DIRECT_URL"] = ""  # both database URLs come from Coolify below, never from .env

if args == ["--check"]:
    print("\n".join(sorted(values)))
    sys.exit(0)
if len(args) != 2:
    sys.exit("usage: coolify_env.sh --check | <app-uuid> <db-uuid>")

app, db = args
if not os.environ["PUBLIC_URL"]:
    sys.exit("set PUBLIC_URL to the public address of the application; nothing was sent")
base = os.environ["URL_COOLIFY"].rstrip("/") + "/api/v1"


def call(method, path, body=None):
    request = urllib.request.Request(
        base + path,
        method=method,
        data=None if body is None else json.dumps(body).encode(),
        headers={
            "Authorization": "Bearer " + os.environ["API_COOLIFY"],
            "Content-Type": "application/json",
            "Accept": "application/json",
            "User-Agent": "curl/8",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            return response.status, json.load(response)
    except urllib.error.HTTPError as error:
        try:
            message = json.load(error).get("message", "")
        except ValueError:
            message = ""
        return error.code, {"message": message}


status, database = call("GET", "/databases/" + db)
if status != 200 or not database.get("internal_db_url"):
    sys.exit(f"could not read the database URL (HTTP {status}); the token needs read:sensitive")
internal_url = database["internal_db_url"]
values["DATABASE_DIRECT_URL"] = internal_url


def server(url):
    """(host, port) of a database URL. The errors never carry any part of the URL: it holds a password."""
    try:
        parts = urllib.parse.urlsplit(url)
        host, port = parts.hostname, parts.port or 5432
        # an unencoded / ? # in the password moves the "@" out of the address: "host" would be a credential
        if not host or "@" in parts.path + parts.query + parts.fragment:
            raise ValueError
    except ValueError:
        sys.exit("a database URL is malformed (percent-encode the special characters of its password); nothing was sent")
    return host, port


status, envs = call("GET", f"/applications/{app}/envs")
if status != 200 or not isinstance(envs, list):
    sys.exit(f"could not read the variables of the application (HTTP {status}); nothing was sent")
current = [e for e in envs if e.get("key") == "DATABASE_URL" and not e.get("is_preview")]
keep = False
if current:
    raw = current[0].get("real_value")
    if raw is None:
        raw = current[0].get("value")
    if raw is None:
        sys.exit("could not read the current DATABASE_URL (the token needs read:sensitive); nothing was sent")
    url = raw.strip().strip("'\"")
    if not url:
        sys.exit("the current DATABASE_URL is empty: set or delete it in Coolify and run again; nothing was sent")
    host, port = server(url)
    keep = (host, port) != server(internal_url)
if keep:
    values.pop("DATABASE_URL", None)
    shown = f"[{host}]" if ":" in host else host
    print(f"kept: DATABASE_URL already points to {shown}:{port}, not to this Postgres (PgBouncer)")
else:
    values["DATABASE_URL"] = internal_url


def payload(extra):
    return {"data": [{"key": k, "value": v, "is_literal": True, **extra} for k, v in sorted(values.items())]}


path = f"/applications/{app}/envs/bulk"
# secrets are only needed at run time; older Coolify versions refuse the flag
status, answer = call("PATCH", path, payload({"is_buildtime": False}))
if status == 422:
    status, answer = call("PATCH", path, payload({}))
if status not in (200, 201):
    sys.exit(f"Coolify answered HTTP {status}: {answer.get('message', '')}")
print("sent: " + " ".join(sorted(values)))
PY

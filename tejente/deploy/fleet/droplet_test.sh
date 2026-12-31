#!/usr/bin/env bash
# `tejente-fleet` against DigitalOcean for real (FL6): creates an instance with a subdomain of its own and a real
# certificate, signs in, backs it up, verifies the backup, destroys it and looks that nothing is left.
#
#   deploy/fleet/droplet_test.sh            costs money: it asks first, showing the price
#   deploy/fleet/droplet_test.sh --clean    lists what earlier runs left, and removes it after asking
#
# ONLY BY HAND, with an account of DigitalOcean that is only for tests: never in CI, which would need a token that
# spends money in a public repository. Nothing of the computer's keys, agent, keyring or Git configuration is used:
# each run has a directory of its own, in DROPLET_TEST_DIR or ~/.local/state/tejente-fleet-test.
#
# What it needs, from the environment (the guide: docs/FLEET.md, "Testing with a real droplet"):
#   DROPLET_TEST_TOKEN            the token of the test account
#   DROPLET_TEST_TOKEN_DNS        of the account of the DNS, when it is another
#   DROPLET_TEST_DOMAIN           a domain that the account of the DNS holds; the instance gets a subdomain
#   DROPLET_TEST_BUCKET           the store of the backups, with DROPLET_TEST_ENDPOINT (empty for Amazon S3),
#   DROPLET_TEST_STORE_REGION     DROPLET_TEST_STORE_REGION and DROPLET_TEST_PREFIX (may be empty)
#   DROPLET_TEST_WRITE_KEY_ID, DROPLET_TEST_WRITE_SECRET, DROPLET_TEST_READ_KEY_ID, DROPLET_TEST_READ_SECRET
#   DROPLET_TEST_REGION           of the droplet (fra1)
#   DROPLET_TEST_SIZE             of the droplet (s-2vcpu-4gb)
#   DROPLET_TEST_EMAIL            of the administrator (admin@<domain>)
#   DROPLET_TEST_RELEASE          the files of a release; without it, they are made from this checkout for
#   DROPLET_TEST_VERSION          this published version (the newest tag of the checkout)
#
# `create` is answered at the terminal: it asks as it asks anybody, and shows the password and the recovery key of
# the instance, which live only as long as the test. Nothing that tejente-fleet prints is kept: the report has
# the commit, the version and the result of each step.
#
# Everything it makes is named fleet-test-*, and the droplet has the tag fleet-test. Removal runs at the end, also
# after a failure or a signal, and takes only what this run made. What DigitalOcean does not let tag (reserved IP,
# firewall, record, SSH key) is known by that name, or, for an address, by being on a droplet of a test: it is
# written down before anything is removed, so that a later --clean still knows it. A test that leaves something
# says so, loudly, and nothing says that nothing is left while an address is on no droplet and nobody knows whose.
set -euo pipefail
set +x
umask 077
FLEET_DIR="$(cd "$(dirname "$0")" && pwd)"
FLEET="${DROPLET_TEST_FLEET:-$FLEET_DIR/tejente-fleet}"
TAG=fleet-test
BASE_DIR="${DROPLET_TEST_DIR:-${XDG_STATE_HOME:-${HOME:?}/.local/state}/tejente-fleet-test}"

say() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() {
  printf 'droplet_test: %s\n' "$*" >&2
  exit 1
}

usage() { say "usage: droplet_test.sh [--clean]"; }
MODE=run
case "${1:-}" in
  '') ;;
  --clean) MODE=clean ;;
  -h | --help) usage; exit 0 ;;
  *) usage >&2; exit 1 ;;
esac
[ $# -le 1 ] || { usage >&2; exit 1; }
[ -z "${GITHUB_ACTIONS:-}${CI:-}" ] || die "this spends money: it is run by hand, never in CI"

API=https://api.digitalocean.com PROTO=https
case "${TEJENTE_FLEET_DIGITALOCEAN_API:-}" in
  '') ;;
  http://127.0.0.1:*) API="$TEJENTE_FLEET_DIGITALOCEAN_API" PROTO=http ;;
  *) die "TEJENTE_FLEET_DIGITALOCEAN_API is only for the tests, as http://127.0.0.1:<port>" ;;
esac
for tool in curl jq git ssh-keygen; do command -v "$tool" >/dev/null 2>&1 || die "this computer lacks '$tool'"; done
TOKEN="${DROPLET_TEST_TOKEN:-}"
[ -n "$TOKEN" ] || die "set DROPLET_TEST_TOKEN to the token of the account for tests"
TOKEN_DNS="${DROPLET_TEST_TOKEN_DNS:-$TOKEN}"
DOMAIN="${DROPLET_TEST_DOMAIN:-}"
case "$DOMAIN" in '' | *[!a-z0-9.-]*) die "set DROPLET_TEST_DOMAIN to a domain of the account, in small letters" ;; esac
REGION="${DROPLET_TEST_REGION:-fra1}"
SIZE="${DROPLET_TEST_SIZE:-s-2vcpu-4gb}"

# ── The API ─────────────────────────────────────────────────────────────────────────────────────

# api <server|dns> <method> <path>: sets API_STATUS and API_BODY. The token goes by the input of curl
api() {
  local token="$TOKEN" answer
  [ "$1" != dns ] || token="$TOKEN_DNS"
  answer="$(printf 'header = "Authorization: Bearer %s"\n' "$token" |
    curl -q --config - --globoff -sS --proto "=$PROTO" --connect-timeout 20 --max-time 60 \
      -X "$2" -w '\n%{http_code}' "$API$3")" || answer=$'\n000'
  API_STATUS="${answer##*$'\n'}"
  API_BODY="${answer%$'\n'*}"
}
# listing <server|dns> <path> <jq filter>: the lines of the filter; fails when the API does not answer or there
# are more pages than one, since what is not seen cannot be said to be gone
listing() {
  local join='?'
  case "$2" in *\?*) join='&' ;; esac
  api "$1" GET "$2${join}per_page=200"
  [ "$API_STATUS" = 200 ] || { warn "DigitalOcean did not list $2 (HTTP $API_STATUS)"; return 1; }
  [ -z "$(printf '%s' "$API_BODY" | jq -r '.links.pages.next // empty')" ] ||
    { warn "$2 has more than 200: not all were looked at"; return 1; }
  printf '%s' "$API_BODY" | jq -r "$3"
}

# ── What a run left ─────────────────────────────────────────────────────────────────────────────

# remember <address>...: written in $ADDRESSES, the file of this run or of --clean
remember() {
  local address
  for address in "$@"; do
    case "$address" in '' | *[!0-9.]*) continue ;; esac
    grep -qxF "$address" "$ADDRESSES" 2>/dev/null || printf '%s\n' "$address" >>"$ADDRESSES"
  done
}
# record_addresses <directory of a run>...: remembers the addresses that tejente-fleet wrote in the records
record_addresses() {
  local run record
  for run in "$@"; do
    for record in "$run"/fleet/instances/*/instance.json "$run"/fleet/archived/*/instance.json; do
      [ ! -f "$record" ] || remember "$(jq -r '.address // empty' "$record" 2>/dev/null || true)"
    done
  done
}
# the addresses that any run wrote down
known_addresses() { cat "$BASE_DIR"/addresses "$BASE_DIR"/*/addresses 2>/dev/null | tr '\n' ' ' || true; }
# those of this run
run_addresses() { cat "$RUN/addresses" 2>/dev/null | tr '\n' ' ' || true; }

# leftovers <name or "fleet-test-"> <addresses that may be removed> [addresses that other runs wrote down]: sets
# LEFT, what is to be removed, one "kind id description" a line; STRAY, the addresses on no droplet that no run
# knows; HELD, those that a run wrote down and DigitalOcean shows on a droplet that is not one of the test, as it
# may for a while after their droplet is gone; and EARLIER, those on no droplet that only another run knows. Fails when something could not be looked at. A name ending
# in "-" is every run
leftovers() {
  local match="$1" addresses="${2:-}" others="${3:-}" droplets listed ips code=0 id name
  LEFT="" STRAY="" HELD="" EARLIER=""
  droplets=""
  listed="$(listing server "/v2/droplets?tag_name=$TAG" '.droplets[] | "\(.id) \(.name)"')" || code=1
  while read -r id name; do
    [ -n "$id" ] && named "$name" "$match" && droplets+="droplet $id $name"$'\n'
    :
  done <<<"$listed"
  # an address is of a test when it is on one of those droplets, which is written down here, or when a run wrote it
  # down and it is on no droplet
  ips="$(listing server /v2/reserved_ips '.reserved_ips[] | "\(.ip) \(.droplet.id // "none")"')" || code=1
  local ip on
  while read -r ip on; do
    [ -n "$ip" ] || continue
    case $'\n'"$droplets" in
      *$'\n'"droplet $on "*)
        remember "$ip"
        LEFT+="ip $ip reserved IP on droplet $on"$'\n'
        ;;
      *)
        if [ "$on" != none ]; then
          case " $addresses " in *" $ip "*) HELD+="$ip " ;; esac
          continue
        fi
        case " $addresses " in
          *" $ip "*) LEFT+="ip $ip reserved IP on no droplet"$'\n' ;;
          *)
            case " $others " in
              *" $ip "*) EARLIER+="$ip " ;;
              *) STRAY+="$ip " ;;
            esac
            ;;
        esac
        ;;
    esac
  done <<<"$ips"
  local firewalls records keys
  firewalls="$(listing server /v2/firewalls '.firewalls[] | "\(.id) \(.name)"')" || code=1
  records="$(listing dns "/v2/domains/$DOMAIN/records?type=A" '.domain_records[] | select(.type == "A" or .type == null) | "\(.id) \(.name)"')" || code=1
  keys="$(listing server /v2/account/keys '.ssh_keys[] | "\(.fingerprint) \(.name)"')" || code=1
  while read -r id name; do
    [ -n "$id" ] && named "$name" "tejente-$match" && LEFT+="firewall $id $name"$'\n'
    :
  done <<<"$firewalls"
  while read -r id name; do
    [ -n "$id" ] && named "$name" "$match" && LEFT+="record $id $name.$DOMAIN"$'\n'
    :
  done <<<"$records"
  while read -r id name; do
    # "tejente-fleet <account> <number>", as tejente-fleet registers it; the account is named as the instance
    [ -n "$id" ] && named "${name#tejente-fleet }" "$match" key && LEFT+="key $id $name"$'\n'
    :
  done <<<"$keys"
  LEFT+="$droplets"
  return "$code"
}
# named <name> <match> [key]: the name is that one, or starts with it when the match ends in "-"
named() {
  case "$2" in
    *-) case "$1" in "$2"*) return 0 ;; esac ;;
    *)
      [ "$1" != "$2" ] || return 0
      if [ -n "${3:-}" ]; then case "$1" in "$2 "*) return 0 ;; esac fi
      ;;
  esac
  return 1
}

# delete <kind> <id>: whether it is gone
delete() {
  case "$1" in
    record) api dns DELETE "/v2/domains/$DOMAIN/records/$2" ;;
    ip) api server DELETE "/v2/reserved_ips/$2" ;;
    firewall) api server DELETE "/v2/firewalls/$2" ;;
    droplet) api server DELETE "/v2/droplets/$2" ;;
    key) api server DELETE "/v2/account/keys/$2" ;;
  esac
  case "$API_STATUS" in 204 | 404) return 0 ;; *) return 1 ;; esac
}
# remove_left: removes what LEFT lists, and adds to UNREMOVED every one that could not be removed. DigitalOcean may
# refuse an address while its droplet is there or going: those are tried again after the droplets
UNREMOVED=""
remove_left() {
  local kind what id rest refused="" try
  for kind in record ip firewall droplet key; do
    while read -r what id rest; do
      [ "$what" = "$kind" ] || continue
      if delete "$kind" "$id"; then
        say "Removed: $what $id $rest"
      elif [ "$kind" = ip ]; then
        refused+="$id "
      else
        warn "NOT removed (HTTP $API_STATUS): $what $id $rest"
        UNREMOVED+="$what $id $rest"$'\n'
      fi
    done <<<"$LEFT"
  done
  for id in $refused; do
    try=1
    until delete ip "$id"; do
      if [ "$try" -ge 6 ]; then
        warn "NOT removed (HTTP $API_STATUS): ip $id"
        UNREMOVED+="ip $id reserved IP"$'\n'
        break
      fi
      try=$((try + 1))
      sleep "${DROPLET_TEST_REMOVE_WAIT:-10}"
    done
    case "$API_STATUS" in 204 | 404) say "Removed: ip $id" ;; esac
  done
}

say_stray() {
  local ip
  for ip in $STRAY; do
    say "Reserved IP on no droplet, not known to be of a test: $ip. It may cost money: it is not removed here; look at
it in the panel, Networking > Reserved IPs."
  done
  for ip in $HELD; do
    say "Reserved IP of a test that DigitalOcean shows on a droplet which is not one: $ip. It may cost money: run
--clean again in a while, and look at it in the panel, Networking > Reserved IPs."
  done
}

still_costs() {
  printf '\n!!! SOMETHING MAY BE LEFT IN DIGITALOCEAN, AND IT STILL COSTS MONEY !!!\n' >&2
  [ -z "$UNREMOVED$LEFT" ] || printf '%s%s' "$UNREMOVED" "$LEFT" | sort -u >&2
  printf 'Run "%s --clean", and look in the panel: Droplets, Networking > Reserved IPs, Firewalls, Domains.\n' "$0" >&2
}

# ── --clean ─────────────────────────────────────────────────────────────────────────────────────

if [ "$MODE" = clean ]; then
  code=0
  mkdir -p "$BASE_DIR"
  ADDRESSES="$BASE_DIR/addresses"
  record_addresses "$BASE_DIR"/*
  leftovers fleet-test- "$(known_addresses)" || code=1
  if [ -n "$LEFT" ]; then
    say "Left by tests:"
    printf '%s' "$LEFT"
    printf 'Remove all of it? Type "remove": '
    read -r answer || answer=""
    [ "$answer" = remove ] || die "nothing was removed: what is listed still costs money"
    remove_left
    leftovers fleet-test- "$(known_addresses)" || code=1
    if [ -n "$UNREMOVED$LEFT" ] || [ "$code" != 0 ]; then
      say_stray
      still_costs
      exit 1
    fi
  fi
  [ "$code" = 0 ] || die "not everything could be looked at: it cannot be said that nothing is left"
  if [ -n "$STRAY$HELD" ]; then
    say_stray
    exit 1
  fi
  say "Nothing of a test is left: no droplet with the tag $TAG, nor anything named fleet-test-*, nor an address on no
droplet."
  exit 0
fi

# ── A run ───────────────────────────────────────────────────────────────────────────────────────

for name in BUCKET WRITE_KEY_ID WRITE_SECRET READ_KEY_ID READ_SECRET; do
  value="DROPLET_TEST_$name"
  [ -n "${!value:-}" ] || die "set $value: the test needs a store for the backups"
done
value=""
NAME="${DROPLET_TEST_NAME:-fleet-test-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')}"
case "${NAME#fleet-test-}" in
  "$NAME" | '' | *[!a-z0-9-]*) die "the name of a test instance is fleet-test- and small letters, digits or hyphens" ;;
esac

api server GET "/v2/sizes?per_page=200"
[ "$API_STATUS" = 200 ] || die "cannot read the price from DigitalOcean (HTTP $API_STATUS): nothing was made"
PRICE="$(printf '%s' "$API_BODY" | jq -r --arg size "$SIZE" --arg region "$REGION" \
  '.sizes[] | select(.slug == $size and .available and (.regions | index($region))) | .price_monthly // empty')"
[ -n "$PRICE" ] || die "DigitalOcean gives no price for $SIZE in $REGION: nothing was made"

say "This test makes a droplet $SIZE in $REGION, which costs $PRICE USD a month (billed by the hour or second), a
reserved IP and a firewall, and removes them at the end. It asks for a certificate to the authority, which limits
how many it gives a domain a week."
printf 'Type "spend" to go on: '
read -r answer || answer=""
[ "$answer" = spend ] || die "nothing was made"

RUN="$BASE_DIR/$NAME"
[ ! -e "$RUN" ] || die "$RUN is there already"
mkdir -p "$RUN/home" "$RUN/cache" "$RUN/tmp" "$RUN/fleet"
REPORT="$RUN/report.md"
ADDRESSES="$RUN/addresses"
STEPS=""
COMMIT="$(git -C "$FLEET_DIR" rev-parse HEAD 2>/dev/null || echo unknown)"
[ -z "$(git -C "$FLEET_DIR" status --porcelain 2>/dev/null)" ] || COMMIT="$COMMIT with changes that are not committed"
VERSION="${DROPLET_TEST_VERSION:-}"
RELEASE="${DROPLET_TEST_RELEASE:-}"
MADE="" FINISHED="" DESTROYED="" PHASE=preflight

record() { STEPS+="| $1 | $2 |"$'\n'; }
write_report() {
  {
    printf '# tejente-fleet: test with a real droplet\n\n'
    printf -- '- Date: %s\n- Commit: %s\n- tejente-fleet: %s\n- Tejente installed: %s\n' \
      "$(date -u +%Y-%m-%dT%H:%MZ)" "$COMMIT" "$("$FLEET" version 2>/dev/null || echo unknown)" "${VERSION:-unknown}"
    printf -- '- Instance: %s, %s in %s\n\n| Step | Result |\n|---|---|\n%s' "$NAME" "$SIZE" "$REGION" "$STEPS"
    printf '\n'
  } >"$REPORT"
}

# fleet <arguments>: tejente-fleet with the directories of this run and the secrets in its environment, never in
# its arguments. Its input is that of this script
fleet() {
  (
    cd "$RUN/fleet" || exit 1
    unset SSH_AUTH_SOCK DBUS_SESSION_BUS_ADDRESS XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME TEJENTE_FLEET_DIR \
      TEJENTE_FLEET_KEY GIT_SSH GIT_SSH_COMMAND DIGITALOCEAN_TOKEN DIGITALOCEAN_ACCESS_TOKEN
    export HOME="$RUN/home" XDG_CACHE_HOME="${DROPLET_TEST_CACHE:-$RUN/cache}" TMPDIR="$RUN/tmp"
    export GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_GLOBAL="$RUN/home/.gitconfig"
    upper="$(printf '%s' "$NAME" | tr 'a-z-' 'A-Z_')"
    export "TEJENTE_FLEET_${upper}_TOKEN=$TOKEN" "TEJENTE_FLEET_${upper}_TOKEN_DNS=$TOKEN_DNS"
    export "TEJENTE_FLEET_${upper}_DEST1_WRITE_KEY_ID=$DROPLET_TEST_WRITE_KEY_ID"
    export "TEJENTE_FLEET_${upper}_DEST1_WRITE_SECRET=$DROPLET_TEST_WRITE_SECRET"
    export "TEJENTE_FLEET_${upper}_DEST1_READ_KEY_ID=$DROPLET_TEST_READ_KEY_ID"
    export "TEJENTE_FLEET_${upper}_DEST1_READ_SECRET=$DROPLET_TEST_READ_SECRET"
    export TEJENTE_FLEET_RELEASE="$RELEASE" TEJENTE_FLEET_SSH_IDENTITY="$RUN/id" \
      TEJENTE_FLEET_DIGITALOCEAN_TAG="$TAG"
    exec "$FLEET" "$@"
  )
}

# look: what this run left, and what of others is to be said
look() { leftovers "$NAME" "$(run_addresses)" "$(known_addresses)"; }

# removal of everything this run made, whatever happened. What tejente-fleet does not remove is removed through the
# API, and what stays is said
finish() {
  local status=$? code=0
  trap - EXIT
  trap '' INT TERM HUP QUIT PIPE
  set +e
  if [ -n "$MADE" ] && [ -z "$FINISHED" ]; then
    [ "$status" -eq 0 ] || record "$PHASE" "FAILED"
    say ""
    say "Removing what this run made..."
    # before anything is removed, every address is written down: with its droplet gone, nothing names it
    record_addresses "$RUN"
    look
    if [ -z "$DESTROYED" ]; then
      # `destroy --without-backup` asks to type 'without backup' only when there is something to back up, and
      # otherwise only the name: the first attempt removes nothing when the second is the one that fits
      if printf 'without backup\n%s\n' "$NAME" | fleet destroy "$NAME" --without-backup >/dev/null 2>&1 ||
        printf '%s\n' "$NAME" | fleet destroy "$NAME" --without-backup >/dev/null 2>&1; then
        record "removal with tejente-fleet" ok
      else
        record "removal with tejente-fleet" "FAILED or nothing to remove"
      fi
    fi
    # the key that tejente-fleet registered, which `destroy` leaves on purpose, and whatever is left
    look || code=1
    remove_left
    look || code=1
    if [ -n "$UNREMOVED$LEFT$STRAY$HELD" ] || [ "$code" != 0 ]; then
      record "nothing of the run is left" "FAILED: it still costs money"
      say_stray
      still_costs
      [ "$status" -ne 0 ] || status=1
      say "The directory of the run, with the states that remove it, is kept: $RUN" >&2
    else
      record "nothing of the run is left" ok
    fi
    [ -z "$EARLIER" ] || warn "addresses that an earlier run wrote down are on no droplet, and cost money: $EARLIER.
'$0 --clean' lists them and removes them after asking"
  fi
  write_report
  say "The report: $REPORT"
  exit "$status"
}
trap finish EXIT
trap 'exit 130' INT TERM HUP QUIT PIPE

if [ -z "$RELEASE" ]; then
  [ -n "$VERSION" ] || VERSION="$(git -C "$FLEET_DIR" describe --tags --abbrev=0 2>/dev/null || true)"
  [ -n "$VERSION" ] || die "set DROPLET_TEST_VERSION to a published release, or DROPLET_TEST_RELEASE to its files"
  RELEASE="$RUN/release"
  "$FLEET_DIR/../release_assets.sh" "$VERSION" "$RELEASE" >/dev/null || die "cannot make the files of $VERSION"
fi
VERSION="$(sed -n 's/^TEJENTE_RELEASE="\(v[0-9][0-9.]*\)"$/\1/p' "$RELEASE/install.sh")"
[ -n "$VERSION" ] || die "$RELEASE/install.sh is not the installer of a release"

PHASE=init
ssh-keygen -q -t ed25519 -N '' -C "$NAME" -f "$RUN/id" || die "cannot make the SSH key of the run"
printf '[user]\n\tname = droplet test\n\temail = droplet-test@example.invalid\n' >"$RUN/home/.gitconfig"
# the account is named as the instance, so that the SSH key that is registered is known to be of this run.
# The answers: name, kind, region, domain, key, end of keys, destination, end of destinations, size, SSH from
# anywhere, no weekly backups, the same token for the DNS
{
  printf '%s\n' "$NAME" digitalocean "$REGION" "$DOMAIN" "$(cat "$RUN/id.pub")" '' "$DROPLET_TEST_BUCKET" \
    "${DROPLET_TEST_ENDPOINT:-}" "${DROPLET_TEST_STORE_REGION:-}" "${DROPLET_TEST_PREFIX:-}" '' "$SIZE" '' n
} | fleet init >/dev/null || die "init failed: run again with the answers in docs/FLEET.md"
record init ok

PHASE=create
MADE=yes
say "Now 'tejente-fleet create' asks as it asks anybody. Domain: $NAME.$DOMAIN (the one it offers). E-mail:
${DROPLET_TEST_EMAIL:-admin@$DOMAIN}. For OpenRouter, give a key that works (one with a limit of 0 is enough): it is checked. For Resend,
press Enter alone: no mail is needed."
fleet create "$NAME" || die "create failed"
# 'n' at "Create it?" ends well too
[ "$(jq -r '.step // empty' "$RUN/fleet/instances/$NAME/instance.json" 2>/dev/null)" = "done" ] ||
  die "create did not end"
record create ok
record_addresses "$RUN"
look || die "cannot look at what was made"

PHASE="valid certificate"
url="https://$NAME.$DOMAIN"
attempt=0
until curl -q -sS --proto '=https' --max-time 20 -o /dev/null "$url/health-check"; do
  attempt=$((attempt + 1))
  [ "$attempt" -lt "${DROPLET_TEST_CERTIFICATE_TRIES:-30}" ] || die "no valid certificate at $url after $attempt tries"
  sleep "${DROPLET_TEST_CERTIFICATE_WAIT:-10}"
done
record "valid certificate (checked by curl)" ok

PHASE=sign-in
say "Open $url/log-in, and sign in with the password that create showed."
printf 'Did you sign in? Type "yes": '
read -r answer || answer=""
[ "$answer" = yes ] || die "the sign-in was not confirmed"
record "sign-in (confirmed by the person)" ok

# `backup` and `destroy` ask again whether that is the server: it is the one whose host key the person confirmed in
# `create`, above, and the script says yes to it
PHASE=backup
printf 'y\n' | fleet backup "$NAME" || die "backup failed"
record backup ok
PHASE=verify
fleet verify "$NAME" || die "verify failed"
record verify ok

PHASE=destroy
record_addresses "$RUN"
look || die "cannot look at what is about to be removed"
printf 'y\n%s\n' "$NAME" | fleet destroy "$NAME" || die "destroy failed"
DESTROYED=yes
record "destroy, with a last backup checked" ok

PHASE="nothing left"
code=0
look || code=1
# the SSH key stays on purpose after destroy: this run removes the one it registered
kept="$LEFT"
LEFT="$(printf '%s' "$kept" | grep '^key ' || true)"
[ -z "$LEFT" ] || { LEFT+=$'\n'; remove_left; }
look || code=1
# what `destroy` itself left, other than the key, is a failure even though the removal that follows takes it
[ -z "$(printf '%s' "$kept" | grep -v '^key ' || true)" ] || die "destroy left: $(printf '%s' "$kept" | grep -v '^key ')"
{ [ -z "$UNREMOVED$LEFT$STRAY$HELD" ] && [ "$code" = 0 ]; } || die "something is left after destroy"
record "nothing of the run is left" ok
FINISHED=yes
others="$(listing server "/v2/droplets?tag_name=$TAG" '.droplets[] | .name')" || die "cannot list the droplets with $TAG"
[ -z "$others" ] || die "there are droplets with the tag $TAG of other runs: $others. Run --clean"
record "no droplet with the tag $TAG" ok
say "The test passed."

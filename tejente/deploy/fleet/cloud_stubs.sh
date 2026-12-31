# shellcheck shell=bash
# Stand-ins for DigitalOcean in the tests of `tejente-fleet create` and `destroy`. Sourced by fleet_test.sh,
# after server_stubs.sh.
#
# `curl` answers the calls to the API from the files of $CLOUD, and `tofu` keeps what it "creates" there and
# writes states and plans of the shape that the real one does when they are encrypted (tofu_test.sh runs the
# real one). `rclone` answers for the store. What is "deleted" moves to $CLOUD/gone. The API is a port of
# 127.0.0.1 where nothing listens, and the stand-ins fail for any other address, so that nothing can reach the
# real one. The command under test is a copy whose checksums of `tofu` and `rclone` are those of the stand-ins.
# The code of the stand-ins is literal on purpose.
# shellcheck disable=SC2016

CLOUD_API=http://127.0.0.1:9
SERVER_TOKEN=dop_v1_false_server_token_0001
DNS_TOKEN=dop_v1_false_dns_token_0002
IP=192.0.2.50

CLOUD_CMD="$WORK/cloud_cmd"
CLOUD_CACHE="$WORK/cloud_cache"
CLOUD_BIN="$WORK/cloud_bin"
mkdir -p "$CLOUD_CMD" "$CLOUD_CACHE/tejente-fleet/bin" "$CLOUD_BIN"
cp "$SCRIPT" "$CLOUD_CMD/tejente-fleet"
[ ! -d "$FLEET_DIR/digitalocean" ] || cp -R "$FLEET_DIR/digitalocean" "$CLOUD_CMD/"

# new_cloud: CLOUD is an account of DigitalOcean with nothing in it but the domain example.org
new_cloud() { # <name>
  CLOUD="$WORK/clouds/$1"
  mkdir -p "$CLOUD"/{droplets,ips,firewalls,records,domains,gone}
  : >"$CLOUD/keys"
  : >"$CLOUD/requests"
  : >"$CLOUD/tofu_runs"
  : >"$CLOUD/applies"
  : >"$CLOUD/store_requests"
  : >"$CLOUD/domains/example.org"
  echo "$CLOUD" >"$WORK/cloud_now"
}

stub_head() { # <file>
  printf '#!/bin/sh\nnow="%s"\nargv="%s"\nserver_token=%s\ndns_token=%s\napi=%s\n' "$WORK/cloud_now" "$ARGV" \
    "$SERVER_TOKEN" "$DNS_TOKEN" "$CLOUD_API" >"$1"
  chmod +x "$1"
}
stub_head "$CLOUD_BIN/curl"
printf 'openrouter="%s"\n' "$WORK/openrouter" >>"$CLOUD_BIN/curl"
cat >>"$CLOUD_BIN/curl" <<'STUB'
cloud="$(cat "$now")"
printf 'curl %s\n' "$*" >>"$argv"
method=GET url="" body="" token=""
while [ $# -gt 0 ]; do
  case "$1" in
    --config)
      if [ "$2" = - ]; then
        config="$(cat)"
        case "$config" in *'/api/v1/key"'*) printf '%s\n' "$config" | "$openrouter"; exit ;; esac
        token="$(printf '%s\n' "$config" | sed -n 's/^header = "Authorization: Bearer \(.*\)"$/\1/p')"
      fi
      shift
      ;;
    -X) method="$2"; shift ;;
    --data-raw) body="$2"; shift ;;
    -H | -w | -o | --proto | --connect-timeout | --max-time) shift ;;
    http://* | https://*) url="$1" ;;
  esac
  shift
done
case "$url" in
  https://*.example.org/health-check)
    [ ! -f "$cloud/bad_certificate" ] || { echo "curl: (60) SSL certificate problem" >&2; exit 60; }
    exit 0
    ;;
esac
case "$url" in "$api"/v2/*) ;; *) echo "REAL ADDRESS: $url" >>"$cloud/leaked"; echo "curl: (7) refused" >&2; exit 7 ;; esac
path="${url#"$api"}"
answer() { printf '%s\n%s' "$2" "$1"; exit 0; }
[ ! -f "$cloud/outage" ] || case "$url" in */v2/droplets*) exit 7 ;; esac
who=unknown
[ "$token" != "$server_token" ] || who=server
[ "$token" != "$dns_token" ] || who=dns
echo "$method $path $who" >>"$cloud/requests"
{ [ "$who" != unknown ] && [ ! -f "$cloud/refuse_$who" ]; } ||
  answer 401 '{"id":"unauthorized","message":"Unable to authenticate you"}'
list() { # <key> <directory>: the JSON files of the directory
  cat "$2"/* 2>/dev/null | jq -cs --arg key "$1" '{($key): ., links: {}}'
}
# removal by the API, which only droplet_test.sh does
removed() { # <directory> <name of the file>
  [ ! -f "$cloud/fail_delete" ] || answer 500 '{"message":"Server Error"}'
  [ -f "$cloud/$1/$2" ] || answer 404 '{}'
  mv "$cloud/$1/$2" "$cloud/gone/$1-$2"
  # an answer of failure for what was in fact removed, when the test asks
  [ ! -f "$cloud/fail_but_gone_$1" ] || answer 500 '{"message":"Server Error"}'
  answer 204 ''
}
case "$method $path" in
  "DELETE /v2/droplets/"*) removed droplets "${path##*/}" ;;
  "DELETE /v2/reserved_ips/"*)
    # as many refusals as the test asks for, as DigitalOcean refuses an address that is being unassigned
    left=0
    [ ! -f "$cloud/ip_refusals" ] || left="$(cat "$cloud/ip_refusals")"
    if [ "$left" -gt 0 ]; then
      echo $((left - 1)) >"$cloud/ip_refusals"
      answer 422 '{"id":"unprocessable_entity"}'
    fi
    removed ips "${path##*/}"
    ;;
  "DELETE /v2/firewalls/"*) removed firewalls "${path##*/}" ;;
  "DELETE /v2/domains/"*"/records/"*) removed records "${path##*/}" ;;
  "DELETE /v2/account/keys/"*)
    [ ! -f "$cloud/fail_delete" ] || answer 500 '{"message":"Server Error"}'
    jq -c --arg print "${path##*/}" 'select(.fingerprint != $print)' "$cloud/keys" >"$cloud/keys.new"
    mv "$cloud/keys.new" "$cloud/keys"
    answer 204 ''
    ;;
  "GET /v2/domains/"*"/records?type=A&per_page="*) answer 200 "$(list domain_records "$cloud/records")" ;;
  "GET /v2/sizes"*)
    [ ! -f "$cloud/no_sizes" ] || answer 500 '{"message":"Server Error"}'
    price=24
    [ ! -f "$cloud/no_price" ] || price=null
    answer 200 "{\"sizes\":[{\"slug\":\"s-2vcpu-4gb\",\"memory\":4096,\"vcpus\":2,\"available\":true,\"regions\":[\"fra1\"],\"price_monthly\":$price},{\"slug\":\"s-1vcpu-1gb\",\"memory\":1024,\"vcpus\":1,\"available\":true,\"regions\":[\"fra1\"],\"price_monthly\":6}],\"links\":{}}"
    ;;
  "GET /v2/account")
    uuid=team-0001
    [ ! -f "$cloud/uuid" ] || uuid="$(cat "$cloud/uuid")"
    answer 200 "{\"account\":{\"uuid\":\"user-0001\",\"team\":{\"uuid\":\"$uuid\"}}}"
    ;;
  "GET /v2/firewalls"*) answer 200 "$(list firewalls "$cloud/firewalls")" ;;
  "GET /v2/reserved_ips/"*)
    ip="${path#/v2/reserved_ips/}"
    [ -f "$cloud/ips/$ip" ] || answer 404 '{}'
    on="$(jq -r '.droplet_id // empty' "$cloud/ips/$ip")"
    [ -n "$on" ] && [ -f "$cloud/droplets/$on" ] || answer 200 '{"reserved_ip":{"droplet":null}}'
    answer 200 "{\"reserved_ip\":{\"droplet\":{\"id\":$on}}}"
    ;;
  "GET /v2/reserved_ips"*)
    [ ! -f "$cloud/no_ip_list" ] || answer 500 '{"message":"Server Error"}'
    # an address is on a droplet while that droplet is there; in two pages when the test asks
    all="$(for file in "$cloud"/ips/*; do
      [ -f "$file" ] || continue
      on="$(jq -r '.droplet_id // empty' "$file")"
      # (or still says so for a while after that droplet is gone, when the test asks)
      [ -n "$on" ] && { [ -f "$cloud/droplets/$on" ] || [ -f "$cloud/ip_lingers" ]; } || on=null
      jq -c --argjson on "$on" '. + {ip: .ip_address, region: {slug: .region, name: "Frankfurt 1"},
        droplet: (if $on == null then null else {id: $on} end)}' "$file"
    done | jq -cs '{reserved_ips: ., links: {}}')"
    if [ -f "$cloud/two_pages" ]; then
      case "$path" in *page=1) all='{"reserved_ips":[],"links":{"pages":{"next":"x"}}}' ;; esac
    fi
    answer 200 "$all"
    ;;
  "GET /v2/account/keys"*) answer 200 "$(jq -cs '{ssh_keys: ., links: {}}' "$cloud/keys")" ;;
  "POST /v2/account/keys"*)
    printf '%s' "$body" | jq -r .public_key >"$cloud/key.pub"
    print="$(ssh-keygen -E md5 -l -f "$cloud/key.pub" | awk '{ sub(/^MD5:/, "", $2); print $2 }')"
    printf '%s' "$body" | jq -c --arg print "$print" '. + {fingerprint: $print}' >>"$cloud/keys"
    answer 201 '{"ssh_key":{}}'
    ;;
  "GET /v2/droplets?"*)
    query="${path#*\?}"
    value="${query#*=}"
    value="${value%%&*}"
    case "$query" in
      name=*) filter='.name == $v' ;;
      tag_name=*) filter='.tags | index($v) != null' ;;
      per_page=*) filter=true ;;
      *) answer 422 '{}' ;;
    esac
    answer 200 "$(list droplets "$cloud/droplets" | jq -c --arg v "$value" ".droplets |= map(select($filter))")"
    ;;
  "GET /v2/domains/"*"/records"*)
    name="${path#*name=}"
    name="${name%%&*}"
    answer 200 "$(list domain_records "$cloud/records" | jq -c --arg v "$name" '.domain_records |= map(select(.fqdn == $v))')"
    ;;
  "GET /v2/domains/"*)
    domain="${path#/v2/domains/}"
    [ -f "$cloud/domains/$domain" ] || answer 404 '{"id":"not_found","message":"The resource you were accessing could not be found."}'
    answer 200 "{\"domain\":{\"name\":\"$domain\"}}"
    ;;
  *) answer 404 '{"message":"the stand-in does not know that"}' ;;
esac
STUB

stub_head "$CLOUD_BIN/tofu"
cat >>"$CLOUD_BIN/tofu" <<'STUB'
cloud="$(cat "$now")"
printf 'tofu %s\n' "$*" >>"$argv"
fail() { echo "Error: $*" >&2; exit 1; }
[ "${DIGITALOCEAN_API_URL:-}" = "$api" ] || { echo "REAL ADDRESS: tofu ${DIGITALOCEAN_API_URL:-default}" >>"$cloud/leaked"; fail "refused"; }
[ -z "${TF_LOG:-}${TF_LOG_PATH:-}${TF_CLI_ARGS:-}${TF_WORKSPACE:-}${TF_DATA_DIR:-}${DIGITALOCEAN_ACCESS_TOKEN:-}" ] ||
  echo "variables of the user reached tofu" >>"$cloud/leaked"
who=none
[ -z "${DIGITALOCEAN_TOKEN:-}" ] || who=unknown
[ "${DIGITALOCEAN_TOKEN:-}" != "$server_token" ] || who=server
[ "${DIGITALOCEAN_TOKEN:-}" != "$dns_token" ] || who=dns
module=server
! grep -q digitalocean_record main.tf || module=dns
[ -n "${TF_ENCRYPTION:-}" ] || fail "no TF_ENCRYPTION: nothing is read or written"
case "$TF_ENCRYPTION" in *enforced*) ;; *) fail "not enforced" ;; esac
pass="$(printf '%s' "$TF_ENCRYPTION" | sed -n 's/.*passphrase *= *"\([0-9a-f]*\)".*/\1/p' | head -n 1)"
[ "${#pass}" -eq 64 ] || fail "no passphrase"
# as tejente-fleet does: a Mac has shasum where it runs
lock="$(printf '%s' "$pass" | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -c1-16)"
printf '%s\n' "$pass" >"$cloud/passphrase"
action="$1"
shift
echo "$module $action $who" >>"$cloud/tofu_runs"
destroy="" out="" vars="" file="" path=""
for arg in "$@"; do
  case "$arg" in
    -destroy) destroy=yes ;;
    -out=*) out="${arg#-out=}" ;;
    -var-file=*) vars="${arg#-var-file=}" ;;
    -backend-config=path=*) path="${arg#-backend-config=path=}" ;;
    -*) ;;
    *) file="$arg" ;;
  esac
done
if [ "$action" = init ]; then
  [ -n "$path" ] || fail "no path of the state"
  [ -f .terraform.lock.hcl ] || fail "no lock file"
  mkdir -p .terraform
  printf '%s\n' "$path" >.terraform/path
  exit 0
fi
path="$(cat .terraform/path)"
state='{}'
if [ -f "$path" ]; then
  state="$(jq -r .encrypted_data "$path" | base64 -d)"
  [ "$(printf '%s' "$state" | jq -r .lock)" = "$lock" ] || fail "decryption failed"
  state="$(printf '%s' "$state" | jq -c .resources)"
fi
save() { # <resources>
  mkdir -p "$(dirname "$path")"
  serial="$(($(jq .serial "$path" 2>/dev/null || echo 0) + 1))"
  data="$(printf '%s' "$1" | jq -c --arg lock "$lock" '{lock: $lock, resources: .}' | base64 | tr -d '\n')"
  [ ! -f "$path" ] || cp "$path" "$path.backup"
  printf '{"serial":%s,"lineage":"x","meta":{},"encrypted_data":"%s","encryption_version":"v0"}\n' "$serial" "$data" >"$path"
}
place() { # <address>: the directory of the cloud for it
  case "$1" in
    *droplet*) echo droplets ;;
    *reserved_ip*) echo ips ;;
    *firewall*) echo firewalls ;;
    *) echo records ;;
  esac
}
case "$action" in
  plan)
    [ -n "$out" ] && [ -f "$vars" ] || fail "plan with no -out or no variables"
    cp "$vars" "$cloud/vars_$module.json"
    [ ! -f "$cloud/fail_plan_$module" ] || fail "the API said no"
    # refresh: what is no longer there leaves the state
    kept='{}'
    for address in $(printf '%s' "$state" | jq -r 'keys[]'); do
      object="$(printf '%s' "$state" | jq -c --arg a "$address" '.[$a]')"
      id="$(printf '%s' "$object" | jq -r .id)"
      [ ! -f "$cloud/$(place "$address")/$id" ] || { [ "$module" = dns ] && [ -z "$(ls "$cloud/domains")" ]; } ||
        kept="$(printf '%s' "$kept" | jq -c --arg a "$address" --argjson o "$object" '.[$a] = $o')"
    done
    wanted="digitalocean_droplet.server digitalocean_reserved_ip.server digitalocean_firewall.server"
    [ "$module" = server ] || wanted=digitalocean_record.instance
    changes='[]'
    for address in $wanted; do
      before="$(printf '%s' "$kept" | jq -c --arg a "$address" '.[$a] // null')"
      after="$(jq -c --arg a "$address" '
        if ($a | test("droplet")) then {name: .name, size: .size, backups: .droplet_backups, tags: (["tejente-fleet", .name] + (.extra_tags // []))}
        elif ($a | test("firewall")) then {name: ("tejente-" + .name)}
        elif ($a | test("record")) then {domain: .domain, name: .record, value: .address}
        else {region: .region} end' "$vars")"
      if [ -n "$destroy" ]; then
        [ "$before" != null ] || continue
        actions='["delete"]' after=null
      elif [ "$before" = null ]; then
        actions='["create"]'
      elif [ "$address" = digitalocean_reserved_ip.server ] &&
        [ "$(printf '%s' "$kept" | jq -r '.["digitalocean_droplet.server"].id // ""')" != "$(printf '%s' "$before" | jq -r '.droplet_id // ""')" ]; then
        # the address goes to another droplet
        actions='["update"]'
      elif [ "$(printf '%s' "$before" | jq --argjson a "$after" '. as $b | [$a | to_entries[] | select($b[.key] != .value)] | length')" != 0 ]; then
        actions='["update"]'
      else
        actions='["no-op"]'
      fi
      changes="$(printf '%s' "$changes" | jq -c --arg a "$address" --argjson actions "$actions" --argjson b "$before" \
        --argjson after "$after" '. + [{address: $a, mode: "managed", type: ($a | split(".")[0]), name: ($a | split(".")[1]),
          change: {actions: $actions, before: $b, after: $after}}]')"
    done
    # like the real one, a plan of destroy says nothing of what the refresh did not find
    plan="$(jq -cn --argjson rc "$changes" '{format_version: "1.2", errored: false, resource_changes: $rc}')"
    [ ! -f "$cloud/force_plan_$module" ] || plan="$(cat "$cloud/force_plan_$module")"
    printf '%s' "$plan" | jq -c --argjson state "$kept" '{plan: ., state: $state}' | base64 >"$out"
    ;;
  show) base64 -d <"$file" | jq -c .plan ;;
  apply)
    echo "$module" >>"$cloud/applies"
    [ ! -f "$cloud/outage_after_apply" ] || : >"$cloud/outage"
    [ ! -f "$cloud/fail_apply_$module" ] || fail "the API said no"
    plan="$(base64 -d <"$file")"
    state="$(printf '%s' "$plan" | jq -c .state)"
    for address in $(printf '%s' "$plan" | jq -r '.plan.resource_changes[] | select(.change.actions != ["no-op"]) | .address'); do
      change="$(printf '%s' "$plan" | jq -c --arg a "$address" '.plan.resource_changes[] | select(.address == $a) | .change')"
      what="$(printf '%s' "$change" | jq -r '.actions[0]')"
      after="$(printf '%s' "$change" | jq -c .after)"
      id="$(printf '%s' "$change" | jq -r '.before.id // empty')"
      if [ "$what" = delete ]; then
        # all but the droplet goes, and the apply fails
        case "$address" in *droplet*) [ ! -f "$cloud/fail_keeping_droplet" ] || continue ;; esac
        mv "$cloud/$(place "$address")/$id" "$cloud/gone/$(place "$address")-$id"
        state="$(printf '%s' "$state" | jq -c --arg a "$address" 'del(.[$a])')"
      else
        if [ -z "$id" ]; then
          echo x >>"$cloud/ids"
          id="$((1000 + $(wc -l <"$cloud/ids")))"
        fi
        object="$(printf '%s' "$after" | jq -c --arg id "$id" '. + {id: $id}')"
        if [ "$what" = update ]; then
          case "$address" in
            *reserved_ip*)
              object="$(printf '%s' "$state" | jq -c --arg a "$address" --argjson o "$object" \
                '.[$a] + $o + {id: .[$a].id, droplet_id: (.["digitalocean_droplet.server"].id | tonumber)}')"
              printf '%s\n' "$object" >"$cloud/ips/$id"
              state="$(printf '%s' "$state" | jq -c --arg a "$address" --argjson o "$object" '.[$a] = $o')"
              save "$state"
              continue
              ;;
          esac
        fi
        case "$address" in
          *reserved_ip*)
            id=192.0.2.50
            object="$(printf '%s' "$object" | jq -c --arg ip "$id" --argjson s "$state" \
              '. + {id: $ip, ip_address: $ip, droplet_id: ($s["digitalocean_droplet.server"].id | tonumber)}')"
            ;;
          *droplet*) object="$(printf '%s' "$object" | jq -c '. + {created_at: "2026-12-30T10:00:00Z"}')" ;;
          *record*) object="$(printf '%s' "$object" | jq -c '. + {fqdn: (if .name == "@" then .domain else .name + "." + .domain end)}')" ;;
        esac
        printf '%s\n' "$object" >"$cloud/$(place "$address")/$id"
        # cut before the state has the reserved address
        case "$address" in *reserved_ip*) [ ! -f "$cloud/cut_ip" ] || { echo "connection lost" >&2; exit 1; } ;; esac
        # cut after the droplet was made and before the state said so
        [ ! -f "$cloud/cut_after_droplet" ] || { echo "connection lost" >&2; exit 1; }
        state="$(printf '%s' "$state" | jq -c --arg a "$address" --argjson o "$object" '.[$a] = $o')"
      fi
      # a slow apply: the tests send their signal now, and it goes on talking to a terminal that may be closed
      if [ -z "${slept:-}" ] && { [ -f "$cloud/slow" ] || [ -f "$cloud/slow_delete_$module" ]; }; then
        slept=yes
        : >"$cloud/in_apply"
        sleep 1
      fi
      [ ! -f "$cloud/slow" ] && [ ! -f "$cloud/slow_delete_$module" ] || echo "$address: Still busy..."
      save "$state"
      [ ! -f "$cloud/fail_after_droplet" ] || fail "the API said no after the droplet"
    done
    [ "$module" != server ] || [ ! -f "$cloud/fail_keeping_droplet" ] || fail "the API said no to the droplet"
    ;;
  output) printf '%s' "$state" | jq -rj '.["digitalocean_reserved_ip.server"].ip_address // ""' ;;
  *) fail "the stand-in does not take $action" ;;
esac
STUB

# the store. With $CLOUD/store, a directory of <bucket>/<prefix>/<file>; without it, what `lsf` says of a file is the
# size of the last backup of the server named in $CLOUD/store_of, which is what `copyto` gives
stub_head "$CLOUD_BIN/rclone"
cat >>"$CLOUD_BIN/rclone" <<'STUB'
cloud="$(cat "$now")"
printf 'rclone %s\n' "$*" >>"$argv"
echo "$* key=${RCLONE_CONFIG_DEST_ACCESS_KEY_ID:-} endpoint=${RCLONE_CONFIG_DEST_ENDPOINT:-}" >>"$cloud/store_requests"
action="$1"
remote="" local_file=""
for argument in "$@"; do
  case "$argument" in DEST:*) remote="${argument#DEST:}" ;; *) local_file="$argument" ;; esac
done
case "$action" in lsf | copyto) ;; *) echo "the stand-in only lists and copies" >&2; exit 2 ;; esac
# a store on this computer is the container of the stand-in of docker: it answers while one runs on that port and
# has its bucket, to the credential that reads of the file mounted in it
case "${RCLONE_CONFIG_DEST_ENDPOINT:-}" in http://127.0.0.1:*)
  serving=""
  for one in "$cloud"/docker/containers/*; do
    [ "$(cat "$one/port" 2>/dev/null)" != "${RCLONE_CONFIG_DEST_ENDPOINT##*:}" ] || [ "$(cat "$one/running")" != true ] || serving="$one"
  done
  [ -n "$serving" ] || { echo "dial tcp ${RCLONE_CONFIG_DEST_ENDPOINT#http://}: connect: connection refused" >&2; exit 1; }
  reader="$(jq -r '.identities[] | select(.name == "reader") | .credentials[0].accessKey' "$(cat "$serving/config")")"
  [ "${RCLONE_CONFIG_DEST_ACCESS_KEY_ID:-}" = "$reader" ] || { echo "api error InvalidAccessKeyId" >&2; exit 1; }
  [ -f "$serving/bucket" ] || { echo "directory not found" >&2; exit 3; }
  ;;
esac
case " $* " in *" -R "*)
  [ ! -d "$cloud/store/$remote" ] || (cd "$cloud/store/$remote" && find . -type f)
  exit 0
  ;;
esac
# the check of a destination, which lists one level: what <cloud>/check_<bucket> says, or no answer
case " $* " in *" --max-depth 1 "*)
  bucket="${remote%%/*}"
  [ ! -f "$cloud/hang_$bucket" ] || exec sleep 100
  [ ! -f "$cloud/check_$bucket" ] || { cat "$cloud/check_$bucket" >&2; exit 1; }
  exit 0
  ;;
esac
[ ! -f "$cloud/store_down" ] || { echo "AccessDenied" >&2; exit 1; }
# the code of rclone for a file that is not there
[ ! -f "$cloud/not_found" ] || { echo "object not found" >&2; exit 4; }
[ ! -f "$cloud/bucket_down" ] || [ "${remote%%/*}" != "$(cat "$cloud/bucket_down")" ] || exit 1
if [ -d "$cloud/store" ]; then
  there="$cloud/store/$remote"
  if [ "$action" = copyto ]; then
    exec cp "$there" "$local_file"
  elif [ -f "$there" ]; then
    echo "$(($(wc -c <"$there")))"
  else
    for file in "$there"*; do
      [ ! -f "$file" ] || echo "$(($(wc -c <"$file")));${file##*/}"
    done
  fi
  exit 0
fi
[ "$action" = lsf ] || exec cp "$(cat "$cloud/store_of")/state/backup.age" "$local_file"
[ ! -f "$cloud/store_missing" ] || exit 0
[ ! -f "$cloud/store_short" ] || { echo 1; exit 0; }
echo "$(($(wc -c <"$(cat "$cloud/store_of")/state/backup.age")))"
STUB

pin() { # <variable> <file>
  sed "s/^$1=.*/$1=$(sum "$2")/" "$CLOUD_CMD/tejente-fleet" >"$CLOUD_CMD/next"
  cp "$CLOUD_CMD/next" "$CLOUD_CMD/tejente-fleet"
}
UPPER_ARCH="$(printf '%s' "$HOST_ARCH" | tr '[:lower:]' '[:upper:]')"
UPPER_OS="$(printf '%s' "$HOST_OS" | tr '[:lower:]' '[:upper:]')"
pin "TOFU_${UPPER_OS}_${UPPER_ARCH}_BINARY_SHA256" "$CLOUD_BIN/tofu"
pin "RCLONE_${UPPER_OS}_${UPPER_ARCH}_BINARY_SHA256" "$CLOUD_BIN/rclone"
cp "$CLOUD_BIN/tofu" "$CLOUD_CACHE/tejente-fleet/bin/tofu-$(pin_of TOFU_VERSION)-$HOST_OS-$HOST_ARCH"
cp "$CLOUD_BIN/rclone" "$CLOUD_CACHE/tejente-fleet/bin/rclone-$(pin_of RCLONE_VERSION)-$HOST_OS-$HOST_ARCH"
# `curl` of the cloud stands in for the API, and no other call of curl is made: the programs are in the cache
mkdir "$CLOUD_BIN/path"
cp "$CLOUD_BIN/curl" "$CLOUD_BIN/path/curl"

# the account of DigitalOcean: its domain, and a token of its own for the DNS
cloud_account() { # <computer> <name> [dns token]
  run "$1" "$F" "$(printf '%s\n' "$2" digitalocean fra1 "$SERVER_TOKEN" example.org "$SSH_KEY" '' \
    backups https://s3.example.org eu-central /copies/ "$WRITE_ID" "$WRITE_SECRET" "$READ_ID" "$READ_SECRET" '' \
    '' '' '' "${3-$DNS_TOKEN}"; echo .)" init
  # shellcheck disable=SC2034  # read by the tests
  [ "$STATUS" = 0 ] || { echo "FAIL the account $2: $OUT"; failed=1; }
}
new_fleet_of_droplets() { # <computer> [dns token]: F its folder and FB its remote
  F="$WORK/$1/fleet" FB="$WORK/$1.git"
  if [ $# -eq 1 ] && [ -d "$WORK/template" ]; then
    mkdir -p "$WORK/$1"
    cp -a "$WORK/template/home" "$WORK/template/fleet" "$WORK/$1/"
    cp -a "$WORK/template/remote.git" "$FB"
    git -C "$F" remote set-url origin "$FB"
    return 0
  fi
  computer "$1"
  git init -q --bare "$FB"
  git clone -q "$FB" "$F" 2>/dev/null
  cloud_account "$1" cloud "${2-$DNS_TOKEN}"
  [ $# -ne 1 ] || {
    mkdir "$WORK/template"
    cp -a "$WORK/$1/home" "$F" "$WORK/template/"
    cp -a "$FB" "$WORK/template/remote.git"
  }
}
new_droplet_server() { # <name of the stand-in> <domain>: the server that the reserved address leads to
  new_server "$1" "$IP"
  touch "$S/state/systemd"
  printf '#!/bin/sh\necho "cloud-init $*" >>"$SERVER/state/calls"\n' >"$S/bin/cloud-init"
  chmod +x "$S/bin/cloud-init"
  echo "$IP" >"$S/state/dns4_$2"
  echo "$S" >"$CLOUD/store_of"
}
# the answers of a first `create`: domain, e-mail, key, no mail, who stores, create it, host key, stored
droplet_answers() { # <domain>
  printf '%s\n' "$1" "$EMAIL" "$OR_KEY" '' backblaze y y yes
}
# many <directory of $CLOUD>: how many there are
many() { find "$CLOUD/$1" -type f | wc -l | tr -d ' '; }
droplets() { many droplets; }
count() { grep -c -- "$2" "$1" 2>/dev/null || true; }
states() { # <name>: which of its states were pushed, encrypted
  local file out=""
  for file in server dns; do
    if git -C "$FB" cat-file -e "main:instances/$1/$file.tfstate" 2>/dev/null; then
      git -C "$FB" cat-file blob "main:instances/$1/$file.tfstate" |
        jq -e 'has("encrypted_data") and (has("resources") | not)' >/dev/null && out="$out $file"
    fi
  done
  printf '%s' "${out# }"
}

# the real `age` in the cache of the computers that use the stand-ins
for tool in age age-keygen; do
  cp "$WORK/age/$tool" "$CLOUD_CACHE/tejente-fleet/bin/$tool-$AGE_VERSION-$HOST_OS-$HOST_ARCH"
done

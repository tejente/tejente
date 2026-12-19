#!/usr/bin/env bash
# Backfill the retrieval aliases of a network's active claims (ADR-039).
#   scripts/index_aliases.sh --network meta [--limit 500]
set -euo pipefail
cd "$(dirname "$0")/.."

while [[ $# -gt 0 ]]; do
  case "$1" in
    --network) export TEJENTE_ALIASES_NETWORK="$2"; shift 2 ;;
    --limit)   export TEJENTE_ALIASES_LIMIT="$2"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

exec mix run -e 'TejenteWeb.Operator.IndexAliases.run()'

#!/usr/bin/env bash
# Replay questions through search without recording usage (ADR-039).
#   scripts/replay.sh --network meta [--actor admin] [--file preguntas.txt] [--limit 10]
set -euo pipefail
cd "$(dirname "$0")/.."

while [[ $# -gt 0 ]]; do
  case "$1" in
    --network) export TEJENTE_REPLAY_NETWORK="$2"; shift 2 ;;
    --actor)   export TEJENTE_REPLAY_ACTOR="$2"; shift 2 ;;
    --file)    export TEJENTE_REPLAY_FILE="$2"; shift 2 ;;
    --limit)   export TEJENTE_REPLAY_LIMIT="$2"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

exec mix run -e 'TejenteWeb.Operator.Replay.run()'

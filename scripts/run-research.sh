#!/usr/bin/env bash
# Run research-agent against the Nous Portal subscription proxy.
#
# Used both interactively (Simone's skill) and under cron (no_agent=True).
# Cron-safe: absolute binaries, lean-PATH tolerant, proxy started on demand.
#
# Stdout contract (for no_agent cron delivery):
#   kind == "brief"    -> the full rendered brief markdown (the deliverable)
#   kind == "nothing"  -> nothing at all (stay silent; "nothing worth reporting")
#   failure / capped   -> a short "RESEARCH FAILED/INCOMPLETE" issue block
# A full audit trail always goes to runs/wrapper.log regardless of stdout.
#
# Override RA_DELIVER_NOTHING=1 to also post "nothing to report" runs.

set -uo pipefail

RA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${RA_CONFIG:-$RA_DIR/config.yaml}"
PROXY_URL="${PROXY_URL:-http://127.0.0.1:8645/v1}"
HERMES="${HERMES:-/Users/jeff/.hermes/hermes-agent/.hermes/bin/hermes}"
CLI="$RA_DIR/.venv/bin/research-agent"
PY="$RA_DIR/.venv/bin/python"
LOG="${RA_LOG:-$RA_DIR/runs/wrapper.log}"

mkdir -p "$RA_DIR/runs"
log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >> "$LOG"; }

proxy_up() {
  curl -sf --max-time 5 "$PROXY_URL/models" \
    -H "Authorization: Bearer sk-unused" >/dev/null 2>&1
}

# 1. Make sure the subscription proxy is listening. It attaches and refreshes
#    the Nous Portal OAuth bearer; we never handle a real credential here.
if ! proxy_up; then
  # Always attach the DEFAULT profile's Nous Portal login. Simone's cron context
  # carries its own HERMES_HOME, whose auth.json may not hold the Portal OAuth.
  log "proxy down; starting: $HERMES -p default proxy start --provider nous"
  nohup "$HERMES" -p default proxy start --provider nous >/dev/null 2>&1 &
  for _ in $(seq 1 20); do proxy_up && break; sleep 1; done
fi
if ! proxy_up; then
  echo "RESEARCH FAILED: Nous proxy unavailable at $PROXY_URL. Check 'hermes portal' login and port 8645."
  log "ERROR proxy unavailable"
  exit 1
fi

export OPENAI_BASE_URL="$PROXY_URL"
export OPENAI_API_KEY=sk-unused

cd "$RA_DIR" || exit 1
before=$(ls -1 runs/*-results.json 2>/dev/null | sort)
log "run start args=$*"

# Step noise and the CLI's own stdout go to the audit log; we re-emit the
# rendered brief ourselves so the number check and failed-sources list survive.
"$CLI" run --config "$CONFIG" --quiet "$@" >/dev/null 2>>"$LOG"
rc=$?

after=$(ls -1 runs/*-results.json 2>/dev/null | sort)
newest=$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") | head -1)
log "run end rc=$rc newest=${newest:-none}"

if [ "$rc" -ne 0 ] || [ -z "$newest" ]; then
  echo "RESEARCH FAILED: research-agent exited $rc with no new results file. See $LOG."
  exit 1
fi

"$PY" - "$newest" <<'PY'
import json, pathlib, sys
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text())
kind, rid = d.get("kind"), d.get("run_id")
brief = p.parent / f"{rid}-brief.md"
if kind == "brief":
    print(brief.read_text().strip() if brief.exists() else (d.get("brief") or "").strip())
elif kind == "nothing":
    import os
    if os.getenv("RA_DELIVER_NOTHING") == "1":
        print(brief.read_text().strip() if brief.exists() else "Nothing worth reporting this run.")
else:
    print(f"RESEARCH INCOMPLETE: run {rid} stopped by {d.get('stop_reason')} "
          f"after {d.get('steps')} steps. See runs/wrapper.log.")
PY

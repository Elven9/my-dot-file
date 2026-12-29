#!/usr/bin/env bash
#
# pi/sync-models.sh: build ~/.pi/agent/models.json from two files.
#
#   pi/models.base.json             (this repo)  what is shared: providers' api and model lists.
#                                                Never put baseUrl, apiKey or headers here.
#   <agent dir>/models.local.json   (per machine, not in git, mode 600)
#                                                what differs per machine: baseUrl, apiKey,
#                                                headers, extra providers, modelOverrides, ...
#
#   models.json = base deep-merged with local (local wins; arrays such as "models" are
#   replaced, not merged). Key order follows the local file, so connection settings stay on top.
#
# REENTRANT, like install.sh: check before you change.
#   - models.json already equal to the merge (ignoring formatting) -> left alone ("ok:");
#   - no models.local.json yet but a models.json  -> models.local.json is extracted from it
#     (everything except what base.json provides), so the first run changes no setting;
#   - neither exists -> a models.local.json template is written; fill it in and run again;
#   - models.json changed by hand since the last sync -> moved to models.json.bak.<timestamp>
#     before it is replaced (edits are never lost); a file this script wrote itself is just
#     replaced (it is reproducible from the two inputs);
#   - models.json and models.local.json are kept at mode 600 (they hold credentials).
# Never prints file contents, so credentials do not end up in terminal or logs.
#
# Usage: pi/sync-models.sh            (agent dir: $PI_CODING_AGENT_DIR or ~/.pi/agent)
#
set -euo pipefail

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BASE="$DOTFILES/pi/models.base.json"
AGENT_DIR="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"
TARGET="$AGENT_DIR/models.json"
LOCAL="$AGENT_DIR/models.local.json"
STAMP="$AGENT_DIR/.models.json.sha256"   # hash of the models.json this script last wrote
PLACEHOLDER="REPLACE_ME"

if ! command -v jq >/dev/null 2>&1; then
  echo "note: jq is not installed; skipping pi models (it comes from the Brewfile)"
  exit 0
fi

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
fix_mode() { [ -e "$1" ] || return 0; chmod 600 "$1"; }

jq -e 'type == "object"' "$BASE" >/dev/null 2>&1 || { echo "error: $BASE is not valid JSON" >&2; exit 1; }
# Per-machine and secret settings do not belong in the repo.
bad="$(jq -r '[.providers // {} | to_entries[] | .key as $p | .value | keys[]
               | select(. == "baseUrl" or . == "apiKey" or . == "headers") | "\($p).\(.)"] | join(", ")' "$BASE")"
if [ -n "$bad" ]; then
  echo "error: $BASE must not contain per-machine settings ($bad); move them to $LOCAL" >&2
  exit 1
fi

mkdir -p "$AGENT_DIR"
umask 077   # every file created below is mode 600
NEW=""
trap 'rm -f "$LOCAL.tmp" ${NEW:+"$NEW"}' EXIT

# --- models.local.json: create it when missing -------------------------------------
if [ ! -e "$LOCAL" ]; then
  if [ -e "$TARGET" ]; then
    jq -e 'type == "object"' "$TARGET" >/dev/null 2>&1 || { echo "error: $TARGET is not valid JSON" >&2; exit 1; }
    # Keep everything base.json does not provide: for providers in base, drop the keys
    # base sets (api, models); other providers and top-level keys stay as they are.
    jq --slurpfile b "$BASE" '
      ($b[0].providers // {}) as $bp
      | if .providers then .providers |= with_entries(
          if $bp[.key] then .key as $k | .value |= with_entries(.key as $f | select(($bp[$k] | has($f)) | not))
          else . end)
        else . end' "$TARGET" > "$LOCAL.tmp"
    mv "$LOCAL.tmp" "$LOCAL"
    echo "created: $LOCAL (per-machine settings taken from $TARGET)"
  else
    jq -n --arg x "$PLACEHOLDER" --slurpfile b "$BASE" '
      {providers: (($b[0].providers // {}) | with_entries(.value = {baseUrl: $x, apiKey: $x}))}' > "$LOCAL.tmp"
    mv "$LOCAL.tmp" "$LOCAL"
    echo "created: $LOCAL (template)"
  fi
fi
fix_mode "$LOCAL"

jq -e 'type == "object"' "$LOCAL" >/dev/null 2>&1 || { echo "error: $LOCAL is not valid JSON" >&2; exit 1; }
if grep -q "$PLACEHOLDER" "$LOCAL"; then
  echo "note: fill in the $PLACEHOLDER values in $LOCAL, then run this again; $TARGET not written"
  exit 0
fi
# A "models" list in local replaces the shared one for that provider: allowed, but say so.
over="$(jq -r --slurpfile b "$BASE" '[($b[0].providers // {}) as $bp | .providers // {} | to_entries[]
          | select($bp[.key] and (.value | has("models"))) | .key] | join(", ")' "$LOCAL")"
[ -z "$over" ] || echo "note: $LOCAL sets its own models for: $over (replaces pi/models.base.json there)"

# --- models.json: write only when the merge differs --------------------------------
# (.[1] * .[0]) * .[1]: key order from local, values from local where both set them.
NEW="$(mktemp "$AGENT_DIR/.models.json.XXXXXX")"
jq -s '(.[1] * .[0]) * .[1]' "$BASE" "$LOCAL" > "$NEW"

if [ -e "$TARGET" ] && [ "$(jq -S . "$TARGET" 2>/dev/null | sha)" = "$(jq -S . "$NEW" | sha)" ]; then
  fix_mode "$TARGET"
  sha < "$TARGET" > "$STAMP"   # same content: adopt it, so a reformat is not seen as a hand edit
  echo "ok:     $TARGET"
  exit 0
fi

if [ -e "$TARGET" ] || [ -L "$TARGET" ]; then
  if [ -f "$STAMP" ] && [ ! -L "$TARGET" ] && [ "$(sha < "$TARGET")" = "$(cat "$STAMP")" ]; then
    :   # written by this script and untouched since: reproducible, no backup needed
  else
    bak="$TARGET.bak.$(date +%Y%m%d-%H%M%S)"
    while [ -e "$bak" ] || [ -L "$bak" ]; do bak="$bak.1"; done
    echo "backup: $TARGET -> $bak (changed outside pi/sync-models.sh)"
    mv "$TARGET" "$bak"
    fix_mode "$bak"   # it holds credentials too
  fi
fi
mv "$NEW" "$TARGET"
NEW=""
fix_mode "$TARGET"
sha < "$TARGET" > "$STAMP"
echo "updated: $TARGET ($(jq -r '[.providers[]?.models[]?.id] | join(", ")' "$TARGET"))"

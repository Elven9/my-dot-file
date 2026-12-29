#!/usr/bin/env bash
#
# pi/sync-settings.sh: merge the shared pi settings into ~/.pi/agent/settings.json.
#
#   pi/settings.base.json             (this repo)  settings shared by all machines.
#   <agent dir>/settings.local.json   (per machine, not in git, optional)
#                                     overrides of shared settings on this machine.
#
#   settings.json = settings.json deep-merged with base, then local (later wins; arrays
#   are replaced, not merged). Unlike models.json, pi writes to this file itself, so keys
#   in neither input (changelog versions, terminal, ...) are kept as they are.
#   Removing a key from base does not remove it from machines that already have it.
#
# REENTRANT, like install.sh:
#   - settings.json already has these values -> left alone ("ok:");
#   - otherwise the old file is kept as settings.json.bak.<timestamp>.
#
# Usage: pi/sync-settings.sh          (agent dir: $PI_CODING_AGENT_DIR or ~/.pi/agent)
#
set -euo pipefail

DOTFILES="$(cd "$(dirname "$0")/.." && pwd)"
BASE="$DOTFILES/pi/settings.base.json"
AGENT_DIR="${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}"
TARGET="$AGENT_DIR/settings.json"
LOCAL="$AGENT_DIR/settings.local.json"

if ! command -v jq >/dev/null 2>&1; then
  echo "note: jq is not installed; skipping pi settings (it comes from the Brewfile)"
  exit 0
fi

inputs=()
for f in "$TARGET" "$BASE" "$LOCAL"; do
  if [ ! -e "$f" ] && [ "$f" != "$BASE" ]; then continue; fi
  jq -e 'type == "object"' "$f" >/dev/null 2>&1 || { echo "error: $f is not a valid JSON object" >&2; exit 1; }
  inputs+=("$f")
done

mkdir -p "$AGENT_DIR"
NEW="$(mktemp "$AGENT_DIR/.settings.json.XXXXXX")"
trap 'rm -f "$NEW"' EXIT
jq -s 'reduce .[] as $x ({}; . * $x)' "${inputs[@]}" > "$NEW"

if [ -e "$TARGET" ] && [ "$(jq -S . "$TARGET")" = "$(jq -S . "$NEW")" ]; then
  echo "ok:     $TARGET"
  exit 0
fi

if [ -e "$TARGET" ] || [ -L "$TARGET" ]; then
  bak="$TARGET.bak.$(date +%Y%m%d-%H%M%S)"
  while [ -e "$bak" ] || [ -L "$bak" ]; do bak="$bak.1"; done
  echo "backup: $TARGET -> $bak"
  mv "$TARGET" "$bak"
fi
chmod 644 "$NEW"
mv "$NEW" "$TARGET"
echo "updated: $TARGET"

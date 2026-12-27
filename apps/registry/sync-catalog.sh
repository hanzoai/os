#!/usr/bin/env bash
# sync-catalog.sh — Sync canonical 99-app catalog from hanzo.app/.well-known/app-catalog.json
# Validates schema structure before replacing local catalog. Never modifies entitlements.
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
URL="${HANZO_CATALOG_URL:-https://hanzo.app/.well-known/app-catalog.json}"
OUT="${SCRIPT_DIR}/app-catalog.json"
FROM_FILE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --url) URL="$2"; shift 2 ;;
    --from-file) FROM_FILE="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    -h|--help)
      echo "Usage: sync-catalog.sh [--url URL | --from-file PATH] [--out PATH]"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

if [[ -n "$FROM_FILE" ]]; then
  cp "$FROM_FILE" "$TMP"
else
  curl -fsSL --max-time 15 "$URL" -o "$TMP"
fi

SUMMARY="$(jq -er '
  if (.version | type) != "string" then error("missing version")
  elif (.apps | type) != "array" or (.apps | length) == 0 then error("missing apps list")
  else .
  end
  | .apps as $apps
  | if ([ $apps[] | has("id") and has("name") and has("url") and has("status") and has("owner") and has("probe") ] | all | not)
    then error("app missing required field")
    elif (($apps | map(.id) | unique | length) != ($apps | length))
    then error("duplicate app id")
    else "Validated \($apps | length) apps (version \(.version))"
    end
' "$TMP")"
echo "$SUMMARY"

mv "$TMP" "$OUT"
echo "Updated $OUT"

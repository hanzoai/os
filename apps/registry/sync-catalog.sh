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

python3 - "$TMP" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert isinstance(data.get("version"), str), "missing version"
apps = data.get("apps")
assert isinstance(apps, list) and len(apps) > 0, "missing apps list"
seen = set()
for app in apps:
    for req in ("id", "name", "url", "status", "owner", "probe"):
        assert req in app, f"app missing {req}: {app}"
    assert app["id"] not in seen, f"duplicate id: {app['id']}"
    seen.add(app["id"])
print(f"Validated {len(apps)} apps (version {data['version']})")
PY

mv "$TMP" "$OUT"
echo "Updated $OUT"

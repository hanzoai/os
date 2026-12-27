#!/usr/bin/env bash
# generate.sh — Generate Hanzo OS desktop launchers and Quickshell app registry from app-catalog.json.
#
# IAM + Entitlement service + hanzod + Cloud ingress strictly enforce paid access.
# This generator only emits open-source launcher metadata invoking `hanzo-desktop-open <id>`.
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CATALOG="${SCRIPT_DIR}/app-catalog.json"
DESKTOP_DIR=""
REGISTRY_OUT=""

usage() {
  cat <<'EOF'
Usage: generate.sh [--catalog PATH] --desktop-dir PATH --registry-out PATH

Generate Hanzo 99-app .desktop launchers and apps-registry.json from app-catalog.json.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --catalog) CATALOG="$2"; shift 2 ;;
    --desktop-dir) DESKTOP_DIR="$2"; shift 2 ;;
    --registry-out) REGISTRY_OUT="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "generate.sh: unknown option '$1'" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$DESKTOP_DIR" || -z "$REGISTRY_OUT" ]]; then
  echo "generate.sh: --desktop-dir and --registry-out are required" >&2
  usage >&2
  exit 2
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "generate.sh: jq is required" >&2
  exit 1
fi

if [[ ! -f "$CATALOG" ]]; then
  echo "generate.sh: catalog not found: $CATALOG" >&2
  exit 1
fi

COUNT="$(jq -r '(.apps // []) | length' "$CATALOG")"
if [[ "$COUNT" -eq 0 ]]; then
  echo "generate.sh: catalog contains zero apps" >&2
  exit 1
fi

mkdir -p "$DESKTOP_DIR" "$(dirname "$REGISTRY_OUT")"

while IFS= read -r -d '' app_id && IFS= read -r -d '' entry_content; do
  printf '%s' "$entry_content" > "${DESKTOP_DIR}/hanzo-app-${app_id}.desktop"
done < <(
  jq -j '
    .apps[]
    | .id as $id
    | .name as $name
    | (.suite // "Hanzo") as $suite
    | (.tier // "free") as $tier
    | (.hip // "") as $hip
    | (.status // "beta") as $status
    | ($name + " (" + $suite + ", " + $tier + ")" + (if $hip != "" then " [" + $hip + "]" else "" end)) as $comment
    | ($suite | ascii_downcase | gsub(" "; ";")) as $suite_kw
    | $id + "\u0000" + (
        [
          "[Desktop Entry]",
          "Type=Application",
          "Version=1.5",
          "Name=" + $name,
          "GenericName=Hanzo " + $suite,
          "Comment=" + $comment,
          "Exec=hanzo-desktop-open " + $id,
          "Terminal=false",
          "Icon=applications-internet",
          "Categories=Network;Hanzo;",
          "Keywords=hanzo;" + $id + ";" + $suite_kw + ";" + $tier + ";",
          "X-Hanzo-App-Id=" + $id,
          "X-Hanzo-Suite=" + $suite,
          "X-Hanzo-Tier=" + $tier,
          "X-Hanzo-Status=" + $status,
          ""
        ] | join("\n")
      ) + "\u0000"
  ' "$CATALOG"
)

jq '
  {
    version: (.version // "1.0.0"),
    source: (.source // "https://hanzo.app/.well-known/app-catalog.json"),
    entitlementOwner: "iam+entitlement-service+hanzod+cloud-ingress",
    count: (.apps | length),
    apps: [
      .apps[] | {
        id: .id,
        name: .name,
        suite: (.suite // "Hanzo"),
        tier: (.tier // "free"),
        status: (.status // "beta"),
        hip: (.hip // ""),
        number: (if has("number") then .number else null end),
        workspaceRoute: (.workspaceRoute // ("/" + .id)),
        embedMode: (.embedMode // "redirect"),
        url: .url,
        desktopFile: ("hanzo-app-" + .id + ".desktop")
      }
    ]
  }
' "$CATALOG" > "$REGISTRY_OUT"

echo "Generated ${COUNT} desktop entries in ${DESKTOP_DIR} and ${REGISTRY_OUT}"

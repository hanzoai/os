#!/usr/bin/env bash
# installers/nixos/install.sh — Apply or install native NixOS Hanzo OS configuration.
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

DRY_RUN=0
TARGET="desktop"
ARCH="$(uname -m)"
FLAKE_REF="${HANZO_OS_FLAKE:-$REPO_ROOT}"

usage() {
  cat <<'EOF'
Usage: install.sh [options]

Options:
  --target <desktop|headless|generic|business>  NixOS target profile (default: desktop)
  --arch <x86_64|aarch64>                       Override architecture (default: host arch)
  --flake <ref>                                 Flake path or URI (default: repo root)
  --dry-run                                     Run `nixos-rebuild dry-activate` / print command
  -h, --help                                    Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target) TARGET="$2"; shift 2 ;;
    --arch) ARCH="$2"; shift 2 ;;
    --flake) FLAKE_REF="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "${TARGET}:${ARCH}" in
  desktop:x86_64)   ATTR="hanzo-os" ;;
  desktop:aarch64)  ATTR="hanzo-os-aarch64" ;;
  headless:x86_64)  ATTR="hanzo-os-headless" ;;
  headless:aarch64) ATTR="hanzo-os-headless-aarch64" ;;
  generic:*)        ATTR="hanzo-os-generic" ;;
  business:*)       ATTR="hanzo-os-business" ;;
  *) echo "Unsupported target/arch: ${TARGET}/${ARCH}" >&2; exit 2 ;;
esac

CMD=(sudo nixos-rebuild switch --flake "${FLAKE_REF}#${ATTR}")
if [[ "$DRY_RUN" -eq 1 ]]; then
  printf '[dry-run] %s\n' "${CMD[*]}"
  exit 0
fi

exec "${CMD[@]}"

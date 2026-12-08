#!/usr/bin/env bash
# installers/iso/build-iso.sh — Build bootable Hanzo OS NixOS ISO image (x86_64 or aarch64).
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export PATH="/nix/var/nix/profiles/default/bin:${PATH}"

ARCH="${1:-$(uname -m)}"
DRY_RUN=0
if [[ "${2:-}" == "--dry-run" || "$ARCH" == "--dry-run" ]]; then
  DRY_RUN=1
  [[ "$ARCH" == "--dry-run" ]] && ARCH="$(uname -m)"
fi

case "$ARCH" in
  x86_64|amd64)   ATTR="nixosConfigurations.hanzo-os-iso-x86_64.config.system.build.isoImage" ;;
  aarch64|arm64)  ATTR="nixosConfigurations.hanzo-os-iso-aarch64.config.system.build.isoImage" ;;
  -h|--help)
    echo "Usage: build-iso.sh [x86_64|aarch64] [--dry-run]"
    exit 0
    ;;
  *)
    echo "Unsupported architecture: $ARCH (use x86_64 or aarch64)" >&2
    exit 2
    ;;
esac

CMD=(nix --extra-experimental-features "nix-command flakes" build "${REPO_ROOT}#${ATTR}" -o "${REPO_ROOT}/result-iso-${ARCH}")
if [[ "$DRY_RUN" -eq 1 ]]; then
  printf '[dry-run] %s\n' "${CMD[*]}"
  exit 0
fi

echo "Building Hanzo OS ISO (${ARCH})..."
"${CMD[@]}"
echo "ISO ready at: ${REPO_ROOT}/result-iso-${ARCH}/iso/"

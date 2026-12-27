#!/usr/bin/env bash
# installers/nixos/install.sh — Apply or install native NixOS Hanzo OS configuration.
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

DRY_RUN=0
TARGET="desktop"
ARCH="$(uname -m)"
[[ "$ARCH" == "arm64" ]] && ARCH="aarch64"
FLAKE_REF="${HANZO_OS_FLAKE:-$REPO_ROOT}"
WALLET_ADDRESS=""
HAS_WALLET_ADDRESS=0
WALLET_FILE="/var/lib/hanzo/wallet-address"

usage() {
  cat <<'EOF'
Usage: install.sh [options]

Options:
  --target <desktop|headless|generic|business|bc250|rog-ally-x|gaming-pc>
                                                NixOS target profile (default: desktop)
  --arch <x86_64|aarch64>                       Override architecture (default: host arch)
  --flake <ref>                                 Flake path or URI (default: repo root)
  --wallet-address <addr>                       Public EVM (0x...) or Hanzo Bech32 (hanzo1...) address
                                                written to /var/lib/hanzo/wallet-address (chmod 0600)
  --dry-run                                     Print actions and nixos-rebuild command without applying
  -h, --help                                    Show this help message
EOF
}

validate_wallet_address() {
  local addr="$1"
  local evm_re='^0x[0-9a-fA-F]{40}$'
  local bech32_re='^hanzo1[qpzry9x8gf2tvdw0s3jn54khce6mua7l]{38,84}$'

  if [[ -z "$addr" ]] || [[ "$addr" =~ [[:space:]] ]]; then
    return 1
  fi
  if [[ "$addr" =~ $evm_re ]] || [[ "$addr" =~ $bech32_re ]]; then
    return 0
  fi
  return 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      [[ $# -ge 2 ]] || { echo "Missing value for --target" >&2; usage >&2; exit 2; }
      TARGET="$2"; shift 2 ;;
    --arch)
      [[ $# -ge 2 ]] || { echo "Missing value for --arch" >&2; usage >&2; exit 2; }
      ARCH="$2"; shift 2 ;;
    --flake)
      [[ $# -ge 2 ]] || { echo "Missing value for --flake" >&2; usage >&2; exit 2; }
      FLAKE_REF="$2"; shift 2 ;;
    --wallet-address)
      [[ $# -ge 2 ]] || { echo "Missing value for --wallet-address" >&2; usage >&2; exit 2; }
      WALLET_ADDRESS="$2"; HAS_WALLET_ADDRESS=1; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "${TARGET}:${ARCH}" in
  desktop:x86_64)    ATTR="hanzo-os" ;;
  desktop:aarch64)   ATTR="hanzo-os-aarch64" ;;
  headless:x86_64)   ATTR="hanzo-os-headless" ;;
  headless:aarch64)  ATTR="hanzo-os-headless-aarch64" ;;
  generic:*)         ATTR="hanzo-os-generic" ;;
  business:*)        ATTR="hanzo-os-business" ;;
  bc250:x86_64)      ATTR="hanzo-bc250" ;;
  rog-ally-x:x86_64) ATTR="hanzo-rog-ally-x" ;;
  gaming-pc:x86_64)  ATTR="hanzo-gaming-pc" ;;
  *) echo "Unsupported target/arch: ${TARGET}/${ARCH}" >&2; exit 2 ;;
esac

if [[ "$HAS_WALLET_ADDRESS" -eq 1 ]]; then
  if ! validate_wallet_address "$WALLET_ADDRESS"; then
    echo "Invalid --wallet-address: expected a public 0x (40-hex) EVM or hanzo1... Bech32 address (private keys, mnemonics, and whitespace are rejected)" >&2
    exit 2
  fi
fi

CMD=(sudo nixos-rebuild switch --flake "${FLAKE_REF}#${ATTR}")
if [[ "$DRY_RUN" -eq 1 ]]; then
  if [[ "$HAS_WALLET_ADDRESS" -eq 1 ]]; then
    printf '[dry-run] install -d -m 0750 /var/lib/hanzo && write public wallet address to %s (chmod 0600, outside /nix/store)\n' "$WALLET_FILE"
  fi
  printf '[dry-run] %s\n' "${CMD[*]}"
  exit 0
fi

if [[ "$HAS_WALLET_ADDRESS" -eq 1 ]]; then
  sudo install -d -m 0750 /var/lib/hanzo
  printf '%s\n' "$WALLET_ADDRESS" | sudo sh -c 'umask 077 && cat > "$1" && chmod 0600 "$1"' _ "$WALLET_FILE"
fi

exec "${CMD[@]}"

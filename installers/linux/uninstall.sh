#!/usr/bin/env bash
# installers/linux/uninstall.sh — Cleanly uninstall Hanzo Desktop overlay from Linux / DGX OS hosts.
#
# Restores default GNOME/Wayland session cleanly and NEVER touches GNOME, host system packages, or NVIDIA/CUDA/ROCm drivers.
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

DRY_RUN=0
PURGE_CONFIG=0
REMOVE_HOST_OVERLAY=0
SESSION_DEST="/usr/share/wayland-sessions/hanzo-desktop.desktop"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/hanzo-os"

log() { printf '[hanzo-uninstall] %s\n' "$*"; }
run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run]'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

usage() {
  cat <<'EOF'
Usage: uninstall.sh [options]

Cleanly removes the Hanzo Desktop session and user units, restoring host GNOME defaults.

Options:
  --dry-run          Preview uninstall actions without modifying the host
  --purge-config     Also delete ~/.config/hanzo and ~/.config/quickshell/hanzo
  --host-overlay     Also remove Linux host-level 90-hanzo-os-* drop-ins and slices
  -h, --help         Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --purge-config) PURGE_CONFIG=1; shift ;;
    --host-overlay) REMOVE_HOST_OVERLAY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log "Uninstalling Hanzo Desktop overlay (GNOME, host system packages, NVIDIA/CUDA/ROCm drivers, and Nix remain intact)."

# 1. Stop & disable Hanzo user services
if command -v systemctl >/dev/null 2>&1; then
  run systemctl --user disable --now hanzod.service 2>/dev/null || true
  run systemctl --user disable --now hanzo-appd.service 2>/dev/null || true
  run systemctl --user stop hanzo-desktop.target 2>/dev/null || true
  run systemctl --user daemon-reload 2>/dev/null || true
fi

# 2. Remove GDM/SDDM Hanzo Wayland session entry
if [[ -f "$SESSION_DEST" || "$DRY_RUN" -eq 1 ]]; then
  log "Removing Wayland session entry ${SESSION_DEST}"
  run sudo rm -f "$SESSION_DEST"
fi

# 3. Optionally remove Linux host-level overlay drop-ins
if [[ "$REMOVE_HOST_OVERLAY" -eq 1 ]]; then
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run] %s/apply-host-overlay.sh --remove\n' "$SCRIPT_DIR"
  else
    bash "${SCRIPT_DIR}/apply-host-overlay.sh" --remove
  fi
fi

# 4. Restore GNOME default session in AccountsService if user was set to hanzo-desktop
if account=$(id -un 2>/dev/null); then
  ACCOUNTS_FILE="/var/lib/AccountsService/users/${account}"
  if [[ -r "$ACCOUNTS_FILE" ]] && grep -q 'hanzo-desktop' "$ACCOUNTS_FILE" 2>/dev/null; then
    log "Restoring default GNOME session in ${ACCOUNTS_FILE}"
    run sudo sed -i 's/hanzo-desktop/gnome/g' "$ACCOUNTS_FILE"
  fi
fi

# 5. Clean cache & optional config directories
run rm -rf "${CACHE_HOME}/hanzo"
if [[ "$PURGE_CONFIG" -eq 1 ]]; then
  run rm -rf "${CONFIG_HOME}/hanzo" "${CONFIG_HOME}/quickshell/hanzo"
  log "Removed ${CONFIG_HOME}/hanzo and ${CONFIG_HOME}/quickshell/hanzo"
fi

# 6. Record uninstall marker
run mkdir -p "${STATE_DIR}"
if [[ "$DRY_RUN" -eq 0 ]]; then
  printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "${STATE_DIR}/last-uninstall"
else
  printf '[dry-run] record timestamp in %s/last-uninstall\n' "${STATE_DIR}"
fi

log "Uninstall complete. Default GNOME session is restored."

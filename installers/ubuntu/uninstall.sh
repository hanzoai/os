#!/usr/bin/env bash
# installers/ubuntu/uninstall.sh — Cleanly uninstall Hanzo Desktop from Ubuntu / DGX OS.
#
# Restores default GNOME/Wayland session cleanly and NEVER touches GNOME, APT, or NVIDIA/CUDA drivers.
# License: MIT OR Apache-2.0
set -euo pipefail

DRY_RUN=0
PURGE_CONFIG=0
SESSION_DEST="/usr/share/wayland-sessions/hanzo-desktop.desktop"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/hanzo-os"

log() { printf '[hanzo-uninstall] %s\n' "$*"; }
run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run] %s\n' "$*"
  else
    eval "$@"
  fi
}

usage() {
  cat <<'EOF'
Usage: uninstall.sh [options]

Cleanly removes the Hanzo Desktop session and user units, restoring Ubuntu / DGX GNOME defaults.

Options:
  --dry-run        Preview uninstall actions without modifying the host
  --purge-config   Also delete ~/.config/hanzo, ~/.config/hypr, and ~/.config/quickshell/hanzo
  -h, --help       Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --purge-config) PURGE_CONFIG=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log "Uninstalling Hanzo Desktop overlay (GNOME, APT, NVIDIA/CUDA drivers, and Nix remain intact)."

# 1. Stop & disable Hanzo user services
if command -v systemctl >/dev/null 2>&1; then
  run "systemctl --user disable --now hanzod.service 2>/dev/null || true"
  run "systemctl --user stop hanzo-desktop.target 2>/dev/null || true"
  run "systemctl --user daemon-reload 2>/dev/null || true"
fi

# 2. Remove GDM/SDDM Hanzo Wayland session entry
if [[ -f "$SESSION_DEST" || "$DRY_RUN" -eq 1 ]]; then
  log "Removing Wayland session entry ${SESSION_DEST}"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run] sudo rm -f "%s"\n' "$SESSION_DEST"
  else
    sudo rm -f "$SESSION_DEST"
  fi
fi

# 3. Restore GNOME default session in AccountsService if user was set to hanzo-desktop
ACCOUNTS_FILE="/var/lib/AccountsService/users/${USER}"
if [[ -r "$ACCOUNTS_FILE" ]] && grep -q 'hanzo-desktop' "$ACCOUNTS_FILE" 2>/dev/null; then
  log "Restoring default GNOME session in ${ACCOUNTS_FILE}"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run] sudo sed -i "s/hanzo-desktop/ubuntu/g" "%s"\n' "$ACCOUNTS_FILE"
  else
    sudo sed -i 's/hanzo-desktop/ubuntu/g' "$ACCOUNTS_FILE"
  fi
fi

# 4. Clean cache & optional config directories
run "rm -rf '${CACHE_HOME}/hanzo'"
if [[ "$PURGE_CONFIG" -eq 1 ]]; then
  run "rm -rf '${CONFIG_HOME}/hanzo' '${CONFIG_HOME}/quickshell/hanzo'"
  log "Removed ${CONFIG_HOME}/hanzo and ${CONFIG_HOME}/quickshell/hanzo"
fi

# 5. Record uninstall marker
run "mkdir -p '${STATE_DIR}'"
if [[ "$DRY_RUN" -eq 0 ]]; then
  printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "${STATE_DIR}/last-uninstall"
else
  printf '[dry-run] record timestamp in %s/last-uninstall\n' "$STATE_DIR"
fi

log "Uninstall complete. Default GNOME session is restored."

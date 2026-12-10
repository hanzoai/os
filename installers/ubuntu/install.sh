#!/usr/bin/env bash
# installers/ubuntu/install.sh — Non-destructive Hanzo OS installer for Ubuntu & NVIDIA DGX OS.
#
# Guarantees:
#   - NEVER removes GNOME, APT packages, NVIDIA/CUDA/GB10 drivers, or running inference services.
#   - Installs Nix (only if absent), applies the portable Home Manager hanzo-desktop profile,
#     and registers /usr/share/wayland-sessions/hanzo-desktop.desktop side-by-side with GNOME.
#   - Supports --dry-run to preview every step without modifying the system.
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

DRY_RUN=0
INSTALL_SESSION=1
PROFILE=""
FLAKE_REF="${HANZO_OS_FLAKE:-$REPO_ROOT}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/hanzo-os"
BACKUP_DIR="${STATE_DIR}/backup/$(date +%Y%m%dT%H%M%S)"
SESSION_DEST="/usr/share/wayland-sessions/hanzo-desktop.desktop"

log() { printf '[hanzo-install] %s\n' "$*"; }
run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run] %s\n' "$*"
  else
    eval "$@"
  fi
}

usage() {
  cat <<'EOF'
Usage: install.sh [options]

Non-destructively installs Hanzo Desktop alongside GNOME on Ubuntu / NVIDIA DGX OS.

Options:
  --dry-run                Preview all actions without modifying the host
  --profile <dgx|ubuntu>   Override auto-detected Home Manager host profile
  --flake <ref>            Flake path or URI (default: local repo root)
  --no-session             Skip registering /usr/share/wayland-sessions/hanzo-desktop.desktop
  -h, --help               Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --profile) PROFILE="$2"; shift 2 ;;
    --flake) FLAKE_REF="$2"; shift 2 ;;
    --no-session) INSTALL_SESSION=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

ARCH="$(uname -m)"

detect_profile() {
  if [[ -n "$PROFILE" ]]; then
    case "$PROFILE" in
      dgx)
        [[ "$ARCH" == "aarch64" ]] && echo "hanzo-dgx" || echo "hanzo-dgx-x86_64"
        ;;
      ubuntu)
        [[ "$ARCH" == "aarch64" ]] && echo "hanzo-ubuntu-aarch64" || echo "hanzo-ubuntu"
        ;;
      *)
        echo "$PROFILE"
        ;;
    esac
    return
  fi

  if [[ -f /etc/dgx-release ]] || grep -qi 'nvidia\|dgx' /proc/version 2>/dev/null; then
    [[ "$ARCH" == "aarch64" ]] && echo "hanzo-dgx" || echo "hanzo-dgx-x86_64"
  else
    [[ "$ARCH" == "aarch64" ]] && echo "hanzo-ubuntu-aarch64" || echo "hanzo-ubuntu"
  fi
}

HM_ATTR="$(detect_profile)"
log "Target arch: ${ARCH} | Home Manager profile: ${FLAKE_REF}#${HM_ATTR}"
log "Safety check: GNOME, APT, NVIDIA/CUDA drivers, and running services will NOT be touched."

# 1. Snapshot rollback state before touching user config
log "Recording rollback snapshot at ${BACKUP_DIR}"
run "mkdir -p '${BACKUP_DIR}'"
if [[ -f "${HOME}/.config/hanzo/theme/current" ]]; then
  run "cp '${HOME}/.config/hanzo/theme/current' '${BACKUP_DIR}/theme.current'"
fi
if [[ -f "${SESSION_DEST}" ]]; then
  run "cp '${SESSION_DEST}' '${BACKUP_DIR}/hanzo-desktop.desktop.prev'"
fi
if [[ "$DRY_RUN" -eq 0 ]]; then
  cat > "${STATE_DIR}/last-install.json" <<EOF
{
  "timestamp": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "arch": "${ARCH}",
  "profile": "${HM_ATTR}",
  "flake": "${FLAKE_REF}",
  "backupDir": "${BACKUP_DIR}",
  "sessionRegistered": ${INSTALL_SESSION}
}
EOF
else
  printf '[dry-run] write %s/last-install.json\n' "${STATE_DIR}"
fi

# 2. Ensure Nix is present (never overwrites existing Nix installation)
export PATH="/nix/var/nix/profiles/default/bin:${HOME}/.nix-profile/bin:${PATH}"
if command -v nix >/dev/null 2>&1; then
  log "Nix already installed: $(nix --version)"
else
  log "Nix not detected — installing multi-user Nix daemon (non-destructive)"
  run "curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install --no-confirm"
fi

# 3. Apply Home Manager hanzo-desktop profile
log "Applying Home Manager profile: ${FLAKE_REF}#${HM_ATTR}"
run "nix --extra-experimental-features 'nix-command flakes' run home-manager/release-24.05 -- switch --flake '${FLAKE_REF}#${HM_ATTR}' -b hanzo-backup"

# 4. Register GDM/SDDM Wayland session entry alongside GNOME
if [[ "$INSTALL_SESSION" -eq 1 ]]; then
  SESSION_SRC="${REPO_ROOT}/desktop/session/hanzo-desktop.desktop"
  log "Registering Wayland session entry at ${SESSION_DEST} (alongside GNOME)"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run] sudo install -D -m 0644 "%s" "%s"\n' "${SESSION_SRC}" "${SESSION_DEST}"
  else
    sudo install -D -m 0644 "${SESSION_SRC}" "${SESSION_DEST}"
  fi
else
  log "Skipping system Wayland session registration (--no-session)"
fi

# 5. Enable hanzod user service without disturbing any running host inference servers
if command -v systemctl >/dev/null 2>&1; then
  log "Enabling user systemd service hanzod.service"
  run "systemctl --user daemon-reload || true"
  run "systemctl --user enable --now hanzod.service || true"
fi

log "Done! Log out and select 'Hanzo' in GDM/SDDM (GNOME remains available and untouched)."
log "To revert at any time: ${SCRIPT_DIR}/rollback.sh or ${SCRIPT_DIR}/uninstall.sh"

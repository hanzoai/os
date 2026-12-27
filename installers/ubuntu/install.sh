#!/usr/bin/env bash
# installers/ubuntu/install.sh — Non-destructive Hanzo OS NixOS-on-Ubuntu overlay installer (Ubuntu 24.04/26.04 & DGX OS).
#
# Guarantees:
#   - NEVER removes GNOME, APT packages, NVIDIA/CUDA/GB10 or AMD ROCm drivers, or running inference services.
#   - Installs Nix (only if absent), applies the pinned release-25.05 Home Manager hanzo-desktop profile,
#     optionally stages host KVM/FD/sysctl/earlyoom drop-ins via apply-host-overlay.sh,
#     and registers /usr/share/wayland-sessions/hanzo-desktop.desktop side-by-side with GNOME.
#   - Supports --dry-run to preview every step without modifying the system.
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

DRY_RUN=0
INSTALL_SESSION=1
APPLY_HOST_OVERLAY=0
R8127_STABILITY=0
START_HANZOD=1
PROFILE=""
FLAKE_REF="${HANZO_OS_FLAKE:-$REPO_ROOT}"
HOME_MANAGER_RELEASE="release-25.05"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/hanzo-os"
BACKUP_DIR="${STATE_DIR}/backup/$(date +%Y%m%dT%H%M%S)"
SESSION_DEST="/usr/share/wayland-sessions/hanzo-desktop.desktop"

log() { printf '[hanzo-install] %s\n' "$*"; }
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
Usage: install.sh [options]

Non-destructively installs the Hanzo OS NixOS-on-Ubuntu overlay alongside GNOME
on Ubuntu 24.04/26.04 (x86_64 & aarch64) and NVIDIA DGX OS.

Options:
  --dry-run                                 Preview all actions without modifying the host
  --profile <dgx|ubuntu|rocm|cuda|<attr>>   Override auto-detected Home Manager host profile
  --flake <ref>                             Flake path or URI (default: local repo root)
  --host-overlay                            Also apply Ubuntu host KVM/FD/sysctl/earlyoom drop-ins
  --r8127-stability                         Include Realtek r8127/r8169 stability modprobe drop-in (with --host-overlay)
  --no-session                              Skip registering /usr/share/wayland-sessions/hanzo-desktop.desktop
  --no-start-hanzod                         Do not enable/start user hanzod.service during install
  -h, --help                                Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --profile)
      [[ $# -ge 2 ]] || { echo "Missing value for --profile" >&2; usage >&2; exit 2; }
      PROFILE="$2"; shift 2 ;;
    --flake)
      [[ $# -ge 2 ]] || { echo "Missing value for --flake" >&2; usage >&2; exit 2; }
      FLAKE_REF="$2"; shift 2 ;;
    --host-overlay) APPLY_HOST_OVERLAY=1; shift ;;
    --r8127-stability) R8127_STABILITY=1; shift ;;
    --no-session) INSTALL_SESSION=0; shift ;;
    --no-start-hanzod) START_HANZOD=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

ARCH="$(uname -m)"
case "$ARCH" in
  arm64) ARCH="aarch64" ;;
esac

detect_profile() {
  if [[ -n "$PROFILE" ]]; then
    case "$PROFILE" in
      dgx)
        [[ "$ARCH" == "aarch64" ]] && echo "hanzo-dgx" || echo "hanzo-dgx-x86_64"
        ;;
      ubuntu)
        [[ "$ARCH" == "aarch64" ]] && echo "hanzo-ubuntu-aarch64" || echo "hanzo-ubuntu"
        ;;
      rocm)
        echo "hanzo-ubuntu-rocm"
        ;;
      cuda)
        [[ "$ARCH" == "aarch64" ]] && echo "hanzo-ubuntu-cuda-aarch64" || echo "hanzo-ubuntu-cuda"
        ;;
      *)
        echo "$PROFILE"
        ;;
    esac
    return
  fi

  if [[ -f /etc/dgx-release ]] || grep -qi 'nvidia\|dgx' /proc/version 2>/dev/null; then
    [[ "$ARCH" == "aarch64" ]] && echo "hanzo-dgx" || echo "hanzo-dgx-x86_64"
  elif [[ "$ARCH" == "x86_64" ]] && { [[ -e /dev/kfd ]] || grep -qs "0x1002" /sys/class/drm/card*/device/vendor 2>/dev/null; }; then
    echo "hanzo-ubuntu-rocm"
  elif [[ -e /dev/nvidia0 ]] || [[ -d /proc/driver/nvidia ]]; then
    [[ "$ARCH" == "aarch64" ]] && echo "hanzo-ubuntu-cuda-aarch64" || echo "hanzo-ubuntu-cuda"
  else
    [[ "$ARCH" == "aarch64" ]] && echo "hanzo-ubuntu-aarch64" || echo "hanzo-ubuntu"
  fi
}

HM_ATTR="$(detect_profile)"
log "Target arch: ${ARCH} | Home Manager profile: ${FLAKE_REF}#${HM_ATTR} (${HOME_MANAGER_RELEASE})"
log "Safety check: GNOME, APT, NVIDIA/CUDA drivers, and running services will NOT be touched."

# 1. Snapshot rollback state before touching user config
log "Recording rollback snapshot at ${BACKUP_DIR}"
run mkdir -p "${BACKUP_DIR}"
if [[ -f "${HOME}/.config/hanzo/theme/current" ]]; then
  run cp "${HOME}/.config/hanzo/theme/current" "${BACKUP_DIR}/theme.current"
fi
if [[ -f "${SESSION_DEST}" ]]; then
  run cp "${SESSION_DEST}" "${BACKUP_DIR}/hanzo-desktop.desktop.prev"
fi
if [[ "$DRY_RUN" -eq 0 ]]; then
  cat > "${STATE_DIR}/last-install.json" <<EOF
{
  "timestamp": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "arch": "${ARCH}",
  "profile": "${HM_ATTR}",
  "homeManagerRelease": "${HOME_MANAGER_RELEASE}",
  "flake": "${FLAKE_REF}",
  "backupDir": "${BACKUP_DIR}",
  "sessionRegistered": ${INSTALL_SESSION},
  "hostOverlayApplied": ${APPLY_HOST_OVERLAY}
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
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run] curl --proto =https --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install --no-confirm\n'
  else
    curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install --no-confirm
  fi
fi

# 3. Apply Home Manager hanzo-desktop profile (pinned to release-25.05 matching flake.lock)
log "Applying Home Manager profile: ${FLAKE_REF}#${HM_ATTR}"
run nix --extra-experimental-features 'nix-command flakes' \
  run "home-manager/${HOME_MANAGER_RELEASE}" -- \
  switch --flake "${FLAKE_REF}#${HM_ATTR}" -b hanzo-backup

# 4. Optional Ubuntu host-level KVM/FD/sysctl/earlyoom overlay drop-ins
if [[ "$APPLY_HOST_OVERLAY" -eq 1 ]]; then
  OVERLAY_ARGS=(--arch "$ARCH")
  if [[ "$R8127_STABILITY" -eq 1 ]]; then
    OVERLAY_ARGS+=(--r8127-stability)
  fi
  if [[ "$DRY_RUN" -eq 1 ]]; then
    bash "${SCRIPT_DIR}/apply-host-overlay.sh" --dry-run "${OVERLAY_ARGS[@]}"
  else
    bash "${SCRIPT_DIR}/apply-host-overlay.sh" --apply "${OVERLAY_ARGS[@]}"
  fi
else
  log "Host-level KVM/FD/sysctl/earlyoom drop-ins skipped (pass --host-overlay to stage them)."
fi

# 5. Register GDM/SDDM Wayland session entry alongside GNOME
if [[ "$INSTALL_SESSION" -eq 1 ]]; then
  SESSION_SRC="${REPO_ROOT}/desktop/session/hanzo-desktop.desktop"
  log "Registering Wayland session entry at ${SESSION_DEST} (alongside GNOME)"
  run sudo install -D -m 0644 "${SESSION_SRC}" "${SESSION_DEST}"
else
  log "Skipping system Wayland session registration (--no-session)"
fi

# 6. Enable hanzod user service without disturbing any running host inference servers
if [[ "$START_HANZOD" -eq 1 ]] && command -v systemctl >/dev/null 2>&1; then
  log "Enabling user systemd service hanzod.service"
  run systemctl --user daemon-reload || true
  run systemctl --user enable --now hanzod.service || true
else
  log "Skipping automatic user hanzod.service activation."
fi

log "Done! Log out and select 'Hanzo' in GDM/SDDM (GNOME remains available and untouched)."
log "To revert at any time: ${SCRIPT_DIR}/rollback.sh or ${SCRIPT_DIR}/uninstall.sh"

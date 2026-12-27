#!/usr/bin/env bash
# installers/ubuntu/rollback.sh — Roll back Hanzo OS Home Manager generation and optional host overlay drop-ins.
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

DRY_RUN=0
LIST_ONLY=0
ROLLBACK_HOST_OVERLAY=0
TARGET_GEN=""
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/hanzo-os"

log() { printf '[hanzo-rollback] %s\n' "$*"; }

usage() {
  cat <<'EOF'
Usage: rollback.sh [options]

Rolls back the Home Manager generation applied by Hanzo OS without touching GNOME or host drivers.

Options:
  --dry-run              Preview rollback actions without modifying state
  --list                 List available Home Manager generations
  --generation <id>      Activate a specific Home Manager generation ID
  --host-overlay         Also roll back Ubuntu host-level 90-hanzo-os-* drop-ins
  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --list) LIST_ONLY=1; shift ;;
    --generation)
      [[ $# -ge 2 ]] || { echo "Missing value for --generation" >&2; usage >&2; exit 2; }
      TARGET_GEN="$2"; shift 2 ;;
    --host-overlay) ROLLBACK_HOST_OVERLAY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

export PATH="/nix/var/nix/profiles/default/bin:${HOME}/.nix-profile/bin:${PATH}"

HM_BIN=""
if command -v home-manager >/dev/null 2>&1; then
  HM_BIN="home-manager"
fi

if [[ "$LIST_ONLY" -eq 1 ]]; then
  if [[ -n "$HM_BIN" ]]; then
    "$HM_BIN" generations
  else
    log "home-manager is not currently installed in PATH."
  fi
  exit 0
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
  log "Dry-run rollback preview:"
  if [[ -n "$TARGET_GEN" ]]; then
    printf '[dry-run] activate Home Manager generation %s\n' "$TARGET_GEN"
  else
    printf '[dry-run] activate previous Home Manager generation (second-newest in home-manager generations)\n'
  fi
  if [[ "$ROLLBACK_HOST_OVERLAY" -eq 1 ]]; then
    printf '[dry-run] %s/apply-host-overlay.sh --rollback\n' "$SCRIPT_DIR"
  fi
  printf '[dry-run] restore theme/config backups from %s/backup if present\n' "$STATE_DIR"
  printf '[dry-run] systemctl --user daemon-reload && systemctl --user restart hanzod.service || true\n'
  exit 0
fi

if [[ -z "$HM_BIN" ]]; then
  log "home-manager binary not found; checking nix profile rollback"
  nix profile rollback || {
    log "No Nix profile generation to roll back."
    exit 1
  }
else
  GEN_LIST="$("$HM_BIN" generations)"
  if [[ -n "$TARGET_GEN" ]]; then
    ACTIVATE_PATH="$(printf '%s\n' "$GEN_LIST" | awk -v id="$TARGET_GEN" '$5 == id {print $7; exit}')"
  else
    ACTIVATE_PATH="$(printf '%s\n' "$GEN_LIST" | sed -n '2p' | awk '{print $7}')"
  fi

  if [[ -z "${ACTIVATE_PATH:-}" || ! -x "${ACTIVATE_PATH}/activate" ]]; then
    log "No previous Home Manager generation found to roll back to."
    printf '%s\n' "$GEN_LIST"
    exit 1
  fi

  log "Activating generation: ${ACTIVATE_PATH}"
  "${ACTIVATE_PATH}/activate"
fi

if [[ "$ROLLBACK_HOST_OVERLAY" -eq 1 ]]; then
  bash "${SCRIPT_DIR}/apply-host-overlay.sh" --rollback
fi

# Restore saved theme preference if recorded
LATEST_BACKUP=""
if [[ -d "${STATE_DIR}/backup" ]]; then
  LATEST_BACKUP="$(find "${STATE_DIR}/backup" -mindepth 1 -maxdepth 1 -type d | sort -r | head -n 1 || true)"
fi
if [[ -n "$LATEST_BACKUP" && -f "${LATEST_BACKUP}/theme.current" ]]; then
  PREV_THEME="$(cat "${LATEST_BACKUP}/theme.current")"
  log "Restoring previous theme '${PREV_THEME}'"
  if command -v hanzo-theme >/dev/null 2>&1; then
    hanzo-theme set "$PREV_THEME" || true
  fi
fi

if command -v systemctl >/dev/null 2>&1; then
  systemctl --user daemon-reload || true
  systemctl --user restart hanzod.service || true
fi

log "Rollback complete."

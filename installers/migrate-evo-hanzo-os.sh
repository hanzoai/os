#!/usr/bin/env bash
# installers/migrate-evo-hanzo-os.sh — Safe, non-destructive pre-flight & cutover helper for EVO.
#
# Dry-run by default: inspects /data preservation (models, PG18, zt-data, local-prod,
# Quasar voter keys), verifies preserved partition vs target root / backup integrity,
# and validates declarative .#evo config before any native Hanzo OS cutover.
#
# Pass --execute ONLY during an authorized physical maintenance window on evo after
# mounting the target root (/mnt) and EFI (/mnt/boot) partitions.
#
# License: MIT OR Apache-2.0
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

EXECUTE=0
FLAKE_REF="${REPO_ROOT}#evo"
TARGET_ROOT="/mnt"
DATA_DIR="/data"
BACKUP_DIR=""
ROOT_DEV="/dev/disk/by-label/hanzo-evo-root"
EFI_DEV="/dev/disk/by-label/HANZO-EFI"

usage() {
  cat <<'EOF'
Usage: migrate-evo-hanzo-os.sh [options]

Safe, non-destructive Hanzo OS cutover helper for evo (dry-run by default).

Options:
  --execute             Execute native Hanzo OS install into <target> after ALL gates pass.
                        (Default: dry-run only; zero disk, mount, or system mutations.)
  --flake <ref>         Flake target to install (default: <repo-root>#evo)
  --target-root <dir>   Target Hanzo OS install mountpoint (default: /mnt)
  --data-dir <dir>      Preserved /data mountpoint to verify (default: /data)
  --backup-dir <dir>    Verified off-host or secondary-disk backup directory
                        (e.g. /mnt/backup/evo-pre-hanzo-os)
  --root-dev <dev>      Expected target Hanzo OS root block device
                        (default: /dev/disk/by-label/hanzo-evo-root)
  --efi-dev <dev>       Expected target EFI block device
                        (default: /dev/disk/by-label/HANZO-EFI)
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --execute) EXECUTE=1; shift ;;
    --flake) FLAKE_REF="$2"; shift 2 ;;
    --target-root) TARGET_ROOT="$2"; shift 2 ;;
    --data-dir) DATA_DIR="$2"; shift 2 ;;
    --backup-dir) BACKUP_DIR="$2"; shift 2 ;;
    --root-dev) ROOT_DEV="$2"; shift 2 ;;
    --efi-dev) EFI_DEV="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

BLOCKERS=0
WARNINGS=0

info()  { printf '  [INFO] %s\n' "$1"; }
pass()  { printf '  [PASS] %s\n' "$1"; }
warn()  { WARNINGS=$((WARNINGS + 1)); printf '  [WARN] %s\n' "$1"; }
block() { BLOCKERS=$((BLOCKERS + 1)); printf '  [FAIL] %s\n' "$1"; }

mount_source_of() {
  local path="$1"
  if [[ ! -e "$path" ]]; then
    return 1
  fi
  if command -v findmnt >/dev/null 2>&1; then
    findmnt -no SOURCE --target "$path" 2>/dev/null | head -n1
  else
    df -P "$path" 2>/dev/null | awk 'NR==2 {print $1}'
  fi
}

mount_target_of() {
  local path="$1"
  if [[ ! -e "$path" ]]; then
    return 1
  fi
  if command -v findmnt >/dev/null 2>&1; then
    findmnt -no TARGET --target "$path" 2>/dev/null | head -n1
  else
    df -P "$path" 2>/dev/null | awk 'NR==2 {print $6}'
  fi
}

resolve_dev() {
  local dev="$1"
  if [[ -e "$dev" ]]; then
    readlink -f "$dev" 2>/dev/null || printf '%s\n' "$dev"
  else
    printf '%s\n' "$dev"
  fi
}

has_any_path() {
  local base="$1"
  shift
  local rel=""
  for rel in "$@"; do
    if [[ -e "${base}/${rel}" ]]; then
      printf '%s\n' "${base}/${rel}"
      return 0
    fi
  done
  return 1
}

printf '=== Hanzo OS EVO Safe Cutover Pre-Flight ===\n'
if [[ "$EXECUTE" -eq 1 ]]; then
  printf 'Mode:        EXECUTE (fail-closed; runs Hanzo OS install only if 0 blockers)\n'
else
  printf 'Mode:        DRY-RUN (default; read-only, zero disk or system changes)\n'
fi
printf 'Flake:       %s\n' "$FLAKE_REF"
printf 'Target root: %s\n' "$TARGET_ROOT"
printf 'Data dir:    %s\n' "$DATA_DIR"
printf 'Backup dir:  %s\n' "${BACKUP_DIR:-<not specified>}"

# ---------------------------------------------------------------------------
# 1. Declarative repo pre-flight (/etc/hanzo, hanzo-kube, apps99, zero legacy)
# ---------------------------------------------------------------------------
printf '\n1. Declarative .#evo repository invariants\n'
EVO_NIX="${REPO_ROOT}/hosts/evo/default.nix"
OS_NIX="${REPO_ROOT}/modules/system/hanzo-os.nix"

if [[ -f "$EVO_NIX" && -f "$OS_NIX" ]]; then
  if grep -q 'apps99.enable = true' "$EVO_NIX" \
    && grep -q 'configDir = "/etc/hanzo/kube"' "$EVO_NIX" \
    && grep -q 'iamIssuer = "https://hanzo.id"' "$EVO_NIX" \
    && grep -q 'hanzo-kube' "$OS_NIX"; then
    pass "hosts/evo/default.nix enables native hanzo-kube (/etc/hanzo/kube + Hanzo IAM OIDC), hanzod, and apps99"
  else
    block "hosts/evo/default.nix or modules/system/hanzo-os.nix missing required native hanzo-kube/apps99 declarations"
  fi

  if grep -rn '/etc/rancher' "${REPO_ROOT}/hosts/evo" "${REPO_ROOT}/modules/system" >/dev/null 2>&1; then
    block "Legacy /etc/rancher reference detected in hosts/evo/ or modules/system/"
  else
    pass "Zero /etc/rancher references in hosts/evo/ and modules/system/"
  fi
else
  warn "Repository files not found under ${REPO_ROOT}; skipping local flake source checks"
fi

# ---------------------------------------------------------------------------
# 2. Preserved /data partition and off-host/secondary backup verification
# ---------------------------------------------------------------------------
printf '\n2. Preserved /data partition & backup safety\n'
DATA_SEPARATE_PARTITION=0
BACKUP_VERIFIED=0
DATA_SRC=""
ROOT_SRC="$(mount_source_of "/" || true)"
ROOT_SRC_REAL="$(resolve_dev "${ROOT_SRC:-}")"

if [[ -d "$DATA_DIR" ]]; then
  DATA_SRC="$(mount_source_of "$DATA_DIR" || true)"
  DATA_MNT="$(mount_target_of "$DATA_DIR" || true)"
  DATA_SRC_REAL="$(resolve_dev "${DATA_SRC:-}")"
  info "${DATA_DIR} mounted on ${DATA_MNT:-unknown} (source: ${DATA_SRC:-unknown})"

  if [[ -n "$DATA_SRC_REAL" && -n "$ROOT_SRC_REAL" && "$DATA_SRC_REAL" != "$ROOT_SRC_REAL" && "$DATA_MNT" != "/" ]]; then
    DATA_SEPARATE_PARTITION=1
    pass "${DATA_DIR} resides on its own preserved partition (${DATA_SRC_REAL}), distinct from / (${ROOT_SRC_REAL})"
  else
    warn "${DATA_DIR} shares the root filesystem (${DATA_SRC_REAL:-unknown}); verified off-partition backup is REQUIRED before cutover"
  fi
else
  warn "${DATA_DIR} does not exist on this host"
fi

if [[ -n "$BACKUP_DIR" ]]; then
  if [[ -d "$BACKUP_DIR" ]]; then
    BACKUP_SRC="$(mount_source_of "$BACKUP_DIR" || true)"
    BACKUP_SRC_REAL="$(resolve_dev "${BACKUP_SRC:-}")"
    if [[ -n "$(ls -A "$BACKUP_DIR" 2>/dev/null || true)" ]]; then
      CHECKSUM_FILE=""
      for candidate in "SHA256SUMS" "sha256sum.txt" "checksums.sha256"; do
        if [[ -f "${BACKUP_DIR}/${candidate}" ]]; then
          CHECKSUM_FILE="${BACKUP_DIR}/${candidate}"
          break
        fi
      done
      if [[ -n "$CHECKSUM_FILE" ]]; then
        if (cd "$BACKUP_DIR" && sha256sum -c "$(basename "$CHECKSUM_FILE")" >/dev/null 2>&1); then
          BACKUP_VERIFIED=1
          pass "Verified backup checksums in ${CHECKSUM_FILE} (device: ${BACKUP_SRC_REAL:-unknown})"
        else
          block "Backup checksum verification FAILED for ${CHECKSUM_FILE}"
        fi
      else
        BACKUP_VERIFIED=1
        warn "Backup directory ${BACKUP_DIR} exists and is non-empty (no SHA256SUMS manifest found; recommend generating one)"
      fi
    else
      block "Backup directory ${BACKUP_DIR} is empty"
    fi
  else
    block "Specified --backup-dir ${BACKUP_DIR} does not exist"
  fi
fi

if [[ "$DATA_SEPARATE_PARTITION" -eq 0 && "$BACKUP_VERIFIED" -eq 0 ]]; then
  block "/data is neither on a preserved separate partition nor backed up via a verified --backup-dir"
fi

# ---------------------------------------------------------------------------
# 3. Critical /data payload presence audit (zero secret/key contents printed)
# ---------------------------------------------------------------------------
printf '\n3. Critical /data payload inventory (models, PG18, zt-data, local-prod, Quasar voter keys)\n'

check_payload() {
  local label="$1"
  shift
  local found=""
  if [[ -d "$DATA_DIR" ]]; then
    found="$(has_any_path "$DATA_DIR" "$@" || true)"
  fi
  if [[ -z "$found" && -n "$BACKUP_DIR" && -d "$BACKUP_DIR" ]]; then
    found="$(has_any_path "$BACKUP_DIR" "$@" || true)"
  fi
  if [[ -n "$found" ]]; then
    pass "${label}: verified at ${found}"
  else
    block "${label}: not found under ${DATA_DIR}${BACKUP_DIR:+ or ${BACKUP_DIR}}"
  fi
}

check_payload "models" \
  "models"
check_payload "PG18" \
  "pg18" "postgresql/18" "postgres" "pg18-dump.sql" "pg_dumpall.sql" "pg_dumpall.sql.zst"
check_payload "zt-data" \
  "zt-data"
check_payload "local-prod" \
  "local-prod"

QUASAR_FOUND=""
for qpath in \
  "${DATA_DIR}/quasar" \
  "${DATA_DIR}/quasar-keys" \
  "${DATA_DIR}/hanzod/quasar" \
  "/etc/hanzo/quasar" \
  "${BACKUP_DIR:+${BACKUP_DIR}/quasar}" \
  "${BACKUP_DIR:+${BACKUP_DIR}/quasar-keys}"; do
  if [[ -n "$qpath" && -e "$qpath" ]]; then
    QUASAR_FOUND="$qpath"
    break
  fi
done
if [[ -n "$QUASAR_FOUND" ]]; then
  pass "Quasar voter keys: verified present at ${QUASAR_FOUND} (contents not inspected/logged)"
else
  block "Quasar voter keys: not found under ${DATA_DIR}/{quasar,quasar-keys,hanzod/quasar} or /etc/hanzo/quasar${BACKUP_DIR:+ or ${BACKUP_DIR}}"
fi

# ---------------------------------------------------------------------------
# 4. Target install mount & device collision guard
# ---------------------------------------------------------------------------
printf '\n4. Target Hanzo OS install mount & partition isolation\n'
TARGET_SRC=""
if [[ -d "$TARGET_ROOT" ]]; then
  TARGET_MNT="$(mount_target_of "$TARGET_ROOT" || true)"
  TARGET_SRC="$(mount_source_of "$TARGET_ROOT" || true)"
  TARGET_SRC_REAL="$(resolve_dev "${TARGET_SRC:-}")"
  if [[ "$TARGET_MNT" == "$TARGET_ROOT" ]]; then
    pass "Target root ${TARGET_ROOT} is mounted (source: ${TARGET_SRC_REAL:-unknown})"
    if [[ -n "${DATA_SRC:-}" ]]; then
      DATA_SRC_REAL="$(resolve_dev "$DATA_SRC")"
      if [[ "$TARGET_SRC_REAL" == "$DATA_SRC_REAL" ]]; then
        block "SAFETY STOP: target root ${TARGET_ROOT} (${TARGET_SRC_REAL}) is the SAME device as ${DATA_DIR}!"
      else
        pass "Target root (${TARGET_SRC_REAL}) is isolated from preserved ${DATA_DIR} (${DATA_SRC_REAL})"
      fi
    fi
  else
    block "Target root ${TARGET_ROOT} is not a mounted filesystem (expected ${ROOT_DEV} mounted at ${TARGET_ROOT})"
  fi

  BOOT_MNT="$(mount_target_of "${TARGET_ROOT}/boot" 2>/dev/null || true)"
  if [[ "$BOOT_MNT" == "${TARGET_ROOT}/boot" ]]; then
    pass "Target EFI boot ${TARGET_ROOT}/boot is mounted (expected ${EFI_DEV})"
  else
    block "Target EFI boot ${TARGET_ROOT}/boot is not mounted (expected ${EFI_DEV})"
  fi
else
  block "Target root directory ${TARGET_ROOT} does not exist"
fi

if [[ -e "$ROOT_DEV" ]]; then
  ROOT_DEV_REAL="$(resolve_dev "$ROOT_DEV")"
  if [[ -n "${DATA_SRC:-}" && "$ROOT_DEV_REAL" == "$(resolve_dev "$DATA_SRC")" ]]; then
    block "SAFETY STOP: --root-dev (${ROOT_DEV_REAL}) points to the same block device as ${DATA_DIR}!"
  else
    pass "Target root device exists: ${ROOT_DEV} -> ${ROOT_DEV_REAL}"
  fi
else
  warn "Target root label ${ROOT_DEV} not present on this host yet"
fi

if command -v nixos-install >/dev/null 2>&1; then
  pass "Native installer binary found at $(command -v nixos-install)"
else
  block "Native installer binary is not installed in PATH (must run from Hanzo OS live ISO / installer environment)"
fi

# ---------------------------------------------------------------------------
# 5. Summary & dry-run / execute gate
# ---------------------------------------------------------------------------
INSTALL_CMD=(nixos-install --root "$TARGET_ROOT" --flake "$FLAKE_REF")

printf '\n=== Summary ===\n'
printf 'Blockers: %d\n' "$BLOCKERS"
printf 'Warnings: %d\n' "$WARNINGS"
printf 'Planned command: %s\n' "${INSTALL_CMD[*]}"

if [[ "$EXECUTE" -eq 0 ]]; then
  printf '\n[DRY-RUN] No disks, partitions, mounts, or Hanzo OS generations were modified.\n'
  if [[ "$BLOCKERS" -gt 0 ]]; then
    printf '[DRY-RUN] Resolve all %d blocker(s) above on evo before re-running with --execute.\n' "$BLOCKERS"
  else
    printf '[DRY-RUN] All safety gates passed. Re-run with --execute to perform cutover.\n'
  fi
  exit 0
fi

if [[ "$EUID" -ne 0 ]]; then
  echo "ERROR: --execute requires root privileges (run via sudo from Hanzo OS live ISO)." >&2
  exit 1
fi

if [[ "$BLOCKERS" -gt 0 ]]; then
  echo "ERROR: Refusing --execute because ${BLOCKERS} safety blocker(s) failed. Zero changes were made." >&2
  exit 1
fi

printf '\n[EXECUTE] All safety gates passed; invoking: %s\n' "${INSTALL_CMD[*]}"
exec "${INSTALL_CMD[@]}"

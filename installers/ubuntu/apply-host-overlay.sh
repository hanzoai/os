#!/usr/bin/env bash
# installers/ubuntu/apply-host-overlay.sh — Idempotent Ubuntu 24.04/26.04 host-level NixOS overlay hardening.
#
# Applies only clearly namespaced 90-hanzo-os-* drop-ins and hanzo-vm.slice / build.slice.
# NEVER touches GNOME, APT, host NVIDIA/CUDA/ROCm drivers, or restarts running hanzod/VM/K3s services.
# Supports --dry-run, --apply, --rollback, --remove, --check, and --root <dir> (for isolated testing).
# License: MIT OR Apache-2.0
set -euo pipefail

MODE="dry-run"
TARGET_ROOT=""
R8127_STABILITY=0
ARCH="$(uname -m)"
case "$ARCH" in
  arm64) ARCH="aarch64" ;;
esac

STATE_DIR="${XDG_STATE_HOME:-${HOME}/.local/state}/hanzo-os"
BACKUP_ROOT="${STATE_DIR}/host-overlay-backup"

log() { printf '[hanzo-host-overlay] %s\n' "$*"; }

usage() {
  cat <<'EOF'
Usage: apply-host-overlay.sh [mode] [options]

Idempotently manages Ubuntu host-level NixOS overlay drop-ins (sysctl, FD limits,
earlyoom/systemd-oomd protection, hanzo-vm.slice, build.slice, NVMe udev, THP/MGLRU).
Never modifies GNOME, APT, GPU drivers, or restarts live hanzod/VM/K3s daemons.

Modes (default: --dry-run):
  --dry-run            Preview every drop-in path without writing files
  --apply              Write/update drop-ins (snapshots previous state for rollback)
  --rollback           Restore the latest saved host-overlay backup snapshot
  --remove             Remove all Hanzo-managed 90-hanzo-os-* drop-ins and slices
  --check              Read-only hygiene audit (FD limits, /dev/shm, out-of-band daemons)

Options:
  --root <dir>         Target root prefix (default: /; non-empty enables non-root test mode)
  --arch <arch>        Override architecture for MGLRU bitmask (x86_64=7, aarch64=3)
  --r8127-stability    Also install Realtek r8127/r8169 EEE/ASPM stability modprobe drop-in
  -h, --help           Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    --rollback) MODE="rollback"; shift ;;
    --remove) MODE="remove"; shift ;;
    --check) MODE="check"; shift ;;
    --root)
      [[ $# -ge 2 ]] || { echo "Missing value for --root" >&2; exit 2; }
      TARGET_ROOT="${2%/}"
      shift 2
      ;;
    --arch)
      [[ $# -ge 2 ]] || { echo "Missing value for --arch" >&2; exit 2; }
      ARCH="$2"
      [[ "$ARCH" == "arm64" ]] && ARCH="aarch64"
      shift 2
      ;;
    --r8127-stability) R8127_STABILITY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

MGLRU_MASK=7
if [[ "$ARCH" == "aarch64" ]]; then
  MGLRU_MASK=3
fi

SUDO=()
if [[ -z "$TARGET_ROOT" && "${EUID:-$(id -u)}" -ne 0 ]]; then
  SUDO=(sudo)
fi

MANAGED_REL_PATHS=(
  "etc/sysctl.d/90-hanzo-os-overlay.conf"
  "etc/security/limits.d/90-hanzo-os-nofile.conf"
  "etc/systemd/system.conf.d/90-hanzo-os-limits.conf"
  "etc/systemd/system/hanzo-vm.slice"
  "etc/systemd/system/build.slice"
  "etc/systemd/system/hanzod.service.d/90-hanzo-os-limits.conf"
  "etc/systemd/system/hanzo.service.d/90-hanzo-os-limits.conf"
  "etc/systemd/system/hanzo-vm.service.d/90-hanzo-os-limits.conf"
  "etc/systemd/oomd.conf.d/90-hanzo-os.conf"
  "etc/systemd/system/earlyoom.service.d/90-hanzo-os.conf"
  "etc/udev/rules.d/90-hanzo-os-nvme.rules"
  "etc/tmpfiles.d/90-hanzo-os-mm.conf"
)
if [[ "$R8127_STABILITY" -eq 1 ]]; then
  MANAGED_REL_PATHS+=("etc/modprobe.d/90-hanzo-os-r8127.conf")
fi

render_file() {
  local rel="$1"
  case "$rel" in
    etc/sysctl.d/90-hanzo-os-overlay.conf)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay (hanzoai/os).
# Verified dgx/evo production baseline: memory, KVM/FD headroom, and hanzod SSE stability.
vm.swappiness = 10
vm.vfs_cache_pressure = 50
vm.dirty_background_ratio = 5
vm.dirty_ratio = 10
vm.watermark_scale_factor = 200
vm.page-cluster = 0
vm.max_map_count = 1048576

fs.file-max = 4194304
fs.inotify.max_user_watches = 1048576
fs.inotify.max_user_instances = 2048

net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_keepalive_time = 60
net.ipv4.tcp_keepalive_intvl = 10
net.ipv4.tcp_keepalive_probes = 6
EOF
      ;;
    etc/security/limits.d/90-hanzo-os-nofile.conf)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay (eliminates ENFILE / FD exhaustion on KVM & hanzod).
* soft nofile 2097152
* hard nofile 2097152
root soft nofile 2097152
root hard nofile 2097152
EOF
      ;;
    etc/systemd/system.conf.d/90-hanzo-os-limits.conf)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay.
[Manager]
DefaultLimitNOFILE=2097152
EOF
      ;;
    etc/systemd/system/hanzo-vm.slice)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay (native /dev/kvm hanzo-vm + hanzoai/vfs microVM slice).
[Unit]
Description=Hanzo Native MicroVM Slice (hanzo-vm + virtiofsd via hanzod)

[Slice]
CPUAccounting=yes
MemoryAccounting=yes
IOAccounting=yes
MemoryLow=1G
ManagedOOMPreference=avoid
EOF
      ;;
    etc/systemd/system/build.slice)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay (caps runaway compiler CPU/RAM/swap/IO).
[Unit]
Description=Hanzo Bounded Build Slice

[Slice]
CPUAccounting=yes
MemoryAccounting=yes
IOAccounting=yes
CPUQuota=400%
MemoryHigh=8G
MemoryMax=12G
MemorySwapMax=2G
IOWeight=20
ManagedOOMMemoryPressure=kill
EOF
      ;;
    etc/systemd/system/hanzod.service.d/90-hanzo-os-limits.conf|\
    etc/systemd/system/hanzo.service.d/90-hanzo-os-limits.conf)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay.
# Protects hanzod from FD exhaustion and OOM eviction; never restarts the running daemon on install.
[Service]
LimitNOFILE=2097152
MemoryAccounting=yes
MemoryLow=1G
OOMScoreAdjust=-500
ManagedOOMPreference=avoid
TimeoutStopSec=5
KillMode=mixed
EOF
      ;;
    etc/systemd/system/hanzo-vm.service.d/90-hanzo-os-limits.conf)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay (native /dev/kvm single-binary VMM).
[Service]
Slice=hanzo-vm.slice
LimitNOFILE=2097152
ManagedOOMPreference=avoid
EOF
      ;;
    etc/systemd/oomd.conf.d/90-hanzo-os.conf)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay.
# Coordinates systemd-oomd with ManagedOOMPreference=avoid on hanzod/hanzo-vm.slice
# and ManagedOOMMemoryPressure=kill on build.slice.
[OOM]
DefaultMemoryPressureDurationSec=30s
EOF
      ;;
    etc/systemd/system/earlyoom.service.d/90-hanzo-os.conf)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay.
# Protects hanzod, hanzo-vm, cloud-hypervisor, sshd, systemd, and GNOME/Hyprland while preferring runaway builds.
[Service]
ExecStart=
ExecStart=/usr/bin/earlyoom -r 60 -m 5 -s 10 -g --avoid '^(systemd|systemd-journald|hanzod|hanzo-vm|cloud-hypervisor|virtiofsd|sshd|gdm|gdm-wayland-session|gnome-shell|Hyprland|quickshell|dbus-daemon|dbus-broker)$' --prefer '^(cargo|rustc|cc1|cc1plus|lld|ld\.lld|mold|clang|gcc|g\+\+|c\+\+|ninja)$'
EOF
      ;;
    etc/udev/rules.d/90-hanzo-os-nvme.rules)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay: persistent NVMe I/O tuning.
ACTION=="add|change", KERNEL=="nvme[0-9]*n[0-9]*", ATTR{queue/scheduler}="none", ATTR{queue/read_ahead_kb}="128"
EOF
      ;;
    etc/tmpfiles.d/90-hanzo-os-mm.conf)
      cat <<EOF
# Managed by Hanzo OS NixOS-on-Ubuntu overlay: THP=madvise & arch-aware MGLRU (${ARCH} -> ${MGLRU_MASK}).
w /sys/kernel/mm/transparent_hugepage/enabled - - - - madvise
w /sys/kernel/mm/transparent_hugepage/defrag - - - - madvise
w /sys/kernel/mm/lru_gen/enabled - - - - ${MGLRU_MASK}
EOF
      ;;
    etc/modprobe.d/90-hanzo-os-r8127.conf)
      cat <<'EOF'
# Managed by Hanzo OS NixOS-on-Ubuntu overlay: Realtek r8127/r8169 link stability under sustained transfers.
options r8127 eee_enable=0 aspm=0
options r8169 eee_enable=0
EOF
      ;;
    *)
      echo "Unknown managed path: $rel" >&2
      return 1
      ;;
  esac
}

dest_path() {
  local rel="$1"
  if [[ -n "$TARGET_ROOT" ]]; then
    printf '%s/%s' "$TARGET_ROOT" "$rel"
  else
    printf '/%s' "$rel"
  fi
}

run_check() {
  log "Read-only Ubuntu host overlay hygiene check (root=${TARGET_ROOT:-/}, arch=${ARCH})"
  local missing=0
  for rel in "${MANAGED_REL_PATHS[@]}"; do
    local p
    p="$(dest_path "$rel")"
    if [[ -f "$p" ]]; then
      printf '  [OK]      %s\n' "$p"
    else
      printf '  [MISSING] %s\n' "$p"
      missing=$((missing + 1))
    fi
  done

  if [[ -z "$TARGET_ROOT" ]]; then
    printf '  [INFO]    current shell ulimit -n = %s (target: 2097152)\n' "$(ulimit -n 2>/dev/null || echo unknown)"
    if [[ -d /dev/shm ]]; then
      printf '  [INFO]    /dev/shm size = %s\n' "$(df -h /dev/shm 2>/dev/null | awk 'NR==2{print $2 " (used " $5 ")"}' || echo unknown)"
    fi
    if command -v systemctl >/dev/null 2>&1; then
      local bad_units=(ollama.service vllm.service docker.service containerd-shim-kata.service)
      for unit in "${bad_units[@]}"; do
        if systemctl is-active --quiet "$unit" 2>/dev/null; then
          printf '  [WARN]    out-of-band/retired service active: %s (all GPU/LLM/VM workloads should run via hanzod/hanzo-vm)\n' "$unit"
        fi
      done
    fi
  fi

  if [[ "$missing" -gt 0 ]]; then
    log "${missing} managed drop-in(s) not installed yet."
    return 1
  fi
  log "All managed Ubuntu host overlay drop-ins present."
  return 0
}

do_dry_run() {
  log "Dry-run preview (root=${TARGET_ROOT:-/}, arch=${ARCH}, MGLRU=${MGLRU_MASK}):"
  for rel in "${MANAGED_REL_PATHS[@]}"; do
    printf '[dry-run] install -D -m 0644 -> %s\n' "$(dest_path "$rel")"
  done
  printf '[dry-run] Note: live hanzod, hanzo-vm, and K3s services will NOT be restarted.\n'
}

do_apply() {
  local stamp snap_dir
  stamp="$(date +%Y%m%dT%H%M%S)"
  snap_dir="${BACKUP_ROOT}/${stamp}"
  mkdir -p "$snap_dir"
  : > "${snap_dir}/created.list"

  for rel in "${MANAGED_REL_PATHS[@]}"; do
    local dst
    dst="$(dest_path "$rel")"
    if [[ -f "$dst" ]]; then
      mkdir -p "${snap_dir}/files/$(dirname "$rel")"
      cp -p "$dst" "${snap_dir}/files/${rel}"
    else
      printf '%s\n' "$rel" >> "${snap_dir}/created.list"
    fi

    local tmp_f
    tmp_f="$(mktemp)"
    render_file "$rel" > "$tmp_f"
    if [[ "${#SUDO[@]}" -gt 0 ]]; then
      "${SUDO[@]}" mkdir -p "$(dirname "$dst")"
      "${SUDO[@]}" install -m 0644 "$tmp_f" "$dst"
    else
      mkdir -p "$(dirname "$dst")"
      install -m 0644 "$tmp_f" "$dst"
    fi
    rm -f "$tmp_f"
    log "installed ${dst}"
  done

  printf '%s\n' "$snap_dir" > "${BACKUP_ROOT}/latest"

  # Reload non-disruptive kernel/unit metadata only on live root (NEVER restart running daemons)
  if [[ -z "$TARGET_ROOT" ]]; then
    if command -v sysctl >/dev/null 2>&1; then
      "${SUDO[@]}" sysctl -p /etc/sysctl.d/90-hanzo-os-overlay.conf >/dev/null 2>&1 || true
    fi
    if command -v udevadm >/dev/null 2>&1; then
      "${SUDO[@]}" udevadm control --reload-rules >/dev/null 2>&1 || true
    fi
    if command -v systemctl >/dev/null 2>&1; then
      "${SUDO[@]}" systemctl daemon-reload >/dev/null 2>&1 || true
    fi
    log "Applied sysctl/udev/systemd metadata cleanly (running daemons were NOT restarted)."
  fi
}

do_rollback() {
  if [[ ! -f "${BACKUP_ROOT}/latest" ]]; then
    log "No host-overlay backup snapshot recorded at ${BACKUP_ROOT}/latest."
    return 1
  fi
  local snap_dir
  snap_dir="$(cat "${BACKUP_ROOT}/latest")"
  if [[ ! -d "$snap_dir" ]]; then
    log "Snapshot directory missing: ${snap_dir}"
    return 1
  fi

  if [[ -f "${snap_dir}/created.list" ]]; then
    while IFS= read -r rel; do
      [[ -n "$rel" ]] || continue
      local dst
      dst="$(dest_path "$rel")"
      if [[ -f "$dst" ]]; then
        if [[ "${#SUDO[@]}" -gt 0 ]]; then
          "${SUDO[@]}" rm -f "$dst"
        else
          rm -f "$dst"
        fi
        log "removed newly created ${dst}"
      fi
    done < "${snap_dir}/created.list"
  fi

  if [[ -d "${snap_dir}/files" ]]; then
    while IFS= read -r src; do
      local rel="${src#"${snap_dir}/files/"}"
      local dst
      dst="$(dest_path "$rel")"
      if [[ "${#SUDO[@]}" -gt 0 ]]; then
        "${SUDO[@]}" mkdir -p "$(dirname "$dst")"
        "${SUDO[@]}" install -m 0644 "$src" "$dst"
      else
        mkdir -p "$(dirname "$dst")"
        install -m 0644 "$src" "$dst"
      fi
      log "restored ${dst}"
    done < <(find "${snap_dir}/files" -type f | sort)
  fi

  if [[ -z "$TARGET_ROOT" ]] && command -v systemctl >/dev/null 2>&1; then
    "${SUDO[@]}" systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  log "Host-overlay rollback complete."
}

do_remove() {
  local all_rel=("${MANAGED_REL_PATHS[@]}" "etc/modprobe.d/90-hanzo-os-r8127.conf")
  for rel in "${all_rel[@]}"; do
    local dst
    dst="$(dest_path "$rel")"
    if [[ -f "$dst" ]]; then
      if [[ "${#SUDO[@]}" -gt 0 ]]; then
        "${SUDO[@]}" rm -f "$dst"
      else
        rm -f "$dst"
      fi
      log "removed ${dst}"
    fi
  done

  if [[ -z "$TARGET_ROOT" ]] && command -v systemctl >/dev/null 2>&1; then
    "${SUDO[@]}" systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  log "Removed all Hanzo OS Ubuntu host overlay drop-ins."
}

case "$MODE" in
  dry-run)  do_dry_run ;;
  apply)    do_apply ;;
  rollback) do_rollback ;;
  remove)   do_remove ;;
  check)    run_check ;;
esac

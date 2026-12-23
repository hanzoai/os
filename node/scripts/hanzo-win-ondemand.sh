#!/usr/bin/env bash
# hanzo-win-ondemand — Socket-activated on-demand Windows build VM helper.
#
# Replaces 24/7 QEMU/libvirt daemons with an on-demand native KVM microVM
# backed by cloud-hypervisor + virtiofsd inside hanzo-vm.slice, with automatic
# idle shutdown so 100% of guest RAM returns to the host when builds finish.
#
# License: MIT OR Apache-2.0
set -euo pipefail

UNIT_NAME="${HANZO_WIN_VM_UNIT:-hanzo-win-ondemand}"
SOCKET_PATH="${HANZO_WIN_VM_SOCKET:-/run/hanzo/win-ondemand.sock}"
API_SOCKET="${HANZO_WIN_VM_API_SOCKET:-/run/hanzo/win-ondemand-api.sock}"
VIRTIOFS_SOCKET="${HANZO_WIN_VM_FS_SOCKET:-/run/hanzo/win-ondemand-fs.sock}"
IMAGE_PATH="${HANZO_WIN_VM_IMAGE:-/data/vms/windows-build/win11-build.raw}"
FIRMWARE_PATH="${HANZO_WIN_VM_FIRMWARE:-/data/vms/windows-build/CLOUDHV.fd}"
SHARE_DIR="${HANZO_WIN_VM_SHARE_DIR:-/data/vms/windows-build/share}"
VCPUS="${HANZO_WIN_VM_VCPUS:-8}"
MEMORY_MIB="${HANZO_WIN_VM_MEMORY_MIB:-16384}"
IDLE_TIMEOUT_SEC="${HANZO_WIN_VM_IDLE_TIMEOUT_SEC:-900}"

usage() {
  cat <<'EOF'
Usage: hanzo-win-ondemand <status|start|stop|trigger|run>

Socket-activated on-demand Windows build VM helper (native KVM + cloud-hypervisor
+ virtiofsd; zero 24/7 QEMU/libvirt footprint).

Commands:
  status    Show socket, service, and runtime configuration status
  start     Start the on-demand Windows build VM service
  stop      Gracefully power down the VM and release 100% of its RAM
  trigger   Wake the VM via its systemd activation socket
  run       Internal entrypoint invoked by hanzo-win-ondemand.service
EOF
}

cmd="${1:-status}"

cleanup() {
  if [[ -n "${CH_PID:-}" ]] && kill -0 "$CH_PID" 2>/dev/null; then
    if command -v ch-remote >/dev/null 2>&1 && [[ -S "$API_SOCKET" ]]; then
      ch-remote --api-socket "$API_SOCKET" power-button >/dev/null 2>&1 || true
      sleep 5
    fi
    kill -TERM "$CH_PID" 2>/dev/null || true
    wait "$CH_PID" 2>/dev/null || true
  fi
  if [[ -n "${FS_PID:-}" ]] && kill -0 "$FS_PID" 2>/dev/null; then
    kill -TERM "$FS_PID" 2>/dev/null || true
    wait "$FS_PID" 2>/dev/null || true
  fi
  rm -f "$API_SOCKET" "$VIRTIOFS_SOCKET"
}

run_vm() {
  if [[ ! -e /dev/kvm ]]; then
    echo "hanzo-win-ondemand: /dev/kvm unavailable (enable KVM / SVM / VMX in firmware)" >&2
    exit 1
  fi
  if ! command -v cloud-hypervisor >/dev/null 2>&1; then
    echo "hanzo-win-ondemand: cloud-hypervisor not found in PATH" >&2
    exit 1
  fi
  if [[ ! -f "$IMAGE_PATH" ]]; then
    echo "hanzo-win-ondemand: disk image not provisioned yet at ${IMAGE_PATH}" >&2
    echo "Provision a raw Windows build image at ${IMAGE_PATH} and firmware at ${FIRMWARE_PATH}." >&2
    exit 1
  fi
  if [[ ! -f "$FIRMWARE_PATH" ]]; then
    echo "hanzo-win-ondemand: UEFI firmware not provisioned yet at ${FIRMWARE_PATH}" >&2
    exit 1
  fi

  mkdir -p "$(dirname "$API_SOCKET")"
  rm -f "$API_SOCKET" "$VIRTIOFS_SOCKET"
  trap cleanup EXIT INT TERM

  local ch_args=(
    --api-socket "$API_SOCKET"
    --cpus "boot=${VCPUS},kvm_hyperv=on"
    --memory "size=${MEMORY_MIB}M,shared=on"
    --firmware "$FIRMWARE_PATH"
    --disk "path=${IMAGE_PATH}"
    --console off
    --serial tty
  )

  if [[ -d "$SHARE_DIR" ]] && command -v virtiofsd >/dev/null 2>&1; then
    virtiofsd \
      --socket-path="$VIRTIOFS_SOCKET" \
      --shared-dir="$SHARE_DIR" \
      --cache=auto \
      --sandbox=none &
    FS_PID=$!
    for _ in $(seq 1 20); do
      [[ -S "$VIRTIOFS_SOCKET" ]] && break
      sleep 0.25
    done
    if [[ -S "$VIRTIOFS_SOCKET" ]]; then
      ch_args+=(--fs "tag=hanzo-build,socket=${VIRTIOFS_SOCKET},num_queues=1,queue_size=512")
    fi
  fi

  echo "[hanzo-win-ondemand] launching cloud-hypervisor (${VCPUS} vCPU, ${MEMORY_MIB} MiB, idle timeout ${IDLE_TIMEOUT_SEC}s)"
  cloud-hypervisor "${ch_args[@]}" &
  CH_PID=$!

  local elapsed=0
  while kill -0 "$CH_PID" 2>/dev/null; do
    sleep 15
    elapsed=$((elapsed + 15))
    if [[ "$IDLE_TIMEOUT_SEC" -gt 0 && "$elapsed" -ge "$IDLE_TIMEOUT_SEC" ]]; then
      echo "[hanzo-win-ondemand] idle timeout (${IDLE_TIMEOUT_SEC}s) reached; powering down VM cleanly"
      break
    fi
  done

  cleanup
  trap - EXIT INT TERM
}

case "$cmd" in
  status)
    echo "=== Hanzo On-Demand Windows Build VM ==="
    echo "Runtime:      native KVM + cloud-hypervisor + virtiofsd (zero 24/7 QEMU/libvirt)"
    echo "Socket:       ${SOCKET_PATH}"
    echo "Image:        ${IMAGE_PATH} ($(if [[ -f "$IMAGE_PATH" ]]; then echo present; else echo not-provisioned; fi))"
    echo "Firmware:     ${FIRMWARE_PATH} ($(if [[ -f "$FIRMWARE_PATH" ]]; then echo present; else echo not-provisioned; fi))"
    echo "Share dir:    ${SHARE_DIR}"
    echo "Resources:    ${VCPUS} vCPU / ${MEMORY_MIB} MiB / idle auto-shutdown ${IDLE_TIMEOUT_SEC}s"
    if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
      echo "Socket unit:  $(systemctl is-active "${UNIT_NAME}.socket" 2>/dev/null || echo inactive)"
      echo "Service unit: $(systemctl is-active "${UNIT_NAME}.service" 2>/dev/null || echo inactive)"
    fi
    ;;
  start)
    exec systemctl start "${UNIT_NAME}.service"
    ;;
  stop)
    exec systemctl stop "${UNIT_NAME}.service"
    ;;
  trigger)
    if [[ -S "$SOCKET_PATH" ]] && command -v python3 >/dev/null 2>&1; then
      python3 - "$SOCKET_PATH" <<'PY'
import socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(5)
s.connect(sys.argv[1])
s.close()
PY
      echo "Triggered ${SOCKET_PATH}"
    else
      exec systemctl start "${UNIT_NAME}.service"
    fi
    ;;
  run)
    run_vm
    ;;
  -h|--help|help)
    usage
    ;;
  *)
    echo "hanzo-win-ondemand: unknown command '$cmd'" >&2
    usage >&2
    exit 2
    ;;
esac

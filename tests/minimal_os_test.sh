#!/usr/bin/env bash
# Validates Hanzo OS minimal Ubuntu Base + tinyconfig Linux kernel invariants.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMON="$ROOT/minimal/kernel/common.fragment"
ARM64="$ROOT/minimal/kernel/arm64.fragment"
X86="$ROOT/minimal/kernel/x86_64.fragment"

require_line() {
  local file="$1"
  local pattern="$2"
  if ! grep -qxF "$pattern" "$file"; then
    echo "FAIL: missing '$pattern' in $file" >&2
    exit 1
  fi
}

# 1. Mandatory apt / dpkg / .deb / systemd / VirtIO / no-modules kernel flags
for flag in \
  "# CONFIG_MODULES is not set" \
  "CONFIG_CC_OPTIMIZE_FOR_SIZE=y" \
  "CONFIG_DEBUG_INFO_NONE=y" \
  "CONFIG_BINFMT_ELF=y" \
  "CONFIG_BINFMT_SCRIPT=y" \
  "CONFIG_FUTEX=y" \
  "CONFIG_POSIX_TIMERS=y" \
  "CONFIG_PROC_FS=y" \
  "CONFIG_SYSFS=y" \
  "CONFIG_DEVTMPFS=y" \
  "CONFIG_SHMEM=y" \
  "CONFIG_TMPFS=y" \
  "CONFIG_UNIX98_PTYS=y" \
  "CONFIG_FILE_LOCKING=y" \
  "CONFIG_MULTIUSER=y" \
  "CONFIG_NAMESPACES=y" \
  "CONFIG_USER_NS=y" \
  "CONFIG_NET=y" \
  "CONFIG_INET=y" \
  "CONFIG_PACKET=y" \
  "CONFIG_UNIX=y" \
  "CONFIG_CRYPTO=y" \
  "CONFIG_CRYPTO_AES=y" \
  "CONFIG_CRYPTO_SHA256=y" \
  "CONFIG_CRYPTO_GCM=y" \
  "CONFIG_CGROUPS=y" \
  "CONFIG_INOTIFY_USER=y" \
  "CONFIG_EPOLL=y" \
  "CONFIG_SIGNALFD=y" \
  "CONFIG_TIMERFD=y" \
  "CONFIG_EXT4_FS=y" \
  "CONFIG_OVERLAY_FS=y" \
  "CONFIG_FUSE_FS=y" \
  "CONFIG_VIRTIO_BLK=y" \
  "CONFIG_VIRTIO_NET=y" \
  "CONFIG_VIRTIO_FS=y" \
  "CONFIG_VIRTIO_MMIO_CMDLINE_DEVICES=y" \
  "CONFIG_VIRTIO_VSOCKETS=y"; do
  require_line "$COMMON" "$flag"
done

require_line "$ARM64" "CONFIG_ARM64=y"
require_line "$ARM64" "CONFIG_OF=y"
require_line "$ARM64" "CONFIG_ARM_AMBA=y"
require_line "$ARM64" "CONFIG_PCI_HOST_GENERIC=y"
require_line "$X86" "CONFIG_64BIT=y"
require_line "$X86" "CONFIG_DMI=y"
require_line "$X86" "CONFIG_DMIID=y"
require_line "$X86" "CONFIG_KVM_GUEST=y"
require_line "$X86" "CONFIG_PVH=y"

# 2. Shell syntax checks
bash -n "$ROOT/minimal/build-kernel.sh"
bash -n "$ROOT/minimal/build-rootfs.sh"
bash -n "$ROOT/minimal/equivs/build-dummy-deb.sh"
bash -n "$ROOT/bench/os-bench.sh"
sh -n "$ROOT/minimal/init/hanzo-init"

# 3. Build and inspect hanzo-kernel-dummy .deb when dpkg-deb is available
if command -v dpkg-deb >/dev/null 2>&1; then
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  DEB="$("$ROOT/minimal/equivs/build-dummy-deb.sh" "$TMP/hanzo-kernel-dummy_1.0.0_all.deb")"
  INFO="$(dpkg-deb -I "$DEB")"
  echo "$INFO" | grep -q "Package: hanzo-kernel-dummy"
  echo "$INFO" | grep -q "linux-image-generic"
  echo "$INFO" | grep -q "linux-image-virtual"
fi

echo "PASS: hanzoai/os minimal Ubuntu Base + tinyconfig kernel invariants"

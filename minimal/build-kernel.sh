#!/usr/bin/env bash
# Build the Hanzo OS minimal tinyconfig-derived Linux kernel (~2-4 MB).
# Run inside Factory CI or an isolated hanzo-vm (never bare hosts).
#
# Usage:
#   KERNEL_SRC=/path/to/linux ARCH=arm64|x86_64 OUT_DIR=./out ./minimal/build-kernel.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ARCH="${ARCH:-$(uname -m)}"
case "$ARCH" in
  aarch64|arm64) KARCH="arm64"; FRAG="arm64.fragment"; IMAGE_REL="arch/arm64/boot/Image.gz" ;;
  x86_64|amd64)  KARCH="x86_64"; FRAG="x86_64.fragment"; IMAGE_REL="arch/x86/boot/bzImage" ;;
  *) echo "unsupported ARCH=$ARCH (expected arm64 or x86_64)" >&2; exit 1 ;;
esac

KERNEL_VERSION="${KERNEL_VERSION:-6.12.19}"
KERNEL_SRC="${KERNEL_SRC:-}"
OUT_DIR="${OUT_DIR:-${SCRIPT_DIR}/out}"
JOBS="${JOBS:-$(nproc)}"
mkdir -p "$OUT_DIR"

WORK=""
cleanup() {
  if [ -n "$WORK" ]; then
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT

if [ -z "$KERNEL_SRC" ]; then
  WORK="$(mktemp -d)"
  MAJOR="${KERNEL_VERSION%%.*}"
  TAR="linux-${KERNEL_VERSION}.tar.xz"
  URL="https://cdn.kernel.org/pub/linux/kernel/v${MAJOR}.x/${TAR}"
  echo "[hanzo-os-kernel] fetching ${URL}"
  curl -fsSL "$URL" -o "${WORK}/${TAR}"
  tar -C "$WORK" -xf "${WORK}/${TAR}"
  KERNEL_SRC="${WORK}/linux-${KERNEL_VERSION}"
fi

BUILD_DIR="${OUT_DIR}/kbuild-${KARCH}"
mkdir -p "$BUILD_DIR"

make -C "$KERNEL_SRC" O="$BUILD_DIR" ARCH="$KARCH" tinyconfig
"$KERNEL_SRC/scripts/kconfig/merge_config.sh" -m -O "$BUILD_DIR" \
  "$BUILD_DIR/.config" \
  "$SCRIPT_DIR/kernel/common.fragment" \
  "$SCRIPT_DIR/kernel/${FRAG}"
make -C "$KERNEL_SRC" O="$BUILD_DIR" ARCH="$KARCH" olddefconfig

# Verify critical Kconfig symbols survived olddefconfig before spending compile time
for req in \
  "# CONFIG_MODULES is not set" \
  "CONFIG_CC_OPTIMIZE_FOR_SIZE=y" \
  "CONFIG_DEBUG_INFO_NONE=y" \
  "CONFIG_BINFMT_ELF=y" \
  "CONFIG_BINFMT_SCRIPT=y" \
  "CONFIG_FILE_LOCKING=y" \
  "CONFIG_FUTEX=y" \
  "CONFIG_POSIX_TIMERS=y" \
  "CONFIG_SHMEM=y" \
  "CONFIG_TMPFS=y" \
  "CONFIG_UNIX98_PTYS=y" \
  "CONFIG_USER_NS=y" \
  "CONFIG_CGROUPS=y" \
  "CONFIG_EXT4_FS=y" \
  "CONFIG_OVERLAY_FS=y" \
  "CONFIG_FUSE_FS=y" \
  "CONFIG_VIRTIO_BLK=y" \
  "CONFIG_VIRTIO_NET=y" \
  "CONFIG_VIRTIO_FS=y" \
  "CONFIG_VIRTIO_MMIO_CMDLINE_DEVICES=y" \
  "CONFIG_VIRTIO_VSOCKETS=y"; do
  if ! grep -qxF "$req" "$BUILD_DIR/.config"; then
    echo "[hanzo-os-kernel] ERROR: required Kconfig line dropped by olddefconfig: $req" >&2
    exit 1
  fi
done

cp "$BUILD_DIR/.config" "$OUT_DIR/hanzo-minimal-${KARCH}.config"

if [ "$KARCH" = "arm64" ]; then
  make -C "$KERNEL_SRC" O="$BUILD_DIR" ARCH="$KARCH" -j"$JOBS" Image Image.gz
  cp "$BUILD_DIR/arch/arm64/boot/Image" "$OUT_DIR/hanzo-minimal-arm64.Image"
  cp "$BUILD_DIR/arch/arm64/boot/Image.gz" "$OUT_DIR/hanzo-minimal-arm64.Image.gz"
else
  make -C "$KERNEL_SRC" O="$BUILD_DIR" ARCH="$KARCH" -j"$JOBS" bzImage
  cp "$BUILD_DIR/${IMAGE_REL}" "$OUT_DIR/hanzo-minimal-x86_64.bzImage"
fi

ls -lh "$OUT_DIR"/hanzo-minimal-"${KARCH}"*

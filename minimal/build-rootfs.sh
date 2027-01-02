#!/usr/bin/env bash
# Build the Hanzo OS minimal Ubuntu Base 24.04 LTS rootfs (~28 MB compressed,
# ~90-120 MB uncompressed) with native glibc, apt, dpkg, and hanzo-kernel-dummy.
#
# Run inside Factory CI or an isolated hanzo-vm (never bare hosts).
#
# Env:
#   ARCH=arm64|amd64              (default: host arch)
#   UBUNTU_VERSION=24.04.5        (default: 24.04.5)
#   HANZO_OS_INIT=minimal|systemd (default: minimal)
#   ROOTFS_SIZE_MB=512            (default: 512)
#   OUT_DIR=./out                 (default: ./minimal/out)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
RAW_ARCH="${ARCH:-$(uname -m)}"
case "$RAW_ARCH" in
  aarch64|arm64) DEB_ARCH="arm64" ;;
  x86_64|amd64)  DEB_ARCH="amd64" ;;
  *) echo "unsupported ARCH=$RAW_ARCH (expected arm64 or amd64)" >&2; exit 1 ;;
esac

UBUNTU_VERSION="${UBUNTU_VERSION:-24.04.5}"
HANZO_OS_INIT="${HANZO_OS_INIT:-minimal}"
HANZO_OS_TRIM="${HANZO_OS_TRIM:-1}"
ROOTFS_SIZE_MB="${ROOTFS_SIZE_MB:-512}"
OUT_DIR="${OUT_DIR:-${SCRIPT_DIR}/out}"
mkdir -p "$OUT_DIR"

WORK="$(mktemp -d)"
ROOTFS="${WORK}/rootfs"
cleanup() {
  for mp in dev/pts dev proc sys; do
    mountpoint -q "${ROOTFS}/${mp}" 2>/dev/null && umount -lf "${ROOTFS}/${mp}" 2>/dev/null || true
  done
  rm -rf "$WORK"
}
trap cleanup EXIT

BASE_TAR="ubuntu-base-${UBUNTU_VERSION}-base-${DEB_ARCH}.tar.gz"
BASE_URL="${UBUNTU_BASE_URL:-https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/${BASE_TAR}}"

if [ -n "${UBUNTU_BASE_TAR:-}" ] && [ -f "${UBUNTU_BASE_TAR}" ]; then
  cp "${UBUNTU_BASE_TAR}" "${WORK}/${BASE_TAR}"
else
  echo "[hanzo-os-rootfs] fetching ${BASE_URL}"
  curl -fsSL "$BASE_URL" -o "${WORK}/${BASE_TAR}"
fi

mkdir -p "$ROOTFS"
tar -C "$ROOTFS" -xzf "${WORK}/${BASE_TAR}"

# Build & install hanzo-kernel-dummy so apt never pulls 100 MB stock linux-image-*
DUMMY_DEB="$("${SCRIPT_DIR}/equivs/build-dummy-deb.sh" "${WORK}/hanzo-kernel-dummy_1.0.0_all.deb")"
cp "$DUMMY_DEB" "${ROOTFS}/tmp/hanzo-kernel-dummy.deb"

# Prevent apt from pulling recommended bloat (docs, stock kernels, manpages, translations)
mkdir -p "${ROOTFS}/etc/apt/apt.conf.d" "${ROOTFS}/etc/dpkg/dpkg.cfg.d"
cat > "${ROOTFS}/etc/apt/apt.conf.d/99-hanzo-minimal" <<'EOF'
APT::Install-Recommends "false";
APT::Install-Suggests "false";
Acquire::Languages "none";
EOF

if [ "$HANZO_OS_TRIM" = "1" ]; then
  # Exclude docs, manpages, info, lintian, and non-English locales on all future dpkg unpacks
  cat > "${ROOTFS}/etc/dpkg/dpkg.cfg.d/01-hanzo-nodoc" <<'EOF'
path-exclude=/usr/share/doc/*
path-include=/usr/share/doc/*/copyright
path-exclude=/usr/share/man/*
path-exclude=/usr/share/groff/*
path-exclude=/usr/share/info/*
path-exclude=/usr/share/lintian/*
path-exclude=/usr/share/linda/*
path-exclude=/usr/share/bug/*
path-exclude=/usr/share/locale/*
path-include=/usr/share/locale/locale.alias
path-include=/usr/share/locale/en*
EOF
fi

# Configure hostname + temporary host DNS for chroot apt downloads
printf 'hanzo-os\n' > "${ROOTFS}/etc/hostname"
if [ -f /etc/resolv.conf ]; then
  cp /etc/resolv.conf "${ROOTFS}/etc/resolv.conf"
else
  printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "${ROOTFS}/etc/resolv.conf"
fi

# Install minimal init by default; systemd mode installs systemd via apt inside chroot
install -m 0755 "${SCRIPT_DIR}/init/hanzo-init" "${ROOTFS}/sbin/hanzo-init"
if [ "$HANZO_OS_INIT" = "minimal" ]; then
  ln -sf /sbin/hanzo-init "${ROOTFS}/init"
fi

# Register dummy kernel package into dpkg database inside rootfs
chroot "$ROOTFS" /usr/bin/dpkg --install /tmp/hanzo-kernel-dummy.deb
rm -f "${ROOTFS}/tmp/hanzo-kernel-dummy.deb"

if [ "${HANZO_OS_INSTALL_CERTS:-1}" = "1" ]; then
  mkdir -p "${ROOTFS}/dev/pts" "${ROOTFS}/proc" "${ROOTFS}/sys"
  mount --bind /dev "${ROOTFS}/dev"
  mount --bind /dev/pts "${ROOTFS}/dev/pts"
  mount -t proc proc "${ROOTFS}/proc"
  mount -t sysfs sysfs "${ROOTFS}/sys"

  chroot "$ROOTFS" /usr/bin/env DEBIAN_FRONTEND=noninteractive /bin/sh -euc '
    apt-get update -qq
    PKGS="ca-certificates"
    if [ "'"$HANZO_OS_INIT"'" = "systemd" ]; then
      PKGS="$PKGS systemd systemd-sysv dbus"
    fi
    apt-get install -y -qq --no-install-recommends $PKGS
    apt-get clean
    rm -rf /var/lib/apt/lists/*
  '

  for mp in dev/pts dev proc sys; do
    mountpoint -q "${ROOTFS}/${mp}" && umount "${ROOTFS}/${mp}"
  done
fi

if [ "$HANZO_OS_TRIM" = "1" ]; then
  # Trim docs/man/info/locales/completions/caches while keeping apt, dpkg, CA certs & copyright files
  find "${ROOTFS}/usr/share/doc" -mindepth 2 -maxdepth 2 ! -name copyright -exec rm -rf {} + 2>/dev/null || true
  rm -rf \
    "${ROOTFS}/usr/share/man"/* \
    "${ROOTFS}/usr/share/info"/* \
    "${ROOTFS}/usr/share/groff"/* \
    "${ROOTFS}/usr/share/lintian"/* \
    "${ROOTFS}/usr/share/linda"/* \
    "${ROOTFS}/usr/share/bug"/* \
    "${ROOTFS}/usr/share/bash-completion"/* \
    "${ROOTFS}/usr/share/zsh"/* \
    "${ROOTFS}/var/cache/apt/archives"/*.deb \
    "${ROOTFS}/var/cache/apt/archives/partial"/* \
    "${ROOTFS}/var/cache/apt"/*.bin \
    "${ROOTFS}/var/cache/debconf"/*-old \
    "${ROOTFS}/var/lib/apt/lists"/* \
    "${ROOTFS}/var/log"/*.log \
    "${ROOTFS}/var/log/apt"/* \
    "${ROOTFS}/tmp"/* \
    "${ROOTFS}/var/tmp"/* 2>/dev/null || true
  if [ -d "${ROOTFS}/usr/share/locale" ]; then
    find "${ROOTFS}/usr/share/locale" -mindepth 1 -maxdepth 1 \
      ! -name locale.alias ! -name 'en*' -exec rm -rf {} + 2>/dev/null || true
  fi
fi

# Reset machine-id so each booted microVM generates a unique identity
if [ -f "${ROOTFS}/etc/machine-id" ]; then
  : > "${ROOTFS}/etc/machine-id"
fi

printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "${ROOTFS}/etc/resolv.conf"

OUT_TAR="${OUT_DIR}/hanzo-os-minimal-${UBUNTU_VERSION}-${DEB_ARCH}-${HANZO_OS_INIT}.tar.gz"
tar -C "$ROOTFS" -cf - . | gzip -9 > "$OUT_TAR"

OUT_EXT4="${OUT_DIR}/hanzo-os-minimal-${UBUNTU_VERSION}-${DEB_ARCH}-${HANZO_OS_INIT}.ext4"
if command -v mkfs.ext4 >/dev/null 2>&1; then
  truncate -s "${ROOTFS_SIZE_MB}M" "$OUT_EXT4"
  mkfs.ext4 -q -F -d "$ROOTFS" -L hanzo-os "$OUT_EXT4"
fi

du -sh "$ROOTFS"
if [ -f "$OUT_EXT4" ]; then
  ls -lh "$OUT_TAR" "$OUT_EXT4"
else
  ls -lh "$OUT_TAR"
fi

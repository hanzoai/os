#!/usr/bin/env bash
# Build hanzo-kernel-dummy_1.0.0_all.deb without requiring equivs to be installed.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_DEB="${1:-${SCRIPT_DIR}/hanzo-kernel-dummy_1.0.0_all.deb}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/pkg/DEBIAN"
cat > "$WORK/pkg/DEBIAN/control" <<'EOF'
Package: hanzo-kernel-dummy
Version: 1.0.0
Section: kernel
Priority: optional
Architecture: all
Maintainer: Hanzo AI <ops@hanzo.ai>
Provides: linux-image, linux-image-generic, linux-image-virtual, linux-image-kvm, linux-headers-generic, linux-modules-extra-virtual
Description: Virtual kernel package for Hanzo OS minimal microVM kernel
 Satisfies apt/dpkg dependencies on linux-image-* without downloading
 Ubuntu's ~100 MB stock kernel or DKMS modules. All required drivers
 are compiled directly into the Hanzo minimal kernel image (=y).
EOF

dpkg-deb --root-owner-group --build "$WORK/pkg" "$OUT_DEB" >/dev/null
printf '%s\n' "$OUT_DEB"

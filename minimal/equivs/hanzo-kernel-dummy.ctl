Section: kernel
Priority: optional
Standards-Version: 4.6.2
Package: hanzo-kernel-dummy
Version: 1.0.0
Maintainer: Hanzo AI <ops@hanzo.ai>
Architecture: all
Provides: linux-image, linux-image-generic, linux-image-virtual, linux-image-kvm, linux-headers-generic, linux-modules-extra-virtual
Description: Virtual kernel package for Hanzo OS minimal microVM kernel
 Satisfies apt/dpkg dependencies on linux-image-* without downloading
 Ubuntu's ~100 MB stock kernel or DKMS modules. All required drivers
 (VirtIO, vsock, ext4, overlayfs, networking, crypto) are compiled into
 the Hanzo minimal kernel image (=y).

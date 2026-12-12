# hardware/arm64/default.nix — Declarative ARM64 / aarch64 (SBSA, Grace, Apple Silicon VM) NixOS profile.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  hardware.enableRedistributableFirmware = lib.mkDefault true;

  # Serial console on ttyAMA0 (PL011 UART, standard on ARM64 / QEMU virt) and ttyS0
  boot.kernelParams = lib.mkDefault [
    "console=ttyAMA0,115200"
    "console=tty0"
  ];

  # Fast entropy & virtio support for ARM64 servers and QEMU VMs
  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_blk"
    "virtio_net"
    "virtio_console"
    "nvme"
    "xhci_pci"
    "usb_storage"
  ];
}

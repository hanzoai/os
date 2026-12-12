# modules/nixos/iso.nix — Bootable Hanzo OS NixOS ISO image module (x86_64 & aarch64).
# License: MIT OR Apache-2.0
{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
    ./headless.nix
  ];

  isoImage.isoBaseName = lib.mkDefault "hanzo-os";
  isoImage.squashfsCompression = lib.mkDefault "zstd -Xcompression-level 6";

  networking.hostName = lib.mkForce "hanzo-os-live";
  services.openssh.settings.PermitRootLogin = lib.mkForce "yes";

  # Include Hanzo OS installation helpers on the live media
  environment.etc."hanzo/install-nixos.sh" = {
    source = ../../installers/nixos/install.sh;
    mode = "0755";
  };

  environment.systemPackages = with pkgs; [
    parted
    gptfdisk
    dosfstools
    e2fsprogs
  ];
}

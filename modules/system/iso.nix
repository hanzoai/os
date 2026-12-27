# modules/system/iso.nix — Bootable Hanzo OS ISO image module (x86_64 & aarch64).
# License: MIT OR Apache-2.0
{ config, lib, pkgs, modulesPath, ... }:

{
  imports = [
    "${modulesPath}/installer/cd-dvd/installation-cd-minimal.nix"
    ./headless.nix
  ];

  isoImage.isoBaseName = lib.mkForce "hanzo-os";
  isoImage.volumeID = lib.mkForce "hanzo-os-${config.system.nixos.release}-${pkgs.stdenv.hostPlatform.uname.processor}";
  isoImage.squashfsCompression = lib.mkDefault "zstd -Xcompression-level 6";

  system.nixos = {
    distroName = lib.mkForce "Hanzo OS";
    distroId = lib.mkForce "hanzo";
    vendorName = lib.mkForce "Hanzo AI";
    vendorId = lib.mkForce "hanzo";
    variantName = lib.mkDefault "Hanzo OS Live";
    variant_id = lib.mkDefault "live";
    extraOSReleaseArgs = {
      VERSION = lib.mkForce "${config.system.nixos.release} (Sovereign)";
      VERSION_CODENAME = lib.mkForce "sovereign";
      PRETTY_NAME = lib.mkForce "Hanzo OS ${config.system.nixos.release} (Sovereign)";
      LOGO = lib.mkForce "hanzo-os";
      HOME_URL = lib.mkForce "https://hanzo.ai/os";
      VENDOR_URL = lib.mkForce "https://hanzo.ai";
      DOCUMENTATION_URL = lib.mkForce "https://docs.hanzo.ai/os";
      SUPPORT_URL = lib.mkForce "https://hanzo.ai/support";
    };
  };

  networking.hostName = lib.mkForce "hanzo-os-live";
  services.openssh.settings.PermitRootLogin = lib.mkForce "yes";

  # Include Hanzo OS installation helpers on the live media
  environment.etc."hanzo/install-hanzo-os.sh" = {
    source = ../../installers/native/install.sh;
    mode = "0755";
  };

  environment.systemPackages = with pkgs; [
    parted
    gptfdisk
    dosfstools
    e2fsprogs
  ];
}

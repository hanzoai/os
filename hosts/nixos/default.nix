# hosts/nixos/default.nix — Native NixOS Hanzo OS desktop host profile.
# Shares the exact same Hanzo Desktop modules as Ubuntu/DGX and supports disposable QEMU VM testing.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

{
  imports = [
    ../../modules/nixos/hanzo-os.nix
  ];

  networking.hostName = lib.mkDefault "hanzo-os";
  system.stateVersion = lib.mkDefault "24.05";

  # Baseline filesystem/boot defaults for bare-metal or QEMU validation (override per hardware host)
  boot.loader.grub.devices = lib.mkDefault [ "nodev" ];
  fileSystems."/" = lib.mkDefault {
    device = "/dev/vda2";
    fsType = "ext4";
  };

  users.users.hanzo = {
    isNormalUser = true;
    description = "Hanzo OS User";
    extraGroups = [ "wheel" "networkmanager" "video" "audio" ];
    initialPassword = "hanzo";
  };

  hanzo.os = {
    enable = true;
    enableDesktop = lib.mkDefault true;
    ubuntuCompat.enable = lib.mkDefault true;
    hanzod.enable = true;
  };

  # Clean QEMU VM testing defaults (used when building .config.system.build.vm)
  virtualisation.vmVariant = {
    virtualisation = {
      memorySize = lib.mkDefault 2048;
      cores = lib.mkDefault 2;
      graphics = lib.mkDefault false;
    };
    # Headless serial console for automated QEMU verification
    boot.kernelParams = lib.mkAfter (
      if pkgs.stdenv.hostPlatform.isAarch64
      then [ "console=ttyAMA0,115200" ]
      else [ "console=ttyS0,115200" ]
    );
    services.getty.autologinUser = lib.mkDefault "root";
    # Keep VM evaluation & boot fast without pulling heavy GUI desktop into headless serial VM test
    hanzo.os.enableDesktop = lib.mkForce false;
    hanzo.os.ubuntuCompat.enable = lib.mkForce false;
  };
}

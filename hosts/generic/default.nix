# hosts/generic/default.nix — Generic Hanzo OS host profiles (personal, business, headless).
# Importable as a Hanzo OS system module (default = personal desktop) or via named attributes.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  cfg = config.hanzo.profile;
in
{
  imports = [
    ../../modules/system/hanzo-os.nix
  ];

  options.hanzo.profile = {
    edition = lib.mkOption {
      type = lib.types.enum [ "personal" "business" "headless" ];
      default = "personal";
      description = "Generic Hanzo OS deployment edition.";
    };
  };

  config = {
    networking.hostName = lib.mkDefault "hanzo-${cfg.edition}";
    system.stateVersion = lib.mkDefault "25.05";

    boot.loader.grub.devices = lib.mkDefault [ "nodev" ];
    fileSystems."/" = lib.mkDefault {
      device = "/dev/vda2";
      fsType = "ext4";
    };

    hanzo.os = {
      enable = true;
      enableDesktop = lib.mkDefault (cfg.edition != "headless");
      linuxCompat.enable = lib.mkDefault (cfg.edition != "headless");
      hanzod.enable = true;
    };

    # Business edition hardens firewall & enables auditing defaults
    networking.firewall.enable = lib.mkDefault true;
    services.openssh.settings.PasswordAuthentication = lib.mkDefault (cfg.edition == "personal");
  };
}

# hosts/native/default.nix — Native Hanzo OS desktop host profile.
# Shares the exact same Hanzo Desktop modules as Linux overlay / DGX and supports disposable QEMU VM testing.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, home-manager ? null, ... }:

{
  imports = [
    ../../modules/system/hanzo-os.nix
  ] ++ lib.optional (home-manager != null) home-manager.nixosModules.home-manager;

  networking.hostName = lib.mkDefault "hanzo-os";
  system.stateVersion = lib.mkDefault "25.05";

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

  home-manager = lib.mkIf (home-manager != null) {
    useGlobalPkgs = true;
    useUserPackages = true;
    users.hanzo = {
      imports = [ ../../modules/home-manager/hanzo-desktop.nix ];
      home.username = "hanzo";
      home.homeDirectory = "/home/hanzo";
      home.stateVersion = "25.05";
      hanzo.desktop = {
        enable = true;
        enableHanzodService = false; # System-level hanzod + hanzo-appd run via hanzo-os.nix
      };
    };
  };

  hanzo.os = {
    enable = true;
    enableDesktop = lib.mkDefault true;
    linuxCompat.enable = lib.mkDefault true;
    hanzod.enable = true;
  };

  # Graphical QEMU VM testing defaults (used when building .config.system.build.vm)
  virtualisation.vmVariant = {
    virtualisation = {
      memorySize = lib.mkDefault 4096;
      cores = lib.mkDefault 4;
      graphics = lib.mkDefault true;
    };
    # Headless serial console for automated QEMU verification alongside graphical Wayland tty1
    boot.kernelParams = lib.mkAfter (
      if pkgs.stdenv.hostPlatform.isAarch64
      then [ "console=ttyAMA0,115200" ]
      else [ "console=ttyS0,115200" ]
    );
    services.getty.autologinUser = lib.mkDefault "root";
    hanzo.os.enableDesktop = lib.mkDefault true;
    hanzo.os.linuxCompat.enable = lib.mkForce false;
    environment.etc."hanzo/hyprland-vm.conf".text = ''
      source = ~/.config/hypr/hyprland.conf
      monitor = ,1280x800@60,0x0,1,bitdepth,8
      decoration {
        rounding = 0
        shadow {
          enabled = false
        }
        blur {
          enabled = false
        }
      }
      animations {
        enabled = false
      }
      misc {
        vfr = false
      }
      render {
        explicit_sync = 0
      }
    '';
    environment.sessionVariables = {
      WLR_NO_HARDWARE_CURSORS = "1";
      HANZO_HYPRLAND_CONFIG = "/etc/hanzo/hyprland-vm.conf";
    };
  };
}

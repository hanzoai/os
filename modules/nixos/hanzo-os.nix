# modules/nixos/hanzo-os.nix — Native NixOS Hanzo OS Desktop Module.
# Combines Hyprland + Quickshell + PipeWire + Wayland + Distrobox Ubuntu compat + hanzod service.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  cfg = config.hanzo.os;
  hanzoPkgs = import ../../apps/packages { inherit pkgs; };
in
{
  imports = [
    ../common
    ../../node/grid.nix
  ];

  options.hanzo.os = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable native Hanzo OS desktop configuration.";
    };

    enableDesktop = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Wayland + Hyprland + PipeWire desktop stack.";
    };

    ubuntuCompat.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Distrobox + Podman Ubuntu 24.04 compatibility layer.";
    };

    hanzod = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Run the single local hanzod intelligence & app runtime systemd service.";
      };
      port = lib.mkOption {
        type = lib.types.port;
        default = 3690;
        description = "Localhost port for hanzod.";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      system.stateVersion = lib.mkDefault "24.05";
      networking.networkmanager.enable = lib.mkDefault true;

      environment.systemPackages = [
        hanzoPkgs.hanzo-app-launchers
        hanzoPkgs.hanzo-session
      ] ++ lib.optionals cfg.enableDesktop (with pkgs; [
        foot
        alacritty
        waybar
        rofi-wayland
        mako
        wl-clipboard
        grim
        slurp
        swaybg
        brightnessctl
        xdg-utils
      ] ++ lib.optional (pkgs ? quickshell) pkgs.quickshell
        ++ lib.optional (pkgs ? ghostty) pkgs.ghostty);
    }

    (lib.mkIf cfg.enableDesktop {
      programs.hyprland = {
        enable = true;
        xwayland.enable = true;
      };

      xdg.portal = {
        enable = true;
        extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      };

      security.rtkit.enable = true;
      services.pipewire = {
        enable = true;
        alsa.enable = true;
        pulse.enable = true;
      };

      services.displayManager.sessionPackages = [ hanzoPkgs.hanzo-session ];
    })

    (lib.mkIf cfg.ubuntuCompat.enable {
      virtualisation.podman = {
        enable = true;
        dockerCompat = lib.mkDefault false;
      };
      environment.systemPackages = [
        pkgs.distrobox
        hanzoPkgs.hanzo-ubuntu-compat
      ];
    })

    (lib.mkIf cfg.hanzod.enable {
      systemd.services.hanzod = {
        description = "Hanzo Local Intelligence & App Runtime (hanzod)";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        environment = {
          HANZOD_HOST = "127.0.0.1";
          HANZOD_PORT = toString cfg.hanzod.port;
          HANZO_APPS_REGISTRY = "${hanzoPkgs.hanzo-apps-registry}";
        };
        serviceConfig = {
          Type = "simple";
          ExecStart = "${hanzoPkgs.hanzod}/bin/hanzod";
          Restart = "on-failure";
          RestartSec = 3;
          DynamicUser = true;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          PrivateTmp = true;
        };
      };
    })
  ]);
}

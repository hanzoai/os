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
      cpuQuota = lib.mkOption {
        type = lib.types.str;
        default = "200%";
        description = "Systemd CPUQuota ceiling for hanzod to prevent consensus/retry CPU storms.";
      };
      memoryMax = lib.mkOption {
        type = lib.types.str;
        default = "2G";
        description = "Systemd MemoryMax ceiling for hanzod.";
      };
      timeoutStopSec = lib.mkOption {
        type = lib.types.int;
        default = 5;
        description = "Bounded graceful shutdown timeout (seconds) for hanzod.";
      };
    };

    k3sGuard = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Install declarative systemd CPUQuota guardrail drop-in for k3s.service.";
      };
      cpuQuota = lib.mkOption {
        type = lib.types.str;
        default = "400%";
        description = "Systemd CPUQuota ceiling for k3s.service during datastore leader transitions.";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      system.stateVersion = lib.mkDefault "25.05";
      networking.networkmanager.enable = lib.mkDefault true;

      environment.systemPackages = [
        pkgs.python3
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
        quickshell
      ] ++ lib.optional (pkgs ? ghostty) pkgs.ghostty);
    }

    (lib.mkIf cfg.enableDesktop {
      hardware.graphics.enable = lib.mkDefault true;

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

      services.greetd = {
        enable = lib.mkDefault true;
        settings.default_session = {
          command = lib.mkOverride 900 "${hanzoPkgs.hanzo-session}/bin/hanzo-session";
          user = lib.mkOverride 900 "hanzo";
        };
      };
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
      environment.systemPackages = [
        hanzoPkgs.hanzod
        hanzoPkgs.hanzo-appd
        pkgs.llama-cpp
      ];

      systemd.services.hanzod = {
        description = "Hanzo Local Intelligence & App Runtime (native hanzod)";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];
        environment = {
          HOME = "/var/lib/hanzod";
          XDG_DATA_HOME = "/var/lib/hanzod";
          HANZOD_HOST = "127.0.0.1";
          HANZOD_PORT = toString cfg.hanzod.port;
        };
        serviceConfig = {
          Type = "simple";
          ExecStart = "${hanzoPkgs.hanzod}/bin/hanzod";
          StateDirectory = "hanzod";
          Restart = "on-failure";
          RestartSec = 3;
          Nice = 0;
          CPUQuota = cfg.hanzod.cpuQuota;
          MemoryMax = cfg.hanzod.memoryMax;
          TimeoutStopSec = cfg.hanzod.timeoutStopSec;
          KillMode = "mixed";
          DynamicUser = true;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          PrivateTmp = true;
        };
      };

      environment.etc."hanzo/app-bundles".source = hanzoPkgs.hanzo-app-bundles;

      systemd.services.hanzo-appd = {
        description = "Hanzo Local App Bundle & AI Gateway (hanzo-appd)";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" "hanzod.service" ];
        environment = {
          HOME = "/var/lib/hanzo-appd";
          HANZO_APPD_HOST = "127.0.0.1";
          HANZO_APPD_PORT = "3695";
          HANZOD_URL = "http://127.0.0.1:${toString cfg.hanzod.port}";
          HANZO_ENGINE_URL = lib.mkDefault "http://127.0.0.1:3692";
          HANZO_PRIVATE_MODE = "1";
          HANZO_APPS_REGISTRY = "${hanzoPkgs.hanzo-apps-registry}";
          HANZO_APP_BUNDLES_DIR = "/etc/hanzo/app-bundles";
        };
        serviceConfig = {
          Type = "simple";
          ExecStart = "${hanzoPkgs.hanzo-appd}/bin/hanzo-appd";
          StateDirectory = "hanzo-appd";
          Restart = "on-failure";
          RestartSec = 3;
          TimeoutStopSec = 5;
          KillMode = "mixed";
          DynamicUser = true;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          PrivateTmp = true;
        };
      };
    })

    (lib.mkIf cfg.k3sGuard.enable {
      systemd.services.k3s.serviceConfig = {
        CPUQuota = cfg.k3sGuard.cpuQuota;
        TimeoutStopSec = 15;
      };
    })
  ]);
}

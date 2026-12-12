# modules/darwin/default.nix — nix-darwin runtime/app profile for macOS.
# Provides declarative Nix, hanzo CLI, hanzod LaunchAgent, and 99-app catalog bridge
# while strictly preserving native macOS WindowServer & Aqua UI.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  cfg = config.hanzo.darwin;
  hanzoPkgs = import ../../apps/packages { inherit pkgs; };
in
{
  options.hanzo.darwin = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Hanzo OS runtime & 99-app ecosystem on macOS (preserves native WindowServer).";
    };

    hanzodPort = lib.mkOption {
      type = lib.types.port;
      default = 3690;
      description = "Localhost port for hanzod LaunchAgent.";
    };
  };

  config = lib.mkIf cfg.enable {
    nix.settings.experimental-features = [ "nix-command" "flakes" ];

    environment.systemPackages = with pkgs; [
      git
      neovim
      jq
      curl
      ripgrep
      fd
      hanzoPkgs.hanzo-os
      hanzoPkgs.hanzo-desktop-open
      hanzoPkgs.hanzo-theme
      hanzoPkgs.hanzod
    ];

    # Single local hanzod LaunchAgent (never replaces macOS WindowServer)
    launchd.user.agents.hanzod = {
      serviceConfig = {
        Label = "ai.hanzo.hanzod";
        ProgramArguments = [ "${hanzoPkgs.hanzod}/bin/hanzod" ];
        EnvironmentVariables = {
          HANZOD_HOST = "127.0.0.1";
          HANZOD_PORT = toString cfg.hanzodPort;
          HANZO_APPS_REGISTRY = "${hanzoPkgs.hanzo-apps-registry}";
        };
        RunAtLoad = true;
        KeepAlive = true;
      };
    };

    system.stateVersion = lib.mkDefault 5;
  };
}

# modules/nixos/headless.nix — Headless Intelligence Node mode (no GUI/desktop).
# Runs hanzod + SSH + optional hanzo.grid cluster node + container/sandbox tooling.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  hanzoPkgs = import ../../apps/packages { inherit pkgs; };
in
{
  imports = [
    ../common
    ../../node/grid.nix
  ];

  system.stateVersion = lib.mkDefault "24.05";
  networking.hostName = lib.mkDefault "hanzo-node";

  services.openssh = {
    enable = true;
    settings.PermitRootLogin = lib.mkDefault "prohibit-password";
  };

  virtualisation.podman.enable = lib.mkDefault true;

  environment.systemPackages = [
    hanzoPkgs.hanzo-app-launchers
    hanzoPkgs.hanzo-ubuntu-compat
  ];

  systemd.services.hanzod = {
    description = "Hanzo Headless Intelligence Runtime (hanzod)";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    environment = {
      HANZOD_HOST = "127.0.0.1";
      HANZOD_PORT = "3690";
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
}

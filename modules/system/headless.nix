# modules/system/headless.nix — Headless Intelligence Node mode (no GUI/desktop).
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

  system.stateVersion = lib.mkDefault "25.05";
  system.nixos = {
    distroName = lib.mkDefault "Hanzo OS";
    distroId = lib.mkDefault "hanzo";
    vendorName = lib.mkDefault "Hanzo AI";
    vendorId = lib.mkDefault "hanzo";
    extraOSReleaseArgs = {
      VERSION = lib.mkDefault "${config.system.nixos.release} (Sovereign)";
      VERSION_CODENAME = lib.mkDefault "sovereign";
      PRETTY_NAME = lib.mkDefault "Hanzo OS ${config.system.nixos.release} (Sovereign)";
      LOGO = lib.mkDefault "hanzo-os";
      HOME_URL = lib.mkDefault "https://hanzo.ai/os";
      VENDOR_URL = lib.mkDefault "https://hanzo.ai";
      DOCUMENTATION_URL = lib.mkDefault "https://docs.hanzo.ai/os";
      SUPPORT_URL = lib.mkDefault "https://hanzo.ai/support";
    };
  };
  boot.loader.grub.configurationName = lib.mkDefault "Hanzo OS";
  networking.hostName = lib.mkDefault "hanzo-node";

  # Headless nodes strictly omit GNOME / X11 display stacks.
  services.xserver.enable = lib.mkDefault false;
  services.xserver.desktopManager.gnome.enable = lib.mkDefault false;

  services.openssh = {
    enable = true;
    settings.PermitRootLogin = lib.mkDefault "prohibit-password";
  };

  virtualisation.podman.enable = lib.mkDefault true;

  environment.systemPackages = [
    hanzoPkgs.hanzo-app-launchers
    hanzoPkgs.hanzo-linux-compat
    hanzoPkgs.hanzod
    hanzoPkgs.hanzo-appd
  ];

  systemd.services.hanzod = lib.mkMerge [
    (import ../../node/vm.nix { inherit config lib; })
    {
      description = "Hanzo Headless Intelligence Runtime (native hanzod)";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      environment = {
        HOME = "/var/lib/hanzod";
        XDG_DATA_HOME = "/var/lib/hanzod";
        HANZOD_HOST = "127.0.0.1";
        HANZOD_PORT = "3690";
        HANZO_VM_RUNTIME = "hanzo-vm";
        HANZO_VFS_PROVIDER = "hanzoai/vfs";
        HANZO_GPU_SCHEDULER = "hanzod";
      };
      serviceConfig = {
        Type = "simple";
        ExecStart = "${hanzoPkgs.hanzod}/bin/hanzod";
        StateDirectory = "hanzod";
        Restart = "on-failure";
        RestartSec = 3;
        Nice = 0;
        LimitNOFILE = 2097152;
        MemoryAccounting = true;
        MemoryLow = lib.mkDefault "512M";
        OOMScoreAdjust = lib.mkDefault (-500);
        ManagedOOMPreference = "avoid";
        CPUQuota = lib.mkDefault "200%";
        MemoryMax = lib.mkDefault "2G";
        TimeoutStopSec = lib.mkDefault 5;
        KillMode = "mixed";
        DynamicUser = true;
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        PrivateTmp = true;
      };
    }
  ];

  systemd.services.hanzo-appd = {
    description = "Hanzo Headless App Bundle & AI Gateway (hanzo-appd)";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" "hanzod.service" ];
    environment = {
      HOME = "/var/lib/hanzo-appd";
      HANZO_APPD_HOST = "127.0.0.1";
      HANZO_APPD_PORT = "3695";
      HANZOD_URL = "http://127.0.0.1:3690";
      HANZO_ENGINE_URL = lib.mkDefault "http://127.0.0.1:3692";
      HANZO_PRIVATE_MODE = "1";
      HANZO_APPS_REGISTRY = "${hanzoPkgs.hanzo-apps-registry}";
    };
    serviceConfig = {
      Type = "simple";
      ExecStart = "${hanzoPkgs.hanzo-appd}/bin/hanzo-appd";
      StateDirectory = "hanzo-appd";
      LimitNOFILE = 2097152;
      Restart = "on-failure";
      RestartSec = 3;
      Nice = 0;
      MemoryAccounting = true;
      MemoryLow = lib.mkDefault "512M";
      OOMScoreAdjust = lib.mkDefault (-500);
      CPUQuota = lib.mkDefault "200%";
      MemoryMax = lib.mkDefault "2G";
      TimeoutStopSec = lib.mkDefault 5;
      KillMode = "mixed";
      DynamicUser = true;
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      PrivateTmp = true;
    };
  };
}

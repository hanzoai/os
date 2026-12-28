# modules/system/hanzo-os.nix — Native Hanzo OS Desktop & Node Module.
# Combines Hyprland + Quickshell + PipeWire + Wayland + Distrobox Linux OCI compat +
# native hanzod + native hanzo-kube (/etc/hanzo/kube with Hanzo IAM OIDC) + 99 Hanzo apps.
# License: MIT OR Apache-2.0
{ config, lib, pkgs, ... }:

let
  cfg = config.hanzo.os;
  hanzoPkgs = import ../../apps/packages { inherit pkgs; };

  kubeConfigEtcPath = lib.removePrefix "/etc/" "${cfg.kube.configDir}/config.yaml";

  registriesYaml = ''
    # Managed declaratively by Hanzo OS (hanzo.os.kube).
    # Mirrors oci.hanzo.ai directly over native Hanzo ZT (https://oci.zt) (zero external hairpinning).
    mirrors:
      "oci.hanzo.ai":
        endpoint:
          - "${cfg.kube.ociMirrorEndpoint}"
  '';

  hanzoKubeBin = pkgs.writeShellScriptBin "hanzo-kube" ''
    exec ${cfg.kube.package}/bin/k3s "$@"
  '';

  kubeConfigYaml =
    let
      serverBlock = lib.optionalString (cfg.kube.role == "server") ''
        write-kubeconfig: "${cfg.kube.configDir}/kubeconfig.yaml"
        write-kubeconfig-mode: "0600"
        disable:
          - traefik
          - servicelb
        kube-apiserver-arg:
          - "oidc-issuer-url=${cfg.kube.iamIssuer}"
          - "oidc-client-id=${cfg.kube.iamClientId}"
          - "oidc-username-claim=email"
          - "oidc-groups-claim=groups"
          - "oidc-username-prefix=hanzo:"
          - "oidc-groups-prefix=hanzo:"
      '';
      runtimeBlock = lib.optionalString cfg.kube.hanzoVm ''
        container-runtime-endpoint: "${cfg.kube.vmZapEndpoint}"
      '';
      agentBlock = lib.optionalString (cfg.kube.role == "agent" && cfg.kube.serverAddr != "") ''
        server: "${cfg.kube.serverAddr}"
      '';
      tokenBlock = lib.optionalString (cfg.kube.tokenFile != null) ''
        token-file: "${toString cfg.kube.tokenFile}"
      '';
    in
    ''
      # Managed declaratively by Hanzo OS (hanzo.os.kube).
      # Canonical config directory: ${cfg.kube.configDir}
      data-dir: "${cfg.kube.dataDir}"
      private-registry: "/etc/hanzo/registries.yaml"
      system-default-registry: "${cfg.kube.systemDefaultRegistry}"
    '' + serverBlock + runtimeBlock + agentBlock + tokenBlock;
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

    gnome = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Opt-in basic GNOME Wayland UI (GDM + minimal GNOME Shell with bloat stripped). Recommended for workstation/GPU profiles like evo; disabled on headless profiles like van.";
      };
    };

    linuxCompat.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Distrobox + Podman generic Linux OCI container compatibility layer.";
    };

    apps99 = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = cfg.enableDesktop;
        defaultText = lib.literalExpression "config.hanzo.os.enableDesktop";
        description = "Wire all 99 cataloged Hanzo apps (desktop launchers, catalog registry, qualification matrix, and verified local bundles) into the system profile.";
      };
    };

    kube = {
      enable = lib.mkEnableOption "native hanzo-kube Kubernetes runtime using /etc/hanzo/kube and Hanzo IAM OIDC";

      role = lib.mkOption {
        type = lib.types.enum [ "server" "agent" ];
        default = "server";
        description = "Node role for hanzo-kube (server control-plane or agent worker).";
      };

      configDir = lib.mkOption {
        type = lib.types.str;
        default = "/etc/hanzo/kube";
        description = "Canonical Hanzo Kubernetes configuration directory.";
      };

      dataDir = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/hanzo/kube";
        description = "State and datastore directory for hanzo-kube.";
      };

      iamIssuer = lib.mkOption {
        type = lib.types.str;
        default = "https://hanzo.id";
        description = "Hanzo IAM OIDC issuer URL for Kubernetes API authentication.";
      };

      iamClientId = lib.mkOption {
        type = lib.types.str;
        default = "hanzo-kube";
        description = "Hanzo IAM OIDC client ID for Kubernetes API authentication.";
      };

      ociMirrorEndpoint = lib.mkOption {
        type = lib.types.str;
        default = "https://oci.zt";
        description = "Native Hanzo ZT Pure-PQ TLS 1.3 OCI mirror endpoint for oci.hanzo.ai written to /etc/hanzo/registries.yaml (.svc.cluster.local forbidden).";
      };

      systemDefaultRegistry = lib.mkOption {
        type = lib.types.str;
        default = "oci.hanzo.ai";
        description = "Default OCI registry for cluster system images.";
      };

      hanzoVm = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Use native binary ZAP hanzo-vm runtime (zap+unix:///run/hanzo-vm/zap.sock).";
      };

      vmZapEndpoint = lib.mkOption {
        type = lib.types.str;
        default = "zap+unix:///run/hanzo-vm/zap.sock";
        description = "Native ZAP socket endpoint for hanzo-vm CRI.";
      };

      cpuQuota = lib.mkOption {
        type = lib.types.str;
        default = "400%";
        description = "Systemd CPUQuota ceiling for hanzo-kube.service during datastore/leader transitions.";
      };

      timeoutStopSec = lib.mkOption {
        type = lib.types.int;
        default = 15;
        description = "Bounded graceful shutdown timeout (seconds) for hanzo-kube.service.";
      };

      package = lib.mkOption {
        type = lib.types.package;
        default = pkgs.k3s;
        defaultText = lib.literalExpression "pkgs.k3s";
        description = "Kubernetes runtime package wrapped by hanzo-kube.";
      };

      serverAddr = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Control-plane API URL (https://<server>:6443) when role = \"agent\".";
      };

      tokenFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional runtime-only join token file path outside the Nix store.";
      };

      environmentFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = "Optional runtime-only EnvironmentFile path outside the Nix store.";
      };

      extraArgs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Additional CLI arguments appended to hanzo-kube.service ExecStart.";
      };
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
      memoryLow = lib.mkOption {
        type = lib.types.str;
        default = "512M";
        description = "Systemd MemoryLow protection floor for hanzod so builds or memory pressure never evict it.";
      };
      memoryMax = lib.mkOption {
        type = lib.types.str;
        default = "2G";
        description = "Systemd MemoryMax ceiling for hanzod.";
      };
      oomScoreAdjust = lib.mkOption {
        type = lib.types.ints.between (-1000) 1000;
        default = -500;
        description = "OOMScoreAdjust protecting hanzod against OOM kills.";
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
        description = "Legacy opt-in only: install declarative systemd CPUQuota guardrail drop-in for legacy k3s.service (disabled by default; use hanzo.os.kube on native Hanzo OS hosts).";
      };
      cpuQuota = lib.mkOption {
        type = lib.types.str;
        default = "400%";
        description = "Legacy opt-in only: systemd CPUQuota ceiling for k3s.service during datastore leader transitions.";
      };
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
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
      networking.networkmanager.enable = lib.mkDefault true;

      environment.systemPackages = [
        pkgs.python3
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

    (lib.mkIf cfg.apps99.enable {
      environment.systemPackages = [
        hanzoPkgs.hanzo-app-launchers
        hanzoPkgs.hanzo-app-bundles
        hanzoPkgs.hanzo-desktop-open
      ];

      environment.etc = {
        "hanzo/app-catalog.json".source = ../../apps/registry/app-catalog.json;
        "hanzo/app-qualification-matrix.json".source = ../../apps/registry/qualification-matrix.json;
      };

      environment.sessionVariables = {
        HANZO_APPS_CATALOG = "/etc/hanzo/app-catalog.json";
        HANZO_APPS_REGISTRY = "/etc/hanzo/apps-registry.json";
        HANZO_APP_BUNDLES_DIR = "/etc/hanzo/app-bundles";
      };
    })

    (lib.mkIf (cfg.hanzod.enable || cfg.apps99.enable) {
      environment.etc."hanzo/app-bundles".source = hanzoPkgs.hanzo-app-bundles;
    })

    (lib.mkIf cfg.kube.enable {
      assertions = [
        {
          assertion = lib.hasPrefix "/etc/" cfg.kube.configDir;
          message = "hanzo.os.kube.configDir must live under /etc/ (default: /etc/hanzo/kube).";
        }
        {
          assertion = !(lib.hasPrefix "http://" cfg.kube.ociMirrorEndpoint);
          message = "Plaintext http:// OCI mirror endpoints are forbidden; use Pure-PQ TLS 1.3 https://";
        }
        {
          assertion =
            !(lib.hasInfix ".svc.cluster.local" cfg.kube.ociMirrorEndpoint)
            && !(lib.hasInfix ".hanzo.svc" cfg.kube.ociMirrorEndpoint)
            && (builtins.match "^https://[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*\\.zt(:[0-9]+)?(/.*)?$" cfg.kube.ociMirrorEndpoint != null);
          message = "ociMirrorEndpoint must use native Hanzo ZT Pure-PQ TLS 1.3 (https://*.zt, default https://oci.zt); .svc.cluster.local and .hanzo.svc DNS are forbidden";
        }
        {
          assertion = !(lib.hasPrefix "http://" cfg.kube.iamIssuer);
          message = "Plaintext http:// IAM issuer is forbidden; use https://";
        }
        {
          assertion =
            lib.hasPrefix "zap+unix://" cfg.kube.vmZapEndpoint
            || lib.hasPrefix "zap+pq://" cfg.kube.vmZapEndpoint
            || lib.hasPrefix "zap+tcp://" cfg.kube.vmZapEndpoint;
          message = "vmZapEndpoint must use native binary ZAP (zap+unix:// or Pure-PQ zap+pq://)";
        }
      ];

      boot.kernelModules = [ "br_netfilter" "overlay" ];

      environment.systemPackages = [
        hanzoKubeBin
        pkgs.kubectl
      ];

      environment.etc.${kubeConfigEtcPath} = {
        text = kubeConfigYaml;
        mode = "0600";
      };

      environment.etc."hanzo/registries.yaml" = lib.mkDefault {
        text = registriesYaml;
        mode = "0644";
      };

      environment.sessionVariables = {
        HANZO_KUBE_CONFIG_DIR = cfg.kube.configDir;
        HANZO_KUBE_DATA_DIR = cfg.kube.dataDir;
        HANZO_VM_ZAP_ENDPOINT = cfg.kube.vmZapEndpoint;
        KUBECONFIG = lib.mkDefault "${cfg.kube.configDir}/kubeconfig.yaml";
      };

      systemd.tmpfiles.rules = [
        "d ${cfg.kube.configDir} 0750 root root -"
        "d ${cfg.kube.dataDir} 0750 root root -"
      ];

      networking.firewall.allowedTCPPorts = lib.mkIf (cfg.kube.role == "server") [ 6443 ];

      systemd.services.hanzo-kube = {
        description = "Hanzo Native Kubernetes Runtime (hanzo-kube ${cfg.kube.role})";
        wantedBy = [ "multi-user.target" ];
        after = [ "local-fs.target" "network.target" ];
        wants = [ "local-fs.target" ];
        path = with pkgs; [ iproute2 iptables nftables kmod util-linux coreutils ];
        environment = {
          HANZO_KUBE_CONFIG_DIR = cfg.kube.configDir;
          HANZO_KUBE_DATA_DIR = cfg.kube.dataDir;
          KUBECONFIG = "${cfg.kube.configDir}/kubeconfig.yaml";
        };
        serviceConfig = {
          Type = if cfg.kube.role == "server" then "notify" else "exec";
          ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${cfg.kube.configDir} ${cfg.kube.dataDir}";
          ExecStart = lib.concatStringsSep " " (
            [
              "${hanzoKubeBin}/bin/hanzo-kube"
              cfg.kube.role
              "--config=${cfg.kube.configDir}/config.yaml"
            ]
            ++ cfg.kube.extraArgs
          );
          KillMode = "process";
          Delegate = true;
          LimitNOFILE = 2097152;
          LimitNPROC = "infinity";
          LimitCORE = "infinity";
          TasksMax = "infinity";
          CPUQuota = cfg.kube.cpuQuota;
          TimeoutStopSec = cfg.kube.timeoutStopSec;
          Restart = "always";
          RestartSec = "5s";
        } // lib.optionalAttrs (cfg.kube.environmentFile != null) {
          EnvironmentFile = "-${toString cfg.kube.environmentFile}";
        };
      };
    })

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

      services.greetd = lib.mkIf (!cfg.gnome.enable) {
        enable = lib.mkDefault true;
        settings.default_session = {
          command = lib.mkOverride 900 "${hanzoPkgs.hanzo-session}/bin/hanzo-session";
          user = lib.mkOverride 900 "hanzo";
        };
      };
    })

    (lib.mkIf (cfg.enableDesktop && cfg.gnome.enable) {
      services.xserver.enable = lib.mkDefault true;
      services.xserver.displayManager.gdm = {
        enable = lib.mkDefault true;
        wayland = lib.mkDefault true;
      };
      services.xserver.desktopManager.gnome.enable = lib.mkDefault true;
      services.gnome.games.enable = lib.mkDefault false;

      # Basic GNOME UI only: strip non-essential desktop apps and bloat.
      environment.gnome.excludePackages = lib.concatLists [
        (lib.optional (pkgs ? epiphany) pkgs.epiphany)
        (lib.optional (pkgs ? geary) pkgs.geary)
        (lib.optional (pkgs ? totem) pkgs.totem)
        (lib.optional (pkgs ? cheese) pkgs.cheese)
        (lib.optional (pkgs ? gnome-music) pkgs.gnome-music)
        (lib.optional (pkgs ? gnome-maps) pkgs.gnome-maps)
        (lib.optional (pkgs ? gnome-weather) pkgs.gnome-weather)
        (lib.optional (pkgs ? gnome-tour) pkgs.gnome-tour)
        (lib.optional (pkgs ? gnome-contacts) pkgs.gnome-contacts)
        (lib.optional (pkgs ? gnome-software) pkgs.gnome-software)
        (lib.optional (pkgs ? simple-scan) pkgs.simple-scan)
        (lib.optional (pkgs ? yelp) pkgs.yelp)
        (lib.optional (pkgs ? tali) pkgs.tali)
        (lib.optional (pkgs ? iagno) pkgs.iagno)
        (lib.optional (pkgs ? hitori) pkgs.hitori)
        (lib.optional (pkgs ? atomix) pkgs.atomix)
      ];
    })

    (lib.mkIf cfg.linuxCompat.enable {
      virtualisation.podman = {
        enable = true;
        dockerCompat = lib.mkDefault false;
      };
      environment.systemPackages = [
        pkgs.distrobox
        hanzoPkgs.hanzo-linux-compat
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
          MemoryLow = cfg.hanzod.memoryLow;
          OOMScoreAdjust = cfg.hanzod.oomScoreAdjust;
          ManagedOOMPreference = "avoid";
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
          LimitNOFILE = 2097152;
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
